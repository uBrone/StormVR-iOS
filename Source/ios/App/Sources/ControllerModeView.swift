import StormCore
import StormInput
import StormStreaming
import SwiftUI
import UIKit

/// Preferências do modo controle ("stormvr_ctl" do Android: left, layout, pc, axs/axi, gpstick).
struct ControllerPrefs {
    let d = UserDefaults(suiteName: "stormvr_ctl") ?? .standard
    var left: Bool { get { d.bool(forKey: "left") } nonmutating set { d.set(newValue, forKey: "left") } }
    var layout: Int { get { d.integer(forKey: "layout") } nonmutating set { d.set(newValue, forKey: "layout") } }
    var destinations: String { get { d.string(forKey: "pc") ?? "" } nonmutating set { d.set(newValue, forKey: "pc") } }
    var stickSource: Int { get { min(max(d.integer(forKey: "gpstick"), 0), 3) } nonmutating set { d.set(newValue, forKey: "gpstick") } }
    var stickFloating: Bool { get { d.bool(forKey: "ios.stickfloat") } nonmutating set { d.set(newValue, forKey: "ios.stickfloat") } }
    var stickEnabled: Bool { get { d.object(forKey: "ios.stick") == nil ? true : d.bool(forKey: "ios.stick") } nonmutating set { d.set(newValue, forKey: "ios.stick") } }
    /// Posição (`posMode`): 0 = desligada (3DoF), 1 = ARCore (não portado no iOS), 2 = bolinhas. Compatível com o "sixdof".
    var posMode: Int {
        get { d.object(forKey: "pos_mode") != nil ? min(max(d.integer(forKey: "pos_mode"), 0), 2) : (d.bool(forKey: "sixdof") ? 1 : 0) }
        nonmutating set { d.set(newValue, forKey: "pos_mode") }
    }
    func axSrc(_ i: Int) -> Int { d.object(forKey: "axs\(i)") == nil ? i : min(max(d.integer(forKey: "axs\(i)"), 0), 2) }
    func axInv(_ i: Int) -> Bool { d.bool(forKey: "axi\(i)") }
    func setAx(_ i: Int, src: Int, inv: Bool) { d.set(src, forKey: "axs\(i)"); d.set(inv, forKey: "axi\(i)") }
    func enabled(_ id: String) -> Bool { d.object(forKey: "ios.en.\(id)") == nil ? true : d.bool(forKey: "ios.en.\(id)") }
    func setEnabled(_ id: String, _ on: Bool) { d.set(on, forKey: "ios.en.\(id)") }
}

/// Item do controle na tela (PadView.items): posição normalizada (x: fração da largura, y: da altura; w/h: da largura).
struct PadItem {
    let id: String, label: String, bit: Int, cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat, round: Bool
    static let all: [PadItem] = [
        PadItem(id: "trigger", label: "Trigger", bit: Int(Kbt.Button.trigger), cx: 0.83, cy: 0.89, w: 0.30, h: 0.20, round: false),
        PadItem(id: "r2", label: "R2", bit: Int(Kbt.Button.r2), cx: 0.50, cy: 0.89, w: 0.28, h: 0.20, round: false),
        PadItem(id: "grip", label: "Grip", bit: Int(Kbt.Button.grip), cx: 0.17, cy: 0.89, w: 0.28, h: 0.20, round: false),
        PadItem(id: "a", label: "A", bit: Int(Kbt.Button.a), cx: 0.62, cy: 0.62, w: 0.19, h: 0.19, round: true),
        PadItem(id: "b", label: "B", bit: Int(Kbt.Button.b), cx: 0.86, cy: 0.62, w: 0.19, h: 0.19, round: true),
        PadItem(id: "x", label: "X", bit: Int(Kbt.Button.x), cx: 0.62, cy: 0.47, w: 0.15, h: 0.15, round: true),
        PadItem(id: "y", label: "Y", bit: Int(Kbt.Button.y), cx: 0.86, cy: 0.47, w: 0.15, h: 0.15, round: true),
        PadItem(id: "start", label: "Start", bit: Int(Kbt.Button.start), cx: 0.74, cy: 0.36, w: 0.30, h: 0.07, round: false),
        PadItem(id: "l3", label: "L3", bit: Int(Kbt.Button.l3), cx: 0.27, cy: 0.42, w: 0.14, h: 0.14, round: true),
    ]
}

/// Controle na tela com multitoque (porte funcional de PadView.kt: botões, analógico fixo ou flutuante e captura do
/// analógico enquanto o dedo arrasta; o modo de edição por arrasto não foi portado — ativar/desativar fica na configuração).
final class PadTouchView: UIView {
    var layoutMirror = false
    var enabled: Set<String> = Set(PadItem.all.map(\.id))
    var stickEnabled = true, stickFloating = false
    /// Bolinhas do 6DoF por câmera (`PadView.dots`).
    var dots = false { didSet { setNeedsDisplay() } }
    var onChange: ((Int, Float, Float) -> Void)?
    var onMenu: (() -> Void)?
    var info = "" { didSet { setNeedsDisplay() } }
    private var held: [ObjectIdentifier: String] = [:]
    private var stickTouch: ObjectIdentifier?
    private var stickO = CGPoint.zero
    private(set) var bits = 0
    private(set) var sx: Float = 0, sy: Float = 0
    private let stickCx: CGFloat = 0.27, stickCy: CGFloat = 0.64, stickR: CGFloat = 0.21

    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = UIColor(red: 10 / 255, green: 6 / 255, blue: 20 / 255, alpha: 1) }
    required init?(coder: NSCoder) { fatalError() }

    private func fx(_ x: CGFloat) -> CGFloat { layoutMirror ? 1 - x : x }
    private func rect(_ b: PadItem) -> CGRect {
        let cx = fx(b.cx) * bounds.width, cy = b.cy * bounds.height
        let hw = b.w * bounds.width / 2, hh = b.round ? hw : b.h * bounds.height / 2
        return CGRect(x: cx - hw, y: cy - hh, width: 2 * hw, height: 2 * hh)
    }
    private var stickCenter: CGPoint { CGPoint(x: fx(stickCx) * bounds.width, y: stickCy * bounds.height) }
    private var stickRadius: CGFloat { stickR * bounds.width / 2 }
    private var menuRect: CGRect { CGRect(x: bounds.width - 70, y: 6, width: 64, height: 50) }

    private func item(at p: CGPoint) -> PadItem? { PadItem.all.first { enabled.contains($0.id) && rect($0).insetBy(dx: -6, dy: -6).contains(p) } }

    private func recompute() {
        var b = 0
        for id in held.values { if let it = PadItem.all.first(where: { $0.id == id }) { b |= it.bit } }
        bits = b
        onChange?(bits, sx, sy)
        setNeedsDisplay()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if menuRect.contains(p) { onMenu?(); continue }
            if let it = item(at: p) { held[ObjectIdentifier(t)] = it.id; continue }
            guard stickEnabled, stickTouch == nil else { continue }
            let c = stickCenter
            if stickFloating || hypot(p.x - c.x, p.y - c.y) <= stickRadius * 1.3 {
                stickTouch = ObjectIdentifier(t); stickO = stickFloating ? p : c
                moveStick(p)
            }
        }
        recompute()
    }

    private func moveStick(_ p: CGPoint) {
        let r = stickRadius
        var dx = (p.x - stickO.x) / r, dy = (stickO.y - p.y) / r
        let m = hypot(dx, dy)
        if m > 1 { dx /= m; dy /= m }
        sx = Float(dx); sy = Float(dy)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches where ObjectIdentifier(t) == stickTouch { moveStick(t.location(in: self)) }
        recompute()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            held[ObjectIdentifier(t)] = nil
            if ObjectIdentifier(t) == stickTouch { stickTouch = nil; sx = 0; sy = 0 }
        }
        recompute()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    func releaseAll() { held = [:]; stickTouch = nil; sx = 0; sy = 0; recompute() }

    override func draw(_ r: CGRect) {
        let purple = UIColor(red: 168 / 255, green: 85 / 255, blue: 247 / 255, alpha: 1)
        if dots { drawDots() }
        for it in PadItem.all where enabled.contains(it.id) {
            let rc = rect(it), on = bits & it.bit != 0
            let path = it.round ? UIBezierPath(ovalIn: rc) : UIBezierPath(roundedRect: rc, cornerRadius: 18)
            (on ? purple : UIColor(red: 34 / 255, green: 18 / 255, blue: 62 / 255, alpha: 0.9)).setFill(); path.fill()
            purple.withAlphaComponent(0.8).setStroke(); path.lineWidth = 2; path.stroke()
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: min(rc.height * 0.35, 30), weight: .bold), .foregroundColor: UIColor.white]
            let s = (it.label as NSString).size(withAttributes: a)
            (it.label as NSString).draw(at: CGPoint(x: rc.midX - s.width / 2, y: rc.midY - s.height / 2), withAttributes: a)
        }
        if stickEnabled {
            let c = stickTouch != nil ? stickO : stickCenter, rr = stickRadius
            UIColor(white: 1, alpha: 0.08).setFill(); UIBezierPath(ovalIn: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr)).fill()
            let k = CGPoint(x: c.x + CGFloat(sx) * rr, y: c.y - CGFloat(sy) * rr)
            purple.setFill(); UIBezierPath(ovalIn: CGRect(x: k.x - rr * 0.35, y: k.y - rr * 0.35, width: rr * 0.7, height: rr * 0.7)).fill()
        }
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: UIColor.white]
        ("≡" as NSString).draw(at: CGPoint(x: menuRect.midX - 8, y: menuRect.minY + 6), withAttributes: a)
        (info as NSString).draw(at: CGPoint(x: 12, y: 10), withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor(white: 1, alpha: 0.7)])
    }
}

extension PadTouchView {
    /// Bolinhas do 6DoF por câmera (`PadView.drawDots`): 14 pontos BRANCOS em posições assimétricas (`DotPattern`). O
    /// celular do headset reconhece o padrão mesmo que algumas não estejam visíveis; fundo escuro e brilho máximo.
    func drawDots() {
        let w = bounds.width, h = bounds.height, r = w * CGFloat(DotPattern.radius)
        UIColor.white.setFill()
        for k in 0..<DotPattern.n {
            let x = CGFloat(DotPattern.u[k]) * w, y = CGFloat(DotPattern.v[k]) * h
            UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
        }
    }
}

struct PadTouchRepresentable: UIViewRepresentable {
    let view: PadTouchView
    func makeUIView(context: Context) -> PadTouchView { view }
    func updateUIView(_ v: PadTouchView, context: Context) {}
}

final class ControllerModeModel: ObservableObject {
    @Published var padShown = false
    @Published var status = ""
    @Published var destinations: String
    @Published var left: Bool { didSet { prefs.left = left } }
    @Published var mirror: Bool { didSet { prefs.layout = mirror ? 1 : 0 } }
    @Published var stickSource: Int { didSet { prefs.stickSource = stickSource } }
    @Published var stickFloating: Bool { didSet { prefs.stickFloating = stickFloating } }
    @Published var stickEnabled: Bool { didSet { prefs.stickEnabled = stickEnabled } }
    @Published var enabled: Set<String>
    @Published var axSrc: [Int]
    @Published var axInv: [Bool]
    @Published var posMode: Int { didSet { prefs.posMode = posMode } }
    private var savedBrightness: CGFloat?

    let prefs = ControllerPrefs()
    let pad = PadTouchView(frame: .zero)
    let state = PhoneControllerState()
    private var sender: PhoneControllerSender?
    private let gamepad = GamepadReader()
    private var timer: Timer?

    static let stickNames = ["Analógico esquerdo", "Analógico direito", "D-pad (setas)", "Nenhum"]
    static let axNames = ["Roll", "Pitch", "Yaw"]

    init() {
        let p = ControllerPrefs()
        let home = StormSettings().host.trimmingCharacters(in: .whitespaces)
        let saved = p.destinations.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { !$0.isEmpty }
        var list: [String] = []
        for ip in (home.isEmpty ? [] : [home]) + saved where !list.contains(ip) { list.append(ip) }
        destinations = list.joined(separator: ", ")
        left = p.left; mirror = p.layout == 1; stickSource = p.stickSource; stickFloating = p.stickFloating; stickEnabled = p.stickEnabled
        enabled = Set(PadItem.all.map(\.id).filter { p.enabled($0) })
        axSrc = (0..<3).map(p.axSrc); axInv = (0..<3).map(p.axInv)
        posMode = p.posMode == 2 ? 2 : 0                                 // ARCore (1) ainda não portado: fica desligada
        let st = state
        pad.onChange = { b, x, y in st.setPad(bits: b, x: x, y: y) }
    }

    var destinationList: [String] { destinations.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { !$0.isEmpty } }

    func setEnabled(_ id: String, _ on: Bool) { if on { enabled.insert(id) } else { enabled.remove(id) }; prefs.setEnabled(id, on) }
    func saveAxes() { for i in 0..<3 { prefs.setAx(i, src: axSrc[i], inv: axInv[i]) } }

    func start() {
        prefs.destinations = destinationList.joined(separator: ", ")
        var c = PhoneControllerSender.Config(destinations: destinationList, leftHand: left)
        c.axSrc = axSrc; c.axInv = axInv
        let s = PhoneControllerSender(config: c, state: state)
        if let e = s.start() { status = e; return }
        sender = s
        pad.layoutMirror = mirror; pad.enabled = enabled; pad.stickEnabled = stickEnabled; pad.stickFloating = stickFloating
        pad.onMenu = { [weak self] in self?.stop() }
        pad.dots = posMode == 2
        if posMode == 2 { savedBrightness = UIScreen.main.brightness; UIScreen.main.brightness = 1 }   // bolinhas: brilho no máximo
        gamepad.start { [weak self] g in self?.gamepadChanged(g) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.refresh() }
        status = ""
        padShown = true
    }

    /// Gamepad → bits do controle (`GamepadMap.vrBits`), só para os botões ativos; analógico pela fonte escolhida.
    private func gamepadChanged(_ g: PadState) {
        var b = 0
        if g.r2 > 0.5 { b |= Int(Kbt.Button.trigger) }
        if g.r1 || g.l2 > 0.5 { b |= Int(Kbt.Button.grip) }
        if g.l1 { b |= Int(Kbt.Button.r2) }
        if g.a { b |= Int(Kbt.Button.a) }; if g.b { b |= Int(Kbt.Button.b) }
        if g.x { b |= Int(Kbt.Button.x) }; if g.y { b |= Int(Kbt.Button.y) }
        if g.start { b |= Int(Kbt.Button.start) }; if g.ls { b |= Int(Kbt.Button.l3) }
        var mask = 0
        for it in PadItem.all where enabled.contains(it.id) { mask |= it.bit }
        var x: Float = 0, y: Float = 0
        if stickEnabled {
            switch stickSource {
            case 0: x = g.lx; y = -g.ly
            case 1: x = g.rx; y = -g.ry
            case 2: x = g.left ? -1 : g.right ? 1 : 0; y = g.up ? 1 : g.down ? -1 : 0
            default: break
            }
        }
        if abs(x) < 0.12 { x = 0 }; if abs(y) < 0.12 { y = 0 }
        state.setGamepad(bits: b & mask, x: min(max(x, -1), 1), y: min(max(y, -1), 1))
    }

    private func refresh() {
        guard let s = sender else { return }
        let a = s.currentAngles
        pad.info = String(format: "Controle ativo (%@) · %.0f Hz · roll %.0f° pitch %.0f° yaw %.0f°", left ? "esquerda" : "direita", s.rateHz,
                          a?.roll ?? 0, a?.pitch ?? 0, a?.yaw ?? 0) + (s.lastError.isEmpty ? "" : " · erro: \(s.lastError)") +
            (posMode == 2 ? " · 6DoF por bolinhas: bolinhas visíveis na tela do controle" : "")
    }

    func recenter() { sender?.recenter() }

    func stop() {
        timer?.invalidate(); timer = nil
        gamepad.stop()
        pad.releaseAll()
        if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
        state.setGamepad(bits: 0, x: 0, y: 0)
        sender?.stop(); sender = nil
        padShown = false
    }
}

/// Modo controle: este celular vira um controle 3DoF (ControllerActivity.kt).
struct ControllerModeView: View {
    @StateObject private var m = ControllerModeModel()

    var body: some View {
        Group {
            if m.padShown {
                ZStack(alignment: .bottomTrailing) {
                    PadTouchRepresentable(view: m.pad).ignoresSafeArea()
                    Button("Recentralizar") { m.recenter() }.padding(8).background(Color.black.opacity(0.5)).cornerRadius(8).padding(10)
                }
                .statusBar(hidden: true)
                .navigationBarHidden(true)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true; OrientationLock.set(.landscape) }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; OrientationLock.set(.portrait) }
            } else { config }
        }
        .onDisappear { m.stop() }
    }

    private var config: some View {
        Form {
            Section(header: Text("Destinos"), footer: Text("IP do PC (driver SteamVR) e/ou do celular que está no headset (Sala VR), separados por vírgula. Porta 5555 (direita) ou 5558 (esquerda).")) {
                TextField("<IP-do-PC-no-Wi-Fi>", text: $m.destinations).keyboardType(.numbersAndPunctuation).autocapitalization(.none).disableAutocorrection(true)
            }
            Section(header: Text("Controle")) {
                Toggle("Mão esquerda", isOn: $m.left)
                Toggle("Espelhar (canhoto)", isOn: $m.mirror)
                Toggle("Analógico na tela", isOn: $m.stickEnabled)
                Toggle("Analógico flutuante", isOn: $m.stickFloating)
                Picker("Analógico do gamepad", selection: $m.stickSource) {
                    ForEach(0..<4) { Text(ControllerModeModel.stickNames[$0]).tag($0) }
                }
            }
            Section(header: Text("6DoF")) {
                Button("Posição: " + (m.posMode == 2 ? "Bolinhas (lidas pelo celular do headset) — prévia" : "desligada (3DoF)") + "  (toque para trocar)") {
                    m.posMode = m.posMode == 2 ? 0 : 2
                }
            }
            Section(header: Text("Botões na tela")) {
                ForEach(PadItem.all, id: \.id) { it in
                    Toggle(it.label, isOn: Binding(get: { m.enabled.contains(it.id) }, set: { m.setEnabled(it.id, $0) }))
                }
            }
            Section(header: Text("Eixos enviados"), footer: Text("Para quando o controle gira para o lado errado no SteamVR: escolha de onde vem cada eixo e inverta.")) {
                ForEach(0..<3) { i in
                    HStack {
                        Picker(ControllerModeModel.axNames[i], selection: Binding(get: { m.axSrc[i] }, set: { m.axSrc[i] = $0; m.saveAxes() })) {
                            ForEach(0..<3) { Text(ControllerModeModel.axNames[$0]).tag($0) }
                        }
                        Toggle("Inverter", isOn: Binding(get: { m.axInv[i] }, set: { m.axInv[i] = $0; m.saveAxes() })).fixedSize()
                    }
                }
            }
            Section {
                Button("Começar") { m.start() }
                if !m.status.isEmpty { Text(m.status).foregroundColor(.orange) }
                Text("Botões de volume não podem ser usados como botões no iOS (LIMITATIONS L-07). A posição 6DoF pela câmera deste celular (ARCore no Android) ainda não foi portada.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .navigationTitle("Modo controle")
    }
}
