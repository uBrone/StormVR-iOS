import CoreGraphics
import CoreText
import ImageIO
import StormSaber
import UIKit

/// Painel do StormSaber (`StormSaberPane`): cena do jogo, menus, botões do canto ("Visão", "Sabres", "Menu"), texto de
/// baixo e o ponteiro do sabre nos menus em estéreo, desenhados num retângulo de `width × height` pixels com as medidas
/// do original (`unit` = menor lado; textos em `unit × tamanho`). Usado pela telona da Sala (1600 × 900, toques vindos
/// do laser e da pinça, `handleTouch = false`) e pelo jogo avulso (tela do celular, `handleTouch = true`, `onQuit`).
@MainActor
final class SaberPane {
    let session: SaberSession
    let width: CGFloat, height: CGFloat, unit: CGFloat
    /// Falso na Sala: ela mesma converte os dedos em sabres/lasers.
    let handleTouch: Bool
    /// Se definido, aparece "Sair" no título (o jogo avulso fecha).
    var onQuit: (() -> Void)?
    /// Botão "Importar…" nas músicas (só no jogo avulso do iOS: seletor do app Arquivos).
    var onImport: (() -> Void)?
    private let scene = SaberScene()
    private(set) var placed: [SaberUI.Placed] = []
    private var down: [Int: Int] = [:]
    private var covers: [URL: CGImage] = [:]

    // ponteiro no modo ESTÉREO: o menu fica num plano a UI_D metros; aponte o sabre e use o gatilho (ou segure 1 s)
    private let uiD: CGFloat = 2.2
    private var trigPrev = [false, false]
    private var cursorOn = false, cursorPx: CGFloat = 0, cursorPy: CGFloat = 0
    private var dwellRect: CGRect?
    private var dwellT: Float = 0, cooldown: Float = 0

    init(session: SaberSession, width: CGFloat, height: CGFloat, handleTouch: Bool) {
        self.session = session; self.width = width; self.height = height; self.unit = min(width, height)
        self.handleTouch = handleTouch
        session.drivenExternally = !handleTouch
        scene.hudInScene = false
    }

    // MARK: quadro (`onDraw`)

    /// Um passo: jogo, fundo que rola e ponteiro; depois a tela é remontada para desenhar e receber toques.
    func step(dt: Float) {
        session.tick(dt: dt)
        scene.advance(dt: dt, playing: session.screen == .playing)
        placed = layout()
        updatePointer(dt)
    }

    func draw(_ c: CGContext) {
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        c.setFillColor(SaberUI.rgb(8, 6, 14)); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        scene.draw(c, session, w: width, h: height, head: handleTouch)
        if session.stereo {                                           // drawOverlay: menu, texto e "Menu" em cada olho
            let d = disp
            for (ox, shift) in [(CGFloat(0), d), (width / 2, -d)] {
                c.saveGState()
                c.clip(to: CGRect(x: ox, y: 0, width: width / 2, height: height))
                for p in placed where p.stereoShift != nil {
                    c.saveGState(); c.translateBy(x: ox - p.stereoShift! + shift, y: 0); p.draw(c); c.restoreGState()
                }
                if cursorOn {
                    let x = ox + width / 4 + cursorPx + shift, y = height / 2 - cursorPy, r = unit * 0.014
                    c.setFillColor(SaberUI.rgb(255, 255, 255, 230))
                    c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                    if dwellRect != nil && session.screen != .playing {   // anel roxo enchendo em 1 s
                        c.setStrokeColor(SaberUI.purple); c.setLineWidth(r * 0.5)
                        c.addArc(center: CGPoint(x: x, y: y), radius: r * 2, startAngle: -.pi / 2,
                                 endAngle: -.pi / 2 + 2 * .pi * CGFloat(min(max(dwellT / 1, 0), 1)), clockwise: false)
                        c.strokePath()
                    }
                }
                c.restoreGState()
            }
        } else {
            for p in placed { p.draw(c) }
        }
    }

    /// Deslocamento de cada olho no plano do menu (`ipd / 2 × f / UI_D`, f = 1,05 × altura).
    private var disp: CGFloat { CGFloat(0.064 / 2) * height * 1.05 / uiD }

    // MARK: ponteiro do sabre (`updatePointer`)

    private func updatePointer(_ dt: Float) {
        cursorOn = false
        guard session.stereo, width > 0 else { dwellRect = nil; return }
        let g = session.game
        let i = g.active[1] ? 1 : g.active[0] ? 0 : -1
        guard i >= 0 else { dwellRect = nil; return }
        let h = g.hand[i], d = g.tip[i] - h
        guard d.y >= 0.2 else { dwellRect = nil; return }
        let t = (Float(uiD) - h.y) / d.y, f = height * 1.05
        cursorPx = CGFloat(h.x + d.x * t) * f / uiD; cursorPy = CGFloat(h.z + d.z * t) * f / uiD
        cursorOn = true
        let trig = session.trig[i], rising = trig && !trigPrev[i]
        trigPrev[i] = trig
        cooldown -= dt
        let hitI = hitStereo(px: cursorPx, y: height / 2 - cursorPy)
        if session.screen == .playing && hitI == nil { cursorOn = false }   // no jogo só mostra o cursor sobre o "Menu"
        guard let k = hitI else { dwellRect = nil; dwellT = 0; return }
        if placed[k].rect == dwellRect { dwellT += dt } else { dwellRect = placed[k].rect; dwellT = 0 }
        let dwell = session.screen != .playing && dwellT > 1                 // segurar 1 s também clica (não no jogo)
        if (rising || dwell) && cooldown <= 0 {
            cooldown = 0.8; dwellT = 0; dwellRect = nil
            let a = placed[k].action
            DispatchQueue.main.async { a?() }                                  // `post { performClick() }`
        }
    }

    /// `findHit`: px = deslocamento a partir do centro do olho, y = altura na tela; o mesmo ponto nos dois olhos.
    private func hitStereo(px: CGFloat, y: CGFloat) -> Int? {
        placed.lastIndex { p in
            guard p.action != nil, let s = p.stereoShift else { return false }
            return p.rect.contains(CGPoint(x: width / 4 + s + px, y: y))
        }
    }

    // MARK: toques (`onTouchEvent`)

    /// Toque na tela do painel (x, y em pixels). Fases: 0 encostou, 1 moveu, 2 soltou, 3 cancelado.
    func touch(id: Int, phase: Int, x: CGFloat, y: CGFloat) {
        let s = session
        if s.screen == .playing && s.fingerSabers && handleTouch {
            if s.stereo && phase == 0 {                                       // o "Menu" do canto continua clicável
                let left = x < width / 2, d = disp
                let px = left ? x - width / 4 - d : x - 3 * width / 4 + d
                if let k = hitStereo(px: px, y: y), placed[k].stereoShift == width / 2 {
                    DispatchQueue.main.async { s.endGame() }; return
                }
            }
            let now = ProcessInfo.processInfo.systemUptime, w = Float(width), h = Float(height)
            switch phase {                                                    // dedos → sabres
            case 0: s.aim.down(id: id, x: Float(x), y: Float(y), w: w, h: h, now: now)
            case 1: s.aim.move(id: id, x: Float(x), y: Float(y), w: w, h: h, now: now)
            default: s.aim.up(id: id, cancelled: phase == 3, now: now)
            }
            return
        }
        if !s.stereo {                                                        // views normais: clique ao soltar na mesma view
            switch phase {
            case 0: down[id] = hitMono(x: x, y: y)
            case 2: if let k = down.removeValue(forKey: id), hitMono(x: x, y: y) == k { placed[k].action?() }
            case 3: down[id] = nil
            default: break
            }
            return
        }
        if phase == 0 {                                                       // estéreo: o toque num olho vira o ponto do menu
            let left = x < width / 2, d = disp
            let px = left ? x - width / 4 - d : x - 3 * width / 4 + d
            if let k = hitStereo(px: px, y: y) { let a = placed[k].action; DispatchQueue.main.async { a?() } }
        }
    }

    private func hitMono(x: CGFloat, y: CGFloat) -> Int? {
        placed.lastIndex { $0.action != nil && $0.rect.contains(CGPoint(x: x, y: y)) }
    }

    /// Saiu da tela: esquece toques pela metade.
    func releaseTouches() { down.removeAll() }

    // MARK: montagem da tela (as Views do StormSaberPane)

    private func layout() -> [SaberUI.Placed] {
        var out: [SaberUI.Placed] = []
        let s = session, u = unit, stereo = s.stereo
        // menu central (painel com degradê), escondido durante o jogo
        if s.screen != .playing {
            let col = SaberColumn(items: menuItems())
            let inner = col.size
            let padH = (u / 22).rounded(.down), padV = (u / 26).rounded(.down)
            let mw = max(inner.width + 2 * padH, (u * 1.05).rounded(.down)), mh = inner.height + 2 * padV
            let r = CGRect(x: ((width - mw) / 2).rounded(.down), y: ((height - mh) / 2).rounded(.down), width: mw, height: mh)
            let sh: CGFloat? = width / 4
            out.append(SaberUI.Placed(rect: r, draw: { c in SaberUI.panelBg(c, r) }, action: nil, stereoShift: sh))
            col.place(x: r.minX + padH, y: r.minY + padV, width: mw - 2 * padH, shift: sh, into: &out)
        }
        // texto de baixo (hud): aviso no jogo ou o status nos menus
        let ht: String
        if s.screen != .playing { ht = s.status }
        else if !s.game.active[0] && !s.game.active[1] && !(s.fingerSabers && handleTouch) { ht = "Ligue os controles (ESP32/celular) para jogar" }
        else if !s.game.active[0] && !s.game.active[1] { ht = "Arraste os dedos na tela para mover os sabres" }
        else { ht = "" }
        if !ht.isEmpty {
            let f = SaberUI.font(u * 0.04), lh = SaberUI.lineHeight(f)
            let r = CGRect(x: 0, y: height - 24 - lh, width: width, height: lh)
            out.append(SaberUI.Placed(rect: r, draw: { c in
                c.saveGState(); c.setShadow(offset: .zero, blur: 8, color: SaberUI.rgb(0, 0, 0))
                SaberUI.line(c, ht, f, SaberUI.rgb(255, 255, 255), x: r.midX, top: r.minY, align: .center)
                c.restoreGState()
            }, action: nil, stereoShift: width / 4))
        }
        // botões do canto (chips): Visão, Sabres e Menu
        let chips: [(String, () -> Void, Bool)] = [
            (s.stereo ? "Visão: ESTÉREO SBS" : "Visão: MONO", { s.stereo.toggle() }, !stereo),
            ("Sabres: " + (s.twoSabers ? "2" : "1"), { s.twoSabers.toggle() }, !stereo),
            ("Menu", { if s.screen == .playing { s.endGame() } else { s.showTitle() } }, !stereo || s.screen == .playing)]
        for (k, ch) in chips.enumerated() where ch.2 {
            let f = SaberUI.font(u * 0.028), tw = SaberUI.width(ch.0, f), lh = SaberUI.lineHeight(f)
            let r = CGRect(x: width - 24 - (tw + 52), y: 24 + (u * 0.07 * CGFloat(k)).rounded(.down), width: tw + 52, height: lh + 24)
            out.append(SaberUI.Placed(rect: r, draw: { c in
                SaberUI.round(c, r, 40, fill: SaberUI.rgb(30, 16, 56, 190), stroke: SaberUI.purple, width: 2)
                SaberUI.line(c, ch.0, f, SaberUI.rgb(255, 255, 255), x: r.midX, top: r.minY + 12, align: .center)
            }, action: ch.1, stereoShift: k == 2 ? width / 2 : nil))
        }
        return out
    }

    private func menuItems() -> [SaberNode] {
        let s = session, u = unit
        func tv(_ t: String, _ size: CGFloat, _ c: CGColor = SaberUI.rgb(255, 255, 255)) -> SaberText { SaberText(t, u * size, c) }
        func btn(_ t: String, primary: Bool = false, _ a: @escaping () -> Void) -> SaberButton { SaberButton(t, primary: primary, u: u, action: a) }
        func toggle(_ label: String, _ on: Bool, _ a: @escaping () -> Void) -> SaberButton {
            btn((on ? "●  " : "○  ") + label + (on ? ": LIGADO" : ": DESLIGADO"), a)
        }
        let v = s.stereo ? "Visão: ESTÉREO SBS" : "Visão: MONO", sb = "Sabres: " + (s.twoSabers ? "2" : "1")
        switch s.screen {
        case .title:
            var items: [SaberNode] = []
            if let img = SaberUI.titleImage {
                let iw = (u * 0.85).rounded(.down)
                items.append(SaberPicture(img, w: iw, h: (iw * CGFloat(img.height) / CGFloat(img.width)).rounded(.down)))
            } else { items.append(tv("STORMSABER", 0.08, SaberUI.purple)) }
            items.append(tv("Corte os blocos no ritmo da música", 0.026, SaberUI.rgb(220, 200, 255, 200)).pad(b: (u / 40).rounded(.down)))
            items.append(btn("▶   Jogar", primary: true) { s.showSongs() })
            items.append(btn("⚙   Opções") { s.screen = .options })
            if let q = onQuit { items.append(btn("Sair") { q() }) }
            return items
        case .options:
            return [tv("Opções", 0.046, SaberUI.purple),
                    btn(v) { s.stereo.toggle() },
                    btn(sb) { s.twoSabers.toggle() },
                    toggle("Dedos movem os sabres", s.fingerSabers) { s.fingerSabers.toggle() },
                    toggle("Obstáculos (paredes)", s.wallsOn) { s.wallsOn.toggle() },
                    tv("Metade esquerda da tela = sabre esquerdo · metade direita = sabre direito", 0.021, SaberUI.rgb(210, 190, 240, 190)).pad(b: (u / 60).rounded(.down)),
                    btn("Ajustar sabres (tamanho e posição)") { s.screen = .adjust },
                    btn("‹  Voltar") { s.showTitle() }]
        case .adjust:
            func row(_ name: String, _ val: Float, _ step: Float, _ unit2: String = " m", _ set: @escaping (inout SaberGameTuning, Float) -> Void) -> SaberNode {
                SaberRow([btn("−") { var t = s.tuning; set(&t, val - step); t.clamp(); s.tuning = t },
                     tv("\(name): \(String(format: "%.2f", val))\(unit2)", 0.027).fixed(w: (u * 6 / 10).rounded(.down)),
                     btn("+") { var t = s.tuning; set(&t, val + step); t.clamp(); s.tuning = t }])
            }
            let t = s.tuning
            return [tv("Ajustar sabres", 0.045, SaberUI.purple),
                    row("Comprimento", t.length, 0.1) { $0.length = $1 },
                    row("Afastamento lateral", t.handX, 0.03) { $0.handX = $1 },
                    row("Altura da mão", t.handZ, 0.05) { $0.handZ = $1 },
                    row("Distância da mão", t.handD, 0.05) { $0.handD = $1 },
                    row("Alcance (ângulo ×)", t.aimGain, 0.1, " ×") { $0.aimGain = $1 },
                    SaberRow([btn("Restaurar") { s.tuning = SaberGameTuning() }, btn("‹  Voltar") { s.screen = .options }])]
        case .songs:
            if s.songs.isEmpty {
                return [tv("Nenhuma música encontrada", 0.045, SaberUI.purple),
                        tv("Baixe músicas do BeatSaver / BeastSaber e coloque (pasta ou .zip) em:\nArquivos › No meu iPhone › StormVR › Playlists/", 0.026)
                            .pad(t: (u / 40).rounded(.down), b: (u / 40).rounded(.down)),
                        SaberRow(([btn("Atualizar lista", primary: true) { s.rescan(); s.showSongs() }] as [SaberNode]) + importBtn() + ([btn("‹  Voltar") { s.showTitle() }] as [SaberNode]))]
            }
            let k = min(max(s.songIdx, 0), s.songs.count - 1), song = s.songs[k]
            let side = (u * 0.30).rounded(.down), arrowPad = ((u / 24).rounded(.down), (u / 14).rounded(.down))
            var chips: [SaberNode] = []
            for (j, d) in song.diffs.enumerated() {
                chips.append(SaberDiffChip(d.name, selected: j == s.diffIdx, u: u) { s.diffIdx = j; s.showSongs() })
            }
            return [tv("ESCOLHA A MÚSICA", 0.024, SaberUI.rgb(200, 170, 250, 210)),
                    SaberRow([btn("◀") { s.nextSong(-1) }.pad(arrowPad),
                         SaberCover(cover(song), side: side, u: u),
                         btn("▶") { s.nextSong(1) }.pad(arrowPad)]),
                    tv(song.name, 0.046).limit(w: (u * 0.95).rounded(.down), lines: 2),
                    tv(song.artist, 0.028, SaberUI.purple).limit(w: (u * 0.95).rounded(.down), lines: 1),
                    tv("♪ \(Int(song.bpm)) BPM    ·    \(k + 1) / \(s.songs.count)", 0.024, SaberUI.rgb(220, 200, 255, 210))
                        .pad(t: (u / 90).rounded(.down), b: (u / 90).rounded(.down)),
                    SaberRow(chips),
                    SaberRow(([btn("▶   Jogar", primary: true) { s.play() }] as [SaberNode]) + importBtn() + ([btn("‹  Voltar") { s.showTitle() }] as [SaberNode]))]
        case .result:
            let g = s.game, fail = g.failed, pct = g.finalPercent
            let red = SaberUI.rgb(255, 90, 100), green = SaberUI.rgb(120, 230, 140), gold = SaberUI.rgb(255, 214, 90)
            func stat(_ k: String, _ v: String, _ c: CGColor = SaberUI.rgb(255, 255, 255)) -> SaberNode {
                SaberRow([tv(k, 0.026, SaberUI.rgb(200, 180, 240, 210)).fixed(w: (u * 0.48).rounded(.down), align: .left),
                     tv(v, 0.030, c).fixed(w: (u * 0.42).rounded(.down), align: .right)])
            }
            var items: [SaberNode] = [
                tv(fail ? "VOCÊ PERDEU" : "MÚSICA CONCLUÍDA", 0.040, fail ? red : SaberUI.purple),
                tv((s.curSong?.name ?? "") + "  ·  " + SaberFormat.diff(s.curDiff?.name ?? ""), 0.024, SaberUI.rgb(220, 200, 255, 210)).limit(w: (u * 0.95).rounded(.down), lines: 1),
                tv(SaberGame.rank(pct, fail: fail), 0.15, fail ? red : gold).glow(),
                stat("Pontuação", SaberFormat.points(g.score)),
                stat("Precisão", String(format: "%.1f %%", pct), gold),
                stat("Acertos", "\(g.hits) / \(g.totalNotes)", green),
                stat("Erros", "\(g.misses)", g.misses == 0 ? green : SaberUI.rgb(255, 110, 120)),
                stat("Melhor combo", "\(g.maxCombo)")]
            if !g.walls.isEmpty { items.append(stat("Paredes batidas", "\(g.wallHits)", g.wallHits == 0 ? green : SaberUI.rgb(255, 150, 40))) }
            if fail { items.append(stat("Notas restantes", "\(max(g.totalNotes - g.processed, 0))", SaberUI.rgb(220, 200, 255, 200))) }
            items.append(SaberRow([btn("↻   Tentar de novo", primary: true) { s.retry() }, btn("Músicas") { s.showSongs() }]))
            return items
        case .playing:
            return []
        }
    }

    /// Capa reduzida (`inSampleSize = 4`), guardada por música.
    private func cover(_ song: SongLibrary.Song) -> CGImage? {
        guard let u = song.cover else { return nil }
        if let c = covers[u] { return c }
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(max(full.width, full.height) / 4, 1)]
        let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) ?? full
        covers[u] = img
        return img
    }

    /// "Importar…" (só no jogo avulso do iOS, que tem o seletor do app Arquivos).
    private func importBtn() -> [SaberNode] {
        guard let f = onImport else { return [] }
        return [SaberButton("Importar…", primary: false, u: unit, action: f)]
    }
}

/// Desenho comum do painel do StormSaber (sem ator: usado pelas views do menu).
enum SaberUI {
    /// Uma view já posicionada: retângulo (sem margens), desenho e clique. `stereoShift` = deslocamento usado no
    /// desenho por olho (w/4 para o menu e o texto, w/2 para o "Menu"); nil = não aparece em estéreo.
    struct Placed {
        var rect: CGRect
        var draw: (CGContext) -> Void
        var action: (() -> Void)?
        var stereoShift: CGFloat?
    }

    // MARK: recursos do original (assets/opensaber: Title.png e a fonte Gugi)

    static let titleImage: CGImage? = {
        guard let u = Bundle.main.url(forResource: "Title", withExtension: "png", subdirectory: "opensaber"),
              let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }()

    static let gugi: CTFontDescriptor? = {
        guard let u = Bundle.main.url(forResource: "Gugi-Regular", withExtension: "ttf", subdirectory: "opensaber"),
              let a = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor] else { return nil }
        return a.first
    }()

    static func font(_ px: CGFloat) -> CTFont {
        if let d = gugi { return CTFontCreateWithFontDescriptor(d, px, nil) }
        return CTFontCreateUIFontForLanguage(.system, px, nil) ?? CTFontCreateWithName("Helvetica" as CFString, px, nil)
    }

    // MARK: desenho básico

    static let purple = rgb(168, 85, 247)
    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 255) -> CGColor {
        CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r / 255, g / 255, b / 255, a / 255])!
    }

    static func lineHeight(_ f: CTFont) -> CGFloat { ceil(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f)) }

    static func ctLine(_ s: String, _ f: CTFont, _ color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
    }

    static func width(_ s: String, _ f: CTFont) -> CGFloat {
        ceil(CGFloat(CTLineGetTypographicBounds(ctLine(s, f, rgb(255, 255, 255)), nil, nil, nil)))
    }

    enum Align { case left, center, right }

    static func line(_ c: CGContext, _ s: String, _ f: CTFont, _ color: CGColor, x: CGFloat, top: CGFloat, align: Align) {
        drawLine(c, ctLine(s, f, color), f, x: x, top: top, align: align)
    }

    static func drawLine(_ c: CGContext, _ l: CTLine, _ f: CTFont, x: CGFloat, top: CGFloat, align: Align) {
        let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
        let x0: CGFloat = align == .left ? x : align == .center ? x - w / 2 : x - w
        c.saveGState()
        c.textMatrix = .identity
        c.translateBy(x: x0, y: top + CTFontGetAscent(f))
        c.scaleBy(x: 1, y: -1)
        c.textPosition = .zero
        CTLineDraw(l, c)
        c.restoreGState()
    }

    static func round(_ c: CGContext, _ r: CGRect, _ radius: CGFloat, fill: CGColor?, stroke: CGColor?, width: CGFloat) {
        let rad = min(radius, r.width / 2, r.height / 2)
        let path = CGPath(roundedRect: r.insetBy(dx: width / 2, dy: width / 2), cornerWidth: rad, cornerHeight: rad, transform: nil)
        if let f = fill { c.addPath(path); c.setFillColor(f); c.fillPath() }
        if let s = stroke { c.addPath(path); c.setStrokeColor(s); c.setLineWidth(width); c.strokePath() }
    }

    /// `panelBg`: degradê de cima para baixo argb(235,30,14,62) → argb(235,12,6,26), borda roxa de 3 px, cantos 44 px.
    static func panelBg(_ c: CGContext, _ r: CGRect) {
        let path = CGPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 44, cornerHeight: 44, transform: nil)
        c.saveGState(); c.addPath(path); c.clip()
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(30, 14, 62, 235), rgb(12, 6, 26, 235)] as CFArray, locations: [0, 1]) {
            c.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: [])
        }
        c.restoreGState()
        c.addPath(path); c.setStrokeColor(rgb(168, 85, 247, 200)); c.setLineWidth(3); c.strokePath()
    }
}

typealias SaberGameTuning = SaberGame.SaberTuning

// MARK: views do menu (LinearLayout, TextView, ImageView) com medida e posição

/// Uma view do menu: tamanho com margens e posição dentro de uma largura (centrada, como `gravity = CENTER_HORIZONTAL`).
protocol SaberNode {
    var size: CGSize { get }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed])
}

/// Coluna vertical centrada (o `menu` do StormSaberPane).
struct SaberColumn {
    let items: [SaberNode]
    var size: CGSize { CGSize(width: items.map { $0.size.width }.max() ?? 0, height: items.reduce(0) { $0 + $1.size.height }) }
    func place(x: CGFloat, y: CGFloat, width: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        var yy = y
        for it in items {
            let s = it.size
            it.place(x: (x + (width - s.width) / 2).rounded(.down), y: yy, shift: shift, into: &out)
            yy += s.height
        }
    }
}

/// Linha horizontal (`hRow`, gravity CENTER): filhos centrados na vertical.
struct SaberRow: SaberNode {
    let items: [SaberNode]
    init(_ items: [SaberNode]) { self.items = items }
    var size: CGSize { CGSize(width: items.reduce(0) { $0 + $1.size.width }, height: items.map { $0.size.height }.max() ?? 0) }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let h = size.height
        var xx = x
        for it in items {
            let s = it.size
            it.place(x: xx, y: (y + (h - s.height) / 2).rounded(.down), shift: shift, into: &out)
            xx += s.width
        }
    }
}

/// TextView com o tamanho em pixels, gravity CENTER, `maxWidth`/`maxLines` com reticências e largura fixa opcional.
struct SaberText: SaberNode {
    let text: String, px: CGFloat, color: CGColor
    var padT: CGFloat = 0, padB: CGFloat = 0
    var maxW: CGFloat?, maxLines = Int.max, fixedW: CGFloat?, align = SaberUI.Align.center, glowOn = false
    init(_ t: String, _ px: CGFloat, _ c: CGColor) { text = t; self.px = px; color = c }
    func pad(t: CGFloat = 0, b: CGFloat = 0) -> SaberText { var x = self; x.padT = t; x.padB = b; return x }
    func limit(w: CGFloat, lines: Int) -> SaberText { var x = self; x.maxW = w; x.maxLines = lines; return x }
    func fixed(w: CGFloat, align: SaberUI.Align = .center) -> SaberText { var x = self; x.fixedW = w; x.align = align; return x }
    func glow() -> SaberText { var x = self; x.glowOn = true; return x }

    private var font: CTFont { SaberUI.font(px) }
    /// Linhas já quebradas palavra a palavra; passando de `maxLines`, a última termina em "…".
    private var lines: [CTLine] {
        let f = font
        guard let lim = fixedW ?? maxW else { return text.components(separatedBy: "\n").map { SaberUI.ctLine($0, f, color) } }
        var strs: [String] = []
        for para in text.components(separatedBy: "\n") {
            var cur = ""
            for word in para.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let tryS = cur.isEmpty ? word : cur + " " + word
                if SaberUI.width(tryS, f) <= lim || cur.isEmpty { cur = tryS } else { strs.append(cur); cur = word }
            }
            strs.append(cur)
        }
        if strs.count > maxLines {
            strs = Array(strs.prefix(maxLines - 1)) + [strs.dropFirst(maxLines - 1).joined(separator: " ")]
        }
        let tok = SaberUI.ctLine("…", f, color)
        return strs.map { s in
            let l = SaberUI.ctLine(s, f, color)
            return CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) > lim ? (CTLineCreateTruncatedLine(l, Double(lim), .end, tok) ?? l) : l
        }
    }

    var size: CGSize {
        let ls = lines, lh = SaberUI.lineHeight(font)
        let w = fixedW ?? ls.map { ceil(CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil))) }.max() ?? 0
        return CGSize(width: w, height: CGFloat(ls.count) * lh + padT + padB)
    }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let ls = lines, f = font, lh = SaberUI.lineHeight(f), s = size, glowOn = glowOn, align = align
        let r = CGRect(x: x, y: y, width: s.width, height: s.height)
        out.append(SaberUI.Placed(rect: r, draw: { c in
            if glowOn { c.saveGState(); c.setShadow(offset: .zero, blur: 14, color: SaberUI.rgb(255, 190, 60, 200)) }
            for (i, l) in ls.enumerated() {
                let ax: CGFloat = align == .left ? r.minX : align == .center ? r.midX : r.maxX
                SaberUI.drawLine(c, l, f, x: ax, top: r.minY + CGFloat(i) * lh + (r.height - CGFloat(ls.count) * lh) / 2, align: align)
            }
            if glowOn { c.restoreGState() }
        }, action: nil, stereoShift: shift))
    }
}

/// Botão (`btn`): pílula com degradê (principal) ou fundo escuro, borda de 3 px, margens de unit/70.
struct SaberButton: SaberNode {
    let text: String, primary: Bool, u: CGFloat, action: () -> Void
    var padH: CGFloat, padV: CGFloat
    let margin: CGFloat
    init(_ t: String, primary: Bool, u: CGFloat, action: @escaping () -> Void) {
        text = t; self.primary = primary; self.u = u; self.action = action
        padH = (u / 14).rounded(.down); padV = (u / 50).rounded(.down); margin = (u / 70).rounded(.down)
    }
    func pad(_ p: (CGFloat, CGFloat)) -> SaberButton { var x = self; x.padH = p.0; x.padV = p.1; return x }
    private var font: CTFont { SaberUI.font(u * (primary ? 0.040 : 0.032)) }
    private var inner: CGSize { CGSize(width: SaberUI.width(text, font) + 2 * padH, height: SaberUI.lineHeight(font) + 2 * padV) }
    var size: CGSize { CGSize(width: inner.width + 2 * margin, height: inner.height + 2 * margin) }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let i = inner, f = font, t = text, primary = primary, padV = padV
        let r = CGRect(x: x + margin, y: y + margin, width: i.width, height: i.height)
        out.append(SaberUI.Placed(rect: r, draw: { c in
            if primary {
                let path = CGPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), cornerWidth: min(90, r.height / 2), cornerHeight: min(90, r.height / 2), transform: nil)
                c.saveGState(); c.addPath(path); c.clip()
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [SaberUI.rgb(104, 36, 206), SaberUI.rgb(176, 96, 255)] as CFArray, locations: [0, 1]) {
                    c.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.midY), end: CGPoint(x: r.maxX, y: r.midY), options: [])
                }
                c.restoreGState()
                c.addPath(path); c.setStrokeColor(SaberUI.rgb(230, 205, 255, 220)); c.setLineWidth(3); c.strokePath()
            } else {
                SaberUI.round(c, r, 90, fill: SaberUI.rgb(34, 18, 62, 210), stroke: SaberUI.rgb(168, 85, 247, 170), width: 3)
            }
            SaberUI.line(c, t, f, SaberUI.rgb(255, 255, 255), x: r.midX, top: r.minY + padV, align: .center)
        }, action: action, stereoShift: shift))
    }
}

/// Nível da música (`diffChip`): cor do nível, selecionado = preenchido com borda de 4 px.
struct SaberDiffChip: SaberNode {
    let name: String, selected: Bool, u: CGFloat, action: () -> Void
    init(_ n: String, selected: Bool, u: CGFloat, action: @escaping () -> Void) { name = n; self.selected = selected; self.u = u; self.action = action }
    private var padH: CGFloat { (u / 22).rounded(.down) }
    private var padV: CGFloat { (u / 90).rounded(.down) }
    private var mH: CGFloat { (u / 110).rounded(.down) }
    private var mV: CGFloat { (u / 90).rounded(.down) }
    private var font: CTFont { SaberUI.font(u * 0.028) }
    private var label: String { name.replacingOccurrences(of: "ExpertPlus", with: "Expert+") }
    private var inner: CGSize { CGSize(width: SaberUI.width(label, font) + 2 * padH, height: SaberUI.lineHeight(font) + 2 * padV) }
    var size: CGSize { CGSize(width: inner.width + 2 * mH, height: inner.height + 2 * mV) }
    static func color(_ name: String) -> CGColor {
        switch name.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "+", with: "plus") {
        case "easy": return SaberUI.rgb(76, 175, 80)
        case "normal": return SaberUI.rgb(33, 150, 243)
        case "hard": return SaberUI.rgb(255, 152, 0)
        case "expert": return SaberUI.rgb(244, 67, 54)
        case "expertplus": return SaberUI.rgb(186, 85, 255)
        default: return SaberUI.rgb(168, 85, 247)
        }
    }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let i = inner, f = font, t = label, sel = selected, col = SaberDiffChip.color(name), padV = padV
        let r = CGRect(x: x + mH, y: y + mV, width: i.width, height: i.height)
        out.append(SaberUI.Placed(rect: r, draw: { c in
            SaberUI.round(c, r, 70, fill: sel ? col : SaberUI.rgb(24, 12, 44, 150), stroke: col, width: sel ? 4 : 2)
            SaberUI.line(c, t, f, sel ? SaberUI.rgb(255, 255, 255) : SaberUI.rgb(220, 205, 245, 220), x: r.midX, top: r.minY + padV, align: .center)
        }, action: action, stereoShift: shift))
    }
}

/// Imagem do título (`adjustViewBounds`, largura fixa).
struct SaberPicture: SaberNode {
    let img: CGImage, w: CGFloat, h: CGFloat
    init(_ img: CGImage, w: CGFloat, h: CGFloat) { self.img = img; self.w = w; self.h = h }
    var size: CGSize { CGSize(width: w, height: h) }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let r = CGRect(x: x, y: y, width: w, height: h), img = img
        out.append(SaberUI.Placed(rect: r, draw: { c in
            // CGContext com origem em cima: desvira a imagem
            c.saveGState(); c.translateBy(x: 0, y: r.minY + r.maxY); c.scaleBy(x: 1, y: -1); c.draw(img, in: r); c.restoreGState()
        }, action: nil, stereoShift: shift))
    }
}

/// Capa da música (`CENTER_CROP`, fundo rgb(30,16,56), borda de 4 px, cantos 28 px, margens unit/40 × unit/60).
struct SaberCover: SaberNode {
    let img: CGImage?, side: CGFloat, u: CGFloat
    private var mH: CGFloat { (u / 40).rounded(.down) }
    private var mV: CGFloat { (u / 60).rounded(.down) }
    init(_ img: CGImage?, side: CGFloat, u: CGFloat) { self.img = img; self.side = side; self.u = u }
    var size: CGSize { CGSize(width: side + 2 * mH, height: side + 2 * mV) }
    func place(x: CGFloat, y: CGFloat, shift: CGFloat?, into out: inout [SaberUI.Placed]) {
        let r = CGRect(x: x + mH, y: y + mV, width: side, height: side), img = img
        out.append(SaberUI.Placed(rect: r, draw: { c in
            let path = CGPath(roundedRect: r, cornerWidth: 28, cornerHeight: 28, transform: nil)
            c.saveGState(); c.addPath(path); c.clip()
            c.setFillColor(SaberUI.rgb(30, 16, 56)); c.fill(r)
            if let im = img {
                let sc = Swift.max(r.width / CGFloat(im.width), r.height / CGFloat(im.height))
                let dw = CGFloat(im.width) * sc, dh = CGFloat(im.height) * sc
                let d = CGRect(x: r.midX - dw / 2, y: r.midY - dh / 2, width: dw, height: dh)
                c.translateBy(x: 0, y: d.minY + d.maxY); c.scaleBy(x: 1, y: -1); c.draw(im, in: d)
            }
            c.restoreGState()
            c.addPath(CGPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerWidth: 28, cornerHeight: 28, transform: nil))
            c.setStrokeColor(SaberUI.rgb(168, 85, 247, 220)); c.setLineWidth(4); c.strokePath()
        }, action: nil, stereoShift: shift))
    }
}
