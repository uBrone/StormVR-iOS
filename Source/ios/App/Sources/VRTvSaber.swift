import CoreGraphics
import CoreText
import CoreVideo
import ImageIO
import StormRender
import StormSaber
import UIKit

/// StormSaber dentro da telona da Sala (`StormSaberPane` com `handleTouch = false` no display virtual de 1600 × 900).
/// A cena é a do jogo avulso (`SaberScene`); os menus, os botões do canto e o texto de baixo são desenhados aqui com as
/// medidas do original (`unit` = 900 px, textos em `unit × tamanho`), e o laser ou a pinça da Sala clicam neles como
/// toques. Os sabres vêm dos controles e dos dedos da Sala (`setSaber`). Sem cabeça: a cena fica olhando para a frente,
/// como o painel na telona (a Sala não chama `setHead`).
@MainActor
final class VRTvSaber {

    let session = SaberSession()
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let scene = SaberScene()
    private let conv = NV12Converter(width: Int(SaberUI.w), height: Int(SaberUI.h))
    private var timer: Timer?
    private var lastT: Double = 0
    private var frameN = 0
    private var placed: [SaberUI.Placed] = []
    private var down: [Int: Int] = [:]
    private var covers: [URL: CGImage] = [:]

    init() {
        session.drivenExternally = true
        scene.hudInScene = false
    }

    // MARK: visibilidade (`onVisibilityChanged`) e fim

    /// A telona passou a mostrar o StormSaber: o jogo volta a andar e a música continua de onde parou.
    func show() {
        guard timer == nil else { return }
        lastT = 0
        if session.screen == .playing { session.audio.resume() }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    /// Saiu da telona: o jogo para de andar (o `onDraw` deixa de ser chamado) e o áudio pausa.
    func hide() {
        timer?.invalidate(); timer = nil
        session.audio.pause()
        down.removeAll()
    }

    /// A Sala fechou: para o jogo e o áudio (os controles são da Sala, não do jogo).
    func close() {
        hide()
        session.game.stop()
        session.audio.stop()
    }

    /// Direção em que o controle (ou o dedo) aponta, no referencial do laser; `on = false` desliga o sabre.
    func setSaber(_ i: Int, _ d: SIMD3<Float>, on: Bool) {
        session.game.setSaber(i, dx: d.x, dy: d.y, dz: d.z, on: on)
    }

    /// Lado e altura da cabeça (`setBody`): para desviar das paredes.
    func setBody(x: Float, z: Float) { session.game.bodyX = x; session.game.bodyZ = z }

    // MARK: quadro

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastT == 0 ? 0.016 : Float(min(max(now - lastT, 0.001), 0.05))
        lastT = now
        session.tick(dt: dt)
        scene.advance(dt: dt, playing: session.screen == .playing)
        frameN += 1
        guard frameN % 2 == 0 else { return }                        // desenho na CPU: a imagem a 30 quadros/s, o jogo a 60
        placed = layout()
        if let pb = conv.render({ [self] c in draw(c) }) { onFrame?(pb) }
    }

    private func draw(_ c: CGContext) {
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        c.setFillColor(SaberUI.rgb(8, 6, 14)); c.fill(CGRect(x: 0, y: 0, width: SaberUI.w, height: SaberUI.h))
        scene.draw(c, session, w: SaberUI.w, h: SaberUI.h, head: false)
        if session.stereo {                                           // drawOverlay: menu, texto e "Menu" em cada olho
            let d = Self.disp
            for (ox, shift) in [(CGFloat(0), d), (SaberUI.w / 2, -d)] {
                c.saveGState()
                c.clip(to: CGRect(x: ox, y: 0, width: SaberUI.w / 2, height: SaberUI.h))
                for p in placed where p.stereoShift != nil {
                    c.saveGState(); c.translateBy(x: ox - p.stereoShift! + shift, y: 0); p.draw(c); c.restoreGState()
                }
                c.restoreGState()
            }
        } else {
            for p in placed { p.draw(c) }
        }
    }

    /// Deslocamento de cada olho no plano do menu (`ipd / 2 × f / UI_D`, f = 1,05 × altura).
    private static var disp: CGFloat { CGFloat(0.064 / 2) * SaberUI.h * 1.05 / 2.2 }

    // MARK: toques (laser e pinça da Sala, ou o dedo na tela cheia)

    func pointerDown(_ k: Int, u: Float, v: Float) -> Bool {
        if let i = hit(u: u, v: v) { down[k] = i } else { down[k] = nil }
        return true
    }
    func pointerMove(_ k: Int, u: Float, v: Float) -> Bool { true }
    func pointerUp(_ k: Int, u: Float, v: Float) -> Bool {
        // clique de view do Android: soltar em cima da mesma view em que encostou
        if let i = down.removeValue(forKey: k), hit(u: u, v: v) == i, placed.indices.contains(i) { placed[i].action?() }
        return true
    }

    private func hit(u: Float, v: Float) -> Int? {
        let x = CGFloat(u) * SaberUI.w, y = CGFloat(v) * SaberUI.h
        if !session.stereo { return placed.lastIndex { $0.action != nil && $0.rect.contains(CGPoint(x: x, y: y)) } }
        // onTouchEvent em estéreo: o toque num olho vira um ponto no menu daquele olho
        let left = x < SaberUI.w / 2, d = Self.disp
        let px = left ? x - SaberUI.w / 4 - d : x - 3 * SaberUI.w / 4 + d
        return placed.lastIndex { p in
            guard p.action != nil, let s = p.stereoShift else { return false }
            return p.rect.contains(CGPoint(x: SaberUI.w / 4 + s + px, y: y))
        }
    }

    // MARK: montagem da tela (as Views do StormSaberPane)

    private func layout() -> [SaberUI.Placed] {
        var out: [SaberUI.Placed] = []
        let s = session, u = SaberUI.unit, stereo = s.stereo
        // menu central (painel com degradê), escondido durante o jogo
        if s.screen != .playing {
            let col = SaberColumn(items: menuItems())
            let inner = col.size
            let padH = (u / 22).rounded(.down), padV = (u / 26).rounded(.down)
            let mw = max(inner.width + 2 * padH, (u * 1.05).rounded(.down)), mh = inner.height + 2 * padV
            let r = CGRect(x: ((SaberUI.w - mw) / 2).rounded(.down), y: ((SaberUI.h - mh) / 2).rounded(.down), width: mw, height: mh)
            let sh: CGFloat? = SaberUI.w / 4
            out.append(SaberUI.Placed(rect: r, draw: { c in SaberUI.panelBg(c, r) }, action: nil, stereoShift: sh))
            col.place(x: r.minX + padH, y: r.minY + padV, width: mw - 2 * padH, shift: sh, into: &out)
        }
        // texto de baixo (hud): aviso no jogo ou o status nos menus
        let ht: String
        if s.screen != .playing { ht = s.status }
        else if !s.game.active[0] && !s.game.active[1] { ht = "Ligue os controles (ESP32/celular) para jogar" }
        else { ht = "" }
        if !ht.isEmpty {
            let f = SaberUI.font(u * 0.04), lh = SaberUI.lineHeight(f)
            let r = CGRect(x: 0, y: SaberUI.h - 24 - lh, width: SaberUI.w, height: lh)
            out.append(SaberUI.Placed(rect: r, draw: { c in
                c.saveGState(); c.setShadow(offset: .zero, blur: 8, color: SaberUI.rgb(0, 0, 0))
                SaberUI.line(c, ht, f, SaberUI.rgb(255, 255, 255), x: r.midX, top: r.minY, align: .center)
                c.restoreGState()
            }, action: nil, stereoShift: SaberUI.w / 4))
        }
        // botões do canto (chips): Visão, Sabres e Menu
        let chips: [(String, () -> Void, Bool)] = [
            (s.stereo ? "Visão: ESTÉREO SBS" : "Visão: MONO", { s.stereo.toggle() }, !stereo),
            ("Sabres: " + (s.twoSabers ? "2" : "1"), { s.twoSabers.toggle() }, !stereo),
            ("Menu", { if s.screen == .playing { s.endGame() } else { s.showTitle() } }, !stereo || s.screen == .playing)]
        for (k, ch) in chips.enumerated() where ch.2 {
            let f = SaberUI.font(u * 0.028), tw = SaberUI.width(ch.0, f), lh = SaberUI.lineHeight(f)
            let r = CGRect(x: SaberUI.w - 24 - (tw + 52), y: 24 + (u * 0.07 * CGFloat(k)).rounded(.down), width: tw + 52, height: lh + 24)
            out.append(SaberUI.Placed(rect: r, draw: { c in
                SaberUI.round(c, r, 40, fill: SaberUI.rgb(30, 16, 56, 190), stroke: SaberUI.purple, width: 2)
                SaberUI.line(c, ch.0, f, SaberUI.rgb(255, 255, 255), x: r.midX, top: r.minY + 12, align: .center)
            }, action: ch.1, stereoShift: k == 2 ? SaberUI.w / 2 : nil))
        }
        return out
    }

    private func menuItems() -> [SaberNode] {
        let s = session, u = SaberUI.unit
        func tv(_ t: String, _ size: CGFloat, _ c: CGColor = SaberUI.rgb(255, 255, 255)) -> SaberText { SaberText(t, u * size, c) }
        func btn(_ t: String, primary: Bool = false, _ a: @escaping () -> Void) -> SaberButton { SaberButton(t, primary: primary, action: a) }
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
                        SaberRow([btn("Atualizar lista", primary: true) { s.rescan(); s.showSongs() }, btn("‹  Voltar") { s.showTitle() }])]
            }
            let k = min(max(s.songIdx, 0), s.songs.count - 1), song = s.songs[k]
            let side = (u * 0.30).rounded(.down), arrowPad = ((u / 24).rounded(.down), (u / 14).rounded(.down))
            var chips: [SaberNode] = []
            for (j, d) in song.diffs.enumerated() {
                chips.append(SaberDiffChip(d.name, selected: j == s.diffIdx) { s.diffIdx = j; s.showSongs() })
            }
            return [tv("ESCOLHA A MÚSICA", 0.024, SaberUI.rgb(200, 170, 250, 210)),
                    SaberRow([btn("◀") { s.nextSong(-1) }.pad(arrowPad),
                         SaberCover(cover(song), side: side),
                         btn("▶") { s.nextSong(1) }.pad(arrowPad)]),
                    tv(song.name, 0.046).limit(w: (u * 0.95).rounded(.down), lines: 2),
                    tv(song.artist, 0.028, SaberUI.purple).limit(w: (u * 0.95).rounded(.down), lines: 1),
                    tv("♪ \(Int(song.bpm)) BPM    ·    \(k + 1) / \(s.songs.count)", 0.024, SaberUI.rgb(220, 200, 255, 210))
                        .pad(t: (u / 90).rounded(.down), b: (u / 90).rounded(.down)),
                    SaberRow(chips),
                    SaberRow([btn("▶   Jogar", primary: true) { s.play() }, btn("‹  Voltar") { s.showTitle() }])]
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
}

/// Medidas e desenho comuns da telona do StormSaber (sem ator: usados pelas views do menu).
enum SaberUI {
    static let w = CGFloat(VRScreen.texW), h = CGFloat(VRScreen.texH)
    static let unit = min(w, h)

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
        guard let lim = fixedW ?? maxW else { return text.components(separatedBy: "
").map { SaberUI.ctLine($0, f, color) } }
        var strs: [String] = []
        for para in text.components(separatedBy: "
") {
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
    let text: String, primary: Bool, action: () -> Void
    var padH = (SaberUI.unit / 14).rounded(.down), padV = (SaberUI.unit / 50).rounded(.down)
    let margin = (SaberUI.unit / 70).rounded(.down)
    init(_ t: String, primary: Bool, action: @escaping () -> Void) { text = t; self.primary = primary; self.action = action }
    func pad(_ p: (CGFloat, CGFloat)) -> SaberButton { var x = self; x.padH = p.0; x.padV = p.1; return x }
    private var font: CTFont { SaberUI.font(SaberUI.unit * (primary ? 0.040 : 0.032)) }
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
    let name: String, selected: Bool, action: () -> Void
    init(_ n: String, selected: Bool, action: @escaping () -> Void) { name = n; self.selected = selected; self.action = action }
    private let padH = (SaberUI.unit / 22).rounded(.down), padV = (SaberUI.unit / 90).rounded(.down)
    private let mH = (SaberUI.unit / 110).rounded(.down), mV = (SaberUI.unit / 90).rounded(.down)
    private var font: CTFont { SaberUI.font(SaberUI.unit * 0.028) }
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
        let i = inner, f = font, t = label, sel = selected, col = SaberUI.color(name), padV = padV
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
    let img: CGImage?, side: CGFloat
    private let mH = (SaberUI.unit / 40).rounded(.down), mV = (SaberUI.unit / 60).rounded(.down)
    init(_ img: CGImage?, side: CGFloat) { self.img = img; self.side = side }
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
