import StormCore
import StormRender
import StormStreaming
import UIKit

/// Moonlight dentro da telona (`MoonlightPane` do TvApps.kt): escolhe o PC e o app, mostra as mensagens e os seletores
/// "Em qual PC conectar?" (só no iOS, com mais de um PC pareado) e "Qual app abrir no PC?" na própria telona, e o botão "■ Encerrar sessão" sobre o vídeo. A transmissão em si (vídeo,
/// áudio, entrada) é do `VRSessionModel`, que recebe `begin`/`stop`/`end`.
@MainActor
final class VRTvMoonlight {
    static let w = VRTvHome.w, h = VRTvHome.h
    static let unit = CGFloat(min(w, h))

    private let store: MoonlightStore
    weak var renderer: VRRenderer?
    /// Abre a transmissão deste app neste PC (`begin` → `MoonlightSession.start`).
    var begin: ((NvHTTPClient, NvApp) -> Void)?
    /// Desconecta (`session.stop`): o app continua aberto no PC.
    var stopSession: (() -> Void)?
    /// Desconecta e manda o PC fechar o app (`session.endSession`); chama o bloco no fim.
    var endSession: ((@escaping () -> Void) -> Void)?
    /// Depois de ENCERRAR a sessão: a Sala volta para a Home da TV.
    var onExit: (() -> Void)?

    private let conv = NV12Converter(width: VRTvMoonlight.w, height: VRTvMoonlight.h)
    private var gen = 0                         // invalida respostas de rede de uma abertura anterior
    private var opening = false
    private(set) var session = false            // transmissão pedida e não terminada
    private(set) var endVisible = false
    private(set) var picker: Picker?

    init(store: MoonlightStore) { self.store = store }

    // MARK: mensagens (o TextView `msg` sobre o fundo preto)

    func say(_ t: String) {
        guard let pb = conv.render({ c in Self.drawMessage(c, t) }) else { return }
        renderer?.setVideo(pb)
    }

    static func drawMessage(_ c: CGContext, _ t: String) {
        c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        UIGraphicsPushContext(c)
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: unit * 0.04), .foregroundColor: UIColor.white, .paragraphStyle: p]
        let r = (t as NSString).boundingRect(with: CGSize(width: CGFloat(w), height: CGFloat(h)), options: .usesLineFragmentOrigin, attributes: a, context: nil)
        (t as NSString).draw(with: CGRect(x: 0, y: (CGFloat(h) - r.height) / 2, width: CGFloat(w), height: r.height),
                             options: .usesLineFragmentOrigin, attributes: a, context: nil)
        UIGraphicsPopContext()
    }

    // MARK: abrir / fechar

    /// `open()`: o PC pareado e o app escolhido para a TV (padrão "Desktop"), ou o seletor se `askapp`.
    /// Divergência aprovada (2026-12-08): o Android abre sempre o primeiro PC pareado da lista, sem avisar; aqui, com
    /// mais de um PC pareado, a telona pergunta em qual conectar.
    func open() {
        if session || opening || picker != nil { return }
        let ips = store.pairedHosts()
        guard let first = ips.first else {
            say("Nenhum PC pareado.\nAbra “Moonlight” na tela inicial do app StormVR e pareie o PC."); return
        }
        if ips.count > 1 {
            gen += 1
            picker = Picker(kind: .hosts(ips.map { (ip: $0, name: store.lastKnownName($0) ?? "PC") }))
            drawPicker()
            return
        }
        connect(first)
    }

    private func connect(_ ip: String) {
        say("Conectando a \(ip)...")
        opening = true
        gen += 1
        let g = gen
        Task { @MainActor in
            defer { if g == self.gen { self.opening = false } }
            do {
                let http = try store.client(for: ip)
                let apps = try await http.appList()
                guard g == self.gen else { return }
                if apps.isEmpty { say("O PC não tem apps no Sunshine."); return }
                if store.askApp && apps.count > 1 { showPicker(http, apps); return }
                let tv = store.tvApp
                let app = apps.first { $0.appName.caseInsensitiveCompare(tv) == .orderedSame }
                    ?? apps.first { $0.appName.caseInsensitiveCompare("Desktop") == .orderedSame } ?? apps[0]
                start(http, app)
            } catch {
                guard g == self.gen else { return }
                say("Erro ao conectar: \((error as? NvHTTPError)?.description ?? error.localizedDescription)")
            }
        }
    }

    private func start(_ http: NvHTTPClient, _ app: NvApp) {
        session = true
        begin?(http, app)
    }

    /// `close()`: some o seletor, para a transmissão, esconde o botão.
    func close() {
        gen += 1
        opening = false
        picker = nil
        if session { session = false; stopSession?() }
        setEnd(false)
    }

    /// "■ Encerrar sessão": desconecta E manda o PC fechar o app (o "Home" só sai e deixa o jogo rodando no PC).
    func end() {
        guard session else { return }
        session = false
        setEnd(false)
        say("Encerrando a sessão no PC...")
        endSession? { [weak self] in self?.onExit?() }
    }

    // MARK: estados da transmissão (`MoonlightSession.Events`)

    func onStatus(_ t: String) { if session { say(t) } }
    func onStarted() { if session { setEnd(true) } }
    func onEnded(code: Int32, message: String) {
        guard session else { return }
        session = false
        setEnd(false)
        say("Transmissão encerrada" + (code != 0 ? " (erro \(code))" : "") + (message.isEmpty ? "" : "\n\(message)") + "\nToque em ⌂ e abra de novo.")
    }

    // MARK: botão "■ Encerrar sessão" (canto de cima à direita, margem 24)

    static let endText = "■  Encerrar sessão"
    /// Densidade do display virtual da telona: `dpiFor() = (160 · 1600 / WIDTHS[widthIdx]).toInt()`, ou seja, muda com o
    /// zoom do navegador (1,25 na largura padrão de 1280 px).
    static func density(pageWidth: CGFloat) -> CGFloat { CGFloat(Int(160 * CGFloat(w) / pageWidth)) / 160 }
    private(set) var density = VRTvMoonlight.density(pageWidth: 1280)
    func setDensity(_ d: CGFloat) {
        guard d != density else { return }
        density = d
        if endVisible { setEnd(true) }
    }
    /// 15 sp (texto) com padding de 26/12 px, cantos de 40 px e margem de 24 px (valores em px do original).
    var endFont: UIFont { UIFont.systemFont(ofSize: 15 * density) }
    var endRect: CGRect {
        let s = (Self.endText as NSString).size(withAttributes: [.font: endFont])
        let bw = ceil(s.width) + 52, bh = ceil(endFont.lineHeight) + 24
        return CGRect(x: CGFloat(Self.w) - 24 - bw, y: 24, width: bw, height: bh)
    }

    private func setEnd(_ on: Bool) {
        endVisible = on
        guard on else { renderer?.setTvOverlay(nil); return }
        let r = endRect, font = endFont
        renderer?.setTvOverlay(r) { c in
            c.clear(CGRect(origin: .zero, size: r.size))
            UIGraphicsPushContext(c)
            UIColor(red: 120 / 255, green: 36 / 255, blue: 200 / 255, alpha: 200 / 255).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerRadius: min(40, r.height / 2)).fill()
            let p = NSMutableParagraphStyle(); p.alignment = .center
            let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: p]
            (Self.endText as NSString).draw(in: CGRect(x: 0, y: 12, width: r.width, height: r.height - 24), withAttributes: a)
            UIGraphicsPopContext()
        }
    }

    // MARK: toques que ficam na própria telona (seletor e botão); o resto vai para o PC

    private var downOn: [Int: Int] = [:]                // ponteiro → 0 botão, 1 seletor
    private var downX: [Int: CGFloat] = [:], downScroll: [Int: CGFloat] = [:], dragging: [Int: Bool] = [:]

    /// true = o toque é da telona (não vai para o PC).
    func pointerDown(_ k: Int, u: Float, v: Float) -> Bool {
        let p = CGPoint(x: CGFloat(u) * CGFloat(Self.w), y: CGFloat(v) * CGFloat(Self.h))
        if let pk = picker {
            downOn[k] = 1; downX[k] = p.x; downScroll[k] = pk.scroll; dragging[k] = false
            return true
        }
        if endVisible && endRect.contains(p) { downOn[k] = 0; return true }
        return downOn[k] != nil
    }

    func pointerMove(_ k: Int, u: Float, v: Float) -> Bool {
        guard let on = downOn[k] else { return false }
        if on == 1, var pk = picker, let x0 = downX[k], let s0 = downScroll[k] {
            let x = CGFloat(u) * CGFloat(Self.w)
            if abs(x - x0) > touchSlop { dragging[k] = true }
            if dragging[k] == true { pk.scroll = Picker.clampScroll(s0 - (x - x0), count: pk.count); picker = pk; drawPicker() }
        }
        return true
    }

    func pointerUp(_ k: Int, u: Float, v: Float) -> Bool {
        guard let on = downOn.removeValue(forKey: k) else { return false }
        let p = CGPoint(x: CGFloat(u) * CGFloat(Self.w), y: CGFloat(v) * CGFloat(Self.h))
        if on == 0 { if endRect.contains(p) { end() } }
        else if dragging[k] != true, let pk = picker, let i = pk.card(at: p) {
            picker = nil
            switch pk.kind {
            case .hosts(let hosts):
                connect(hosts[i].ip)
            case .apps(let http, let apps):
                let app = apps[i]
                store.tvApp = app.appName                      // o escolhido vira o app da TV
                start(http, app)
            }
        }
        downX[k] = nil; downScroll[k] = nil; dragging[k] = nil
        return true
    }

    /// Movimento mínimo para virar rolagem: `scaledTouchSlop` = 8 dp (`(int)(8 · densidade + 0,5)`).
    var touchSlop: CGFloat { CGFloat(Int(8 * density + 0.5)) }

    // MARK: seletores "Em qual PC conectar?" e "Qual app abrir no PC?"

    struct Picker {
        enum Kind {
            case hosts([(ip: String, name: String)])
            case apps(NvHTTPClient, [NvApp])
        }
        let kind: Kind
        var images: [Int: CGImage] = [:]
        var scroll: CGFloat = 0

        static let cw = (unit * 0.36).rounded(.down), ch = (cw * 4 / 3).rounded(.down)
        static let pad: CGFloat = 24, margin: CGFloat = 14, cardPad: CGFloat = 10, cardPadBottom: CGFloat = 14
        static let titleFont = UIFont.systemFont(ofSize: unit * 0.06), nameFont = UIFont.systemFont(ofSize: unit * 0.05)
        static var cardW: CGFloat { cw + 2 * cardPad }
        static var cardH: CGFloat { cardPad + ch + ceil(nameFont.lineHeight) + cardPadBottom }
        static var rowH: CGFloat { pad * 2 + cardH }
        /// Título e fileira centrados juntos na vertical.
        static var titleTop: CGFloat { ((CGFloat(h) - ceil(titleFont.lineHeight) - rowH) / 2).rounded(.down) }
        static var rowTop: CGFloat { titleTop + ceil(titleFont.lineHeight) }
        static func rowWidth(_ n: Int) -> CGFloat { pad * 2 + CGFloat(n) * (cardW + 2 * margin) }
        static func clampScroll(_ s: CGFloat, count: Int) -> CGFloat { min(max(s, 0), max(rowWidth(count) - CGFloat(w), 0)) }

        /// Cartão `i` em pixels da telona (a fileira começa à esquerda, como no HorizontalScrollView, e rola).
        func cardRect(_ i: Int) -> CGRect {
            CGRect(x: Self.pad + Self.margin + CGFloat(i) * (Self.cardW + 2 * Self.margin) - scroll,
                   y: Self.rowTop + Self.pad, width: Self.cardW, height: Self.cardH)
        }
        var count: Int {
            switch kind { case .hosts(let h): return h.count; case .apps(_, let a): return a.count }
        }
        var title: String {
            switch kind { case .hosts: return "Em qual PC conectar?"; case .apps: return "Qual app abrir no PC?" }
        }
        func card(at p: CGPoint) -> Int? { (0..<count).first { cardRect($0).contains(p) } }
    }

    private func showPicker(_ http: NvHTTPClient, _ apps: [NvApp]) {
        picker = Picker(kind: .apps(http, apps))
        drawPicker()
        let g = gen
        Task { @MainActor in                                   // imagens (box art do Sunshine), uma por vez
            for app in apps {
                guard g == self.gen, self.picker != nil else { return }
                if let d = try? await http.boxArt(appId: app.appId), let img = UIImage(data: d)?.cgImage, g == self.gen, self.picker != nil {
                    self.picker?.images[app.appId] = img
                    self.drawPicker()
                }
            }
        }
    }

    private func drawPicker() {
        guard let pk = picker, let pb = conv.render({ c in Self.drawPicker(c, pk) }) else { return }
        renderer?.setVideo(pb)
    }

    static func drawPicker(_ c: CGContext, _ pk: Picker) {
        c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let bg = UIColor(red: 9 / 255, green: 5 / 255, blue: 16 / 255, alpha: 235 / 255)
        c.setFillColor(bg.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        UIGraphicsPushContext(c)
        let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineBreakMode = .byTruncatingTail
        (pk.title as NSString).draw(in: CGRect(x: 0, y: Picker.titleTop, width: CGFloat(w), height: ceil(Picker.titleFont.lineHeight)),
                                    withAttributes: [.font: Picker.titleFont, .foregroundColor: UIColor.white, .paragraphStyle: p])
        for i in 0..<pk.count {
            let r = pk.cardRect(i)
            guard r.maxX > 0, r.minX < CGFloat(w) else { continue }
            UIColor(red: 22 / 255, green: 13 / 255, blue: 38 / 255, alpha: 1).setFill()
            UIBezierPath(roundedRect: r, cornerRadius: unit * 0.03).fill()
            let ir = CGRect(x: r.minX + Picker.cardPad, y: r.minY + Picker.cardPad, width: Picker.cw, height: Picker.ch)
            UIColor(red: 40 / 255, green: 24 / 255, blue: 70 / 255, alpha: 1).setFill()
            UIRectFill(ir)
            let label: String
            switch pk.kind {
            case .hosts(let hosts):                            // nome do PC no lugar da imagem, IP embaixo
                label = hosts[i].ip
                let f = UIFont.systemFont(ofSize: unit * 0.06, weight: .semibold)
                let lh = ceil(f.lineHeight) * 3
                (hosts[i].name as NSString).draw(with: CGRect(x: ir.minX + 8, y: ir.midY - lh / 2, width: ir.width - 16, height: lh),
                                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                                 attributes: [.font: f, .foregroundColor: UIColor.white, .paragraphStyle: p], context: nil)
            case .apps(_, let apps):
                label = apps[i].appName
                if let img = pk.images[apps[i].appId] {        // CENTER_CROP
                    let s = max(ir.width / CGFloat(img.width), ir.height / CGFloat(img.height))
                    let dw = CGFloat(img.width) * s, dh = CGFloat(img.height) * s
                    c.saveGState(); c.clip(to: ir)
                    UIImage(cgImage: img).draw(in: CGRect(x: ir.midX - dw / 2, y: ir.midY - dh / 2, width: dw, height: dh))
                    c.restoreGState()
                }
            }
            (label as NSString).draw(in: CGRect(x: ir.minX, y: ir.maxY, width: Picker.cw, height: ceil(Picker.nameFont.lineHeight)),
                                           withAttributes: [.font: Picker.nameFont, .foregroundColor: UIColor.white, .paragraphStyle: p])
        }
        UIGraphicsPopContext()
    }
}
