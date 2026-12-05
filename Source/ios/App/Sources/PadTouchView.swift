import StormCore
import UIKit

/// Controle na tela (`PadView.kt`, multitoque): analógico, Trigger, R2, Grip, A, B, X, Y, Start e L3.
///  - MODO CONTROLE: cada botão pode ser ATIVADO/DESATIVADO; o analógico também (e pode ser FIXO ou FLUTUANTE).
///  - Analógico flutuante: o dedo começando em QUALQUER lugar vazio da tela (fora de outro botão) vira o analógico, com
///    o centro onde encostou. Em qualquer modo, o dedo que começa no analógico fica "preso" a ele até sair da tela.
///  - Os botões valem pela posição ATUAL de cada dedo (deslizar de um botão para outro troca o botão).
///  - MODO EDIÇÃO: arraste qualquer item para mudar a posição; toque para selecionar (a barra de baixo ativa/desativa,
///    muda o tamanho etc.).
/// layout 0 = analógico à esquerda / botões à direita; 1 = espelhado (canhoto). Toque no canto superior direito (≡)
/// volta ao menu. Salvo nas mesmas chaves do original (`pad_<id>` = "ativo|cx|cy|escala", `pad_stick`).
/// Medidas em pontos do iOS: traços e cantos do original (em pixels) divididos por ~2,5.
final class PadTouchView: UIView {
    final class Item {
        let id: String, label: String, bit: Int, dcx: CGFloat, dcy: CGFloat, dw: CGFloat, dh: CGFloat, round: Bool
        var enabled = true, cx: CGFloat, cy: CGFloat, scale: CGFloat = 1
        init(_ id: String, _ label: String, _ bit: UInt16, _ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ round: Bool) {
            self.id = id; self.label = label; self.bit = Int(bit); dcx = cx; dcy = cy; dw = w; dh = h; self.round = round
            self.cx = cx; self.cy = cy
        }
    }

    private let prefs: UserDefaults
    var layout = 0 { didSet { setNeedsDisplay() } }
    var info = "" { didSet { setNeedsDisplay() } }
    /// Modo "6DoF por bolinhas": mostra o padrão de bolinhas para o celular do headset medir a posição.
    var dots = false { didSet { setNeedsDisplay() } }
    var onMenu: (() -> Void)?
    var onChange: ((Int, Float, Float) -> Void)?
    var onSelect: ((String?) -> Void)?

    var editMode = false {
        didSet { if !editMode { selectedId = nil; onSelect?(nil) }; releaseAll(); setNeedsDisplay() }
    }
    private(set) var selectedId: String?

    // posições normalizadas (x: fração da largura, y: fração da altura; w/h: fração da largura)
    let items: [Item] = [
        Item("trigger", "Trigger", Kbt.Button.trigger, 0.83, 0.89, 0.30, 0.20, false),
        Item("r2", "R2", Kbt.Button.r2, 0.50, 0.89, 0.28, 0.20, false),
        Item("grip", "Grip", Kbt.Button.grip, 0.17, 0.89, 0.28, 0.20, false),
        Item("a", "A", Kbt.Button.a, 0.62, 0.62, 0.19, 0.19, true),
        Item("b", "B", Kbt.Button.b, 0.86, 0.62, 0.19, 0.19, true),
        Item("x", "X", Kbt.Button.x, 0.62, 0.47, 0.15, 0.15, true),
        Item("y", "Y", Kbt.Button.y, 0.86, 0.47, 0.15, 0.15, true),
        Item("start", "Start", Kbt.Button.start, 0.74, 0.36, 0.30, 0.07, false),
        Item("l3", "L3", Kbt.Button.l3, 0.27, 0.42, 0.14, 0.14, true),
    ]
    // analógico (pseudo-item "stick")
    var stickEnabled = true
    var stickFloating = false
    private var stickCx: CGFloat = 0.27, stickCy: CGFloat = 0.64, stickScale: CGFloat = 1
    private let stickRf: CGFloat = 0.21

    private var points: [ObjectIdentifier: CGPoint] = [:]
    private var stickTouch: ObjectIdentifier?
    private var stickO = CGPoint.zero                           // origem do analógico (centro fixo ou onde o dedo encostou)
    private(set) var bits = 0
    private(set) var stickX: Float = 0, stickY: Float = 0
    private var dragTouch: ObjectIdentifier?
    private var dragD = CGPoint.zero

    init(prefs: UserDefaults) {
        self.prefs = prefs
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        isOpaque = true
        contentMode = .redraw
        load()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func fx(_ x: CGFloat) -> CGFloat { layout == 1 ? 1 - x : x }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }
    /// Máscara dos botões ATIVOS (o gamepad só vale para botões ativos).
    func enabledMask() -> Int { items.reduce(0) { $1.enabled ? $0 | $1.bit : $0 } }

    private func rectOf(_ b: Item) -> CGRect {
        let w = bounds.width, h = bounds.height
        let cx = fx(b.cx) * w, cy = b.cy * h
        let hw = b.dw * b.scale * w / 2
        let hh = b.round ? hw : b.dh * b.scale * h / 2
        return CGRect(x: cx - hw, y: cy - hh, width: 2 * hw, height: 2 * hh)
    }
    private var stickR: CGFloat { stickRf * stickScale * bounds.width }
    private var stickCenter: CGPoint { CGPoint(x: fx(stickCx) * bounds.width, y: stickCy * bounds.height) }
    private func menuZone(_ p: CGPoint) -> Bool { p.x > bounds.width * 0.80 && p.y < bounds.height * 0.10 }

    // MARK: persistência

    private func load() {
        for i in items {
            if let v = prefs.string(forKey: "pad_" + i.id)?.split(separator: "|", omittingEmptySubsequences: false), v.count >= 4 {
                i.enabled = v[0] == "1"
                i.cx = Float(v[1]).map { CGFloat($0) } ?? i.dcx
                i.cy = Float(v[2]).map { CGFloat($0) } ?? i.dcy
                i.scale = min(max(Float(v[3]).map { CGFloat($0) } ?? 1, 0.5), 2.2)
            } else if prefs.object(forKey: "ios.en." + i.id) != nil {
                i.enabled = prefs.bool(forKey: "ios.en." + i.id)           // ajuste das versões anteriores do iOS
            }
        }
        if let s = prefs.string(forKey: "pad_stick")?.split(separator: "|", omittingEmptySubsequences: false), s.count >= 5 {
            stickEnabled = s[0] == "1"
            stickCx = Float(s[1]).map { CGFloat($0) } ?? 0.27; stickCy = Float(s[2]).map { CGFloat($0) } ?? 0.64
            stickScale = min(max(Float(s[3]).map { CGFloat($0) } ?? 1, 0.5), 2.2); stickFloating = s[4] == "1"
        } else {
            if prefs.object(forKey: "ios.stick") != nil { stickEnabled = prefs.bool(forKey: "ios.stick") }
            stickFloating = prefs.bool(forKey: "ios.stickfloat")
        }
    }

    func save() {
        func f(_ x: CGFloat) -> String { "\(Float(x))" }
        for i in items { prefs.set((i.enabled ? "1" : "0") + "|" + f(i.cx) + "|" + f(i.cy) + "|" + f(i.scale), forKey: "pad_" + i.id) }
        prefs.set((stickEnabled ? "1" : "0") + "|" + f(stickCx) + "|" + f(stickCy) + "|" + f(stickScale) + "|" + (stickFloating ? "1" : "0"),
                  forKey: "pad_stick")
    }

    func resetLayout() {
        for i in items { i.enabled = true; i.cx = i.dcx; i.cy = i.dcy; i.scale = 1 }
        stickEnabled = true; stickFloating = false; stickCx = 0.27; stickCy = 0.64; stickScale = 1
        save(); setNeedsDisplay()
    }

    // MARK: edição (chamado pela barra de baixo)

    func selectedEnabled() -> Bool { selectedId == "stick" ? stickEnabled : item(selectedId ?? "")?.enabled ?? false }
    func toggleSelected() {
        guard let id = selectedId else { return }
        if id == "stick" { stickEnabled.toggle() } else { item(id)?.enabled.toggle() }
        save(); setNeedsDisplay(); emit()
    }
    func scaleSelected(_ f: CGFloat) {
        guard let id = selectedId else { return }
        if id == "stick" { stickScale = min(max(stickScale * f, 0.5), 2.2) } else if let i = item(id) { i.scale = min(max(i.scale * f, 0.5), 2.2) }
        save(); setNeedsDisplay()
    }
    func toggleFloating() { stickFloating.toggle(); save(); setNeedsDisplay() }

    // MARK: desenho

    private func accent(_ a: CGFloat = 255) -> UIColor { UIColor(red: 157 / 255, green: 78 / 255, blue: 1, alpha: a / 255) }
    private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 255) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a / 255)
    }
    /// Texto centrado em x com a LINHA DE BASE em y (como `drawText` com `Align.CENTER`).
    private func text(_ s: String, x: CGFloat, base: CGFloat, size: CGFloat, color: UIColor) {
        let f = UIFont.systemFont(ofSize: size)
        let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
        let w = (s as NSString).size(withAttributes: a).width
        (s as NSString).draw(at: CGPoint(x: x - w / 2, y: base - f.ascender), withAttributes: a)
    }

    override func draw(_ r: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width, h = bounds.height
        let cs = CGColorSpaceCreateDeviceRGB()
        if let g = CGGradient(colorsSpace: cs, colors: [rgb(14, 8, 26).cgColor, rgb(30, 14, 56).cgColor] as CFArray, locations: [0, 1]) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        }
        if dots { drawDots() }
        text(editMode ? "MODO EDIÇÃO — arraste os itens" : info, x: w / 2, base: h * 0.07, size: w * 0.045, color: rgb(255, 255, 255, 200))
        text(editMode ? "toque num item para ativar/desativar ou mudar o tamanho" : "Aponte com a borda de cima do celular",
             x: w / 2, base: h * 0.13, size: w * 0.035, color: rgb(210, 180, 255, 130))
        text("≡", x: w * 0.92, base: h * 0.06, size: w * 0.09, color: rgb(255, 255, 255, 200))

        // analógico
        if stickEnabled || editMode {
            let sr = stickR, active = stickTouch != nil
            let sc = active ? stickO : stickCenter
            let dim = !stickEnabled
            let ring = UIBezierPath(ovalIn: CGRect(x: sc.x - sr, y: sc.y - sr, width: 2 * sr, height: 2 * sr))
            (dim ? rgb(90, 60, 130, 60) : stickFloating && !active && !editMode ? rgb(60, 34, 110, 60) : rgb(44, 24, 78)).setFill()
            ring.fill()
            (dim ? rgb(157, 78, 255, 90) : accent(stickFloating && !active ? 120 : 255)).setStroke()
            ring.lineWidth = 1.6; ring.stroke()
            (dim ? rgb(196, 148, 255, 80) : rgb(176, 110, 255)).setFill()
            let kx = sc.x + CGFloat(stickX) * sr * 0.7, ky = sc.y - CGFloat(stickY) * sr * 0.7, kr = sr * 0.36
            UIBezierPath(ovalIn: CGRect(x: kx - kr, y: ky - kr, width: 2 * kr, height: 2 * kr)).fill()
            if editMode || (stickFloating && !active) {
                text(stickFloating ? "analógico (flutuante)" : "analógico", x: sc.x, base: sc.y + sr + w * 0.045, size: w * 0.032,
                     color: rgb(255, 255, 255, 150))
            }
            if editMode && selectedId == "stick" { outline(CGRect(x: sc.x - sr, y: sc.y - sr, width: 2 * sr, height: 2 * sr), round: true) }
        }
        // botões
        for b in items {
            if !b.enabled && !editMode { continue }
            let rc = rectOf(b)
            let on = !editMode && bits & b.bit != 0
            let path = b.round ? UIBezierPath(ovalIn: rc) : UIBezierPath(roundedRect: rc, cornerRadius: 10)
            (!b.enabled ? rgb(80, 60, 110, 60) : on ? rgb(196, 148, 255) : rgb(52, 30, 92)).setFill()
            path.fill()
            accent(b.enabled ? 230 : 80).setStroke(); path.lineWidth = 1.2; path.stroke()
            let tc = on ? rgb(20, 8, 40) : b.enabled ? UIColor.white : rgb(255, 255, 255, 110)
            let ts = w * 0.05
            text(b.label, x: rc.midX, base: rc.midY + ts * 0.35, size: ts, color: tc)
            if editMode && selectedId == b.id { outline(rc, round: b.round) }
        }
    }

    /// Bolinhas do 6DoF por câmera (`drawDots`): 14 pontos BRANCOS em posições assimétricas (`DotPattern`). O celular
    /// do headset reconhece o padrão mesmo que algumas não estejam visíveis; fundo escuro e brilho máximo.
    private func drawDots() {
        let w = bounds.width, h = bounds.height, r = w * CGFloat(DotPattern.radius)
        UIColor.white.setFill()
        for k in 0..<DotPattern.n {
            let x = CGFloat(DotPattern.u[k]) * w, y = CGFloat(DotPattern.v[k]) * h
            UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
        }
    }

    private func outline(_ r: CGRect, round: Bool) {
        let q = r.insetBy(dx: -4, dy: -4)
        let p = round ? UIBezierPath(ovalIn: q) : UIBezierPath(roundedRect: q, cornerRadius: 12)
        UIColor.white.setStroke(); p.lineWidth = 2; p.setLineDash([7, 5], count: 2, phase: 0); p.stroke()
    }

    // MARK: toque

    func releaseAll() {
        points = [:]; stickTouch = nil; bits = 0; stickX = 0; stickY = 0; dragTouch = nil
        emit()
    }
    private func emit() { onChange?(bits & enabledMask(), stickX, stickY) }

    private func hitItem(_ p: CGPoint) -> String? {
        for b in items.reversed() where rectOf(b).insetBy(dx: -3, dy: -3).contains(p) { return b.id }
        if hypot(p.x - stickCenter.x, p.y - stickCenter.y) <= stickR * 1.1 { return "stick" }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let first = points.isEmpty && dragTouch == nil                       // ACTION_DOWN: primeiro dedo
        if editMode {
            guard first, let t = touches.first else { return }
            let p = t.location(in: self)
            if menuZone(p) { onMenu?(); return }
            let id = hitItem(p)
            selectedId = id; onSelect?(id)
            if let id = id {
                dragTouch = ObjectIdentifier(t)
                let c = id == "stick" ? stickCenter : item(id).map { CGPoint(x: fx($0.cx) * bounds.width, y: $0.cy * bounds.height) } ?? p
                dragD = CGPoint(x: c.x - p.x, y: c.y - p.y)
            }
            setNeedsDisplay()
            return
        }
        for t in touches {
            let p = t.location(in: self), k = ObjectIdentifier(t)
            if first && points.isEmpty && menuZone(p) { onMenu?(); return }
            // captura do analógico: um dedo que COMEÇA no analógico (fixo) ou em área vazia (flutuante) fica preso a ele
            if stickEnabled && stickTouch == nil {
                let onButton = items.contains { $0.enabled && rectOf($0).contains(p) }
                let inStick = hypot(p.x - stickCenter.x, p.y - stickCenter.y) <= stickR * 1.25
                if !onButton && !menuZone(p) && (stickFloating || inStick) {
                    stickTouch = k
                    stickO = stickFloating ? p : stickCenter
                }
            }
            points[k] = p
        }
        update()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editMode {
            guard let d = dragTouch, let t = touches.first(where: { ObjectIdentifier($0) == d }), let id = selectedId,
                  bounds.width > 0, bounds.height > 0 else { return }
            let p = t.location(in: self)
            let nx = fx(min(max((p.x + dragD.x) / bounds.width, 0.04), 0.96))
            let ny = min(max((p.y + dragD.y) / bounds.height, 0.10), 0.97)
            if id == "stick" { stickCx = nx; stickCy = ny } else if let i = item(id) { i.cx = nx; i.cy = ny }
            setNeedsDisplay()
            return
        }
        for t in touches where points[ObjectIdentifier(t)] != nil { points[ObjectIdentifier(t)] = t.location(in: self) }
        update()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editMode {
            if let d = dragTouch, touches.contains(where: { ObjectIdentifier($0) == d }) { dragTouch = nil; save() }
            return
        }
        for t in touches {
            let k = ObjectIdentifier(t)
            points[k] = nil
            if k == stickTouch { stickTouch = nil }
        }
        if points.isEmpty { stickTouch = nil }
        update()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    /// Botões pela posição ATUAL de cada dedo; o dedo preso ao analógico vale mesmo fora da área.
    private func update() {
        var nb = 0
        var sx: CGFloat = 0, sy: CGFloat = 0
        let sr = stickR
        for (k, p) in points {
            if k == stickTouch {
                let dx = p.x - stickO.x, dy = p.y - stickO.y, len = hypot(dx, dy)
                if len > 0.5 {
                    let f = len > sr ? sr / len : 1
                    sx = min(max(dx * f / sr, -1), 1); sy = min(max(-dy * f / sr, -1), 1)
                }
                continue
            }
            for b in items where b.enabled && rectOf(b).contains(p) { nb |= b.bit }
        }
        bits = nb
        stickX = Float(sx); stickY = Float(sy)
        setNeedsDisplay()
        emit()
    }
}
