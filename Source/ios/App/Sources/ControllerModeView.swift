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
    /// Posição (`posMode`): 0 = desligada (3DoF), 1 = ARCore (não portado no iOS), 2 = bolinhas. Compatível com o "sixdof".
    var posMode: Int {
        get { d.object(forKey: "pos_mode") != nil ? min(max(d.integer(forKey: "pos_mode"), 0), 2) : (d.bool(forKey: "sixdof") ? 1 : 0) }
        nonmutating set { d.set(newValue, forKey: "pos_mode") }
    }
    func axSrc(_ i: Int) -> Int { d.object(forKey: "axs\(i)") == nil ? i : min(max(d.integer(forKey: "axs\(i)"), 0), 2) }
    func axInv(_ i: Int) -> Bool { d.bool(forKey: "axi\(i)") }
    func setAx(_ i: Int, src: Int, inv: Bool) { d.set(src, forKey: "axs\(i)"); d.set(inv, forKey: "axi\(i)") }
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
    /// Modo edição dos botões (`showPad(edit = true)`) e a barra de baixo (`updateEditBar`).
    @Published var editing = false
    @Published var editSel: String?
    @Published var editSelEnabled = false
    @Published var editFloating = false
    @Published var axSrc: [Int]
    @Published var axInv: [Bool]
    @Published var posMode: Int { didSet { prefs.posMode = posMode } }
    private var savedBrightness: CGFloat?

    let prefs = ControllerPrefs()
    let pad: PadTouchView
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
        left = p.left; mirror = p.layout == 1; stickSource = p.stickSource
        pad = PadTouchView(prefs: p.d)
        axSrc = (0..<3).map(p.axSrc); axInv = (0..<3).map(p.axInv)
        posMode = p.posMode == 2 ? 2 : 0                                 // ARCore (1) ainda não portado: fica desligada
        let st = state
        pad.onChange = { b, x, y in st.setPad(bits: b, x: x, y: y) }
        pad.onSelect = { [weak self] _ in self?.updateEditBar() }
    }

    // MARK: modo edição

    func openEditor() {
        pad.layout = mirror ? 1 : 0
        pad.onMenu = { [weak self] in self?.closeEditor() }
        pad.dots = posMode == 2
        pad.editMode = true
        updateEditBar()
        editing = true
    }
    func closeEditor() { pad.editMode = false; editing = false }

    func updateEditBar() {
        let id = pad.selectedId
        editSel = id == "stick" ? "Analógico" : pad.item(id ?? "")?.label
        editSelEnabled = pad.selectedEnabled()
        editFloating = pad.stickFloating
    }

    var destinationList: [String] { destinations.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { !$0.isEmpty } }

    func saveAxes() { for i in 0..<3 { prefs.setAx(i, src: axSrc[i], inv: axInv[i]) } }

    func start() {
        prefs.destinations = destinationList.joined(separator: ", ")
        var c = PhoneControllerSender.Config(destinations: destinationList, leftHand: left)
        c.axSrc = axSrc; c.axInv = axInv
        let s = PhoneControllerSender(config: c, state: state)
        if let e = s.start() { status = e; return }
        sender = s
        pad.editMode = false
        pad.layout = mirror ? 1 : 0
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
        let mask = pad.enabledMask()
        var x: Float = 0, y: Float = 0
        if pad.stickEnabled {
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
            if m.editing {
                ZStack(alignment: .bottom) {
                    PadTouchRepresentable(view: m.pad).ignoresSafeArea()
                    editBar
                }
                .statusBar(hidden: true)
                .navigationBarHidden(true)
                .onAppear { OrientationLock.set(.landscape) }
                .onDisappear { OrientationLock.set(.portrait) }
            } else if m.padShown {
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

    /// Barra do modo edição (`buildEditBar`).
    private var editBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(m.editSel.map { "Selecionado: \($0)" } ?? "Toque num item para editar (arraste para mover)")
                .font(.system(size: 14)).foregroundColor(.white)
            HStack {
                small(m.editSelEnabled ? "Ativo ✓ (tocar desativa)" : "Desativado (tocar ativa)") { m.pad.toggleSelected(); m.updateEditBar() }
                    .opacity(m.editSel == nil ? 0 : 1).disabled(m.editSel == nil)
                small("Menor −") { m.pad.scaleSelected(0.9) }
                small("Maior +") { m.pad.scaleSelected(1.1) }
            }
            HStack {
                small(m.editFloating ? "Analógico: flutuante" : "Analógico: fixo") { m.pad.toggleFloating(); m.updateEditBar() }
                small("Restaurar") { m.pad.resetLayout(); m.updateEditBar() }
                small("Concluir") { m.closeEditor() }
            }
        }
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(red: 14 / 255, green: 8 / 255, blue: 26 / 255).opacity(235 / 255)))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color(red: 157 / 255, green: 78 / 255, blue: 1), lineWidth: 1))
    }

    private func small(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 6) }
            .foregroundColor(.white)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 52 / 255, green: 30 / 255, blue: 92 / 255)))
    }

    private var config: some View {
        Form {
            Section(header: Text("Destinos"), footer: Text("IP do PC (driver SteamVR) e/ou do celular que está no headset (Sala VR), separados por vírgula. Porta 5555 (direita) ou 5558 (esquerda).")) {
                TextField("<IP-do-PC-no-Wi-Fi>", text: $m.destinations).keyboardType(.numbersAndPunctuation).autocapitalization(.none).disableAutocorrection(true)
            }
            Section(header: Text("Controle")) {
                Toggle("Mão esquerda", isOn: $m.left)
                Toggle("Espelhar (canhoto)", isOn: $m.mirror)
                Picker("Analógico do gamepad", selection: $m.stickSource) {
                    ForEach(0..<4) { Text(ControllerModeModel.stickNames[$0]).tag($0) }
                }
            }
            Section(header: Text("6DoF")) {
                Button("Posição: " + (m.posMode == 2 ? "Bolinhas (lidas pelo celular do headset) — prévia" : "desligada (3DoF)") + "  (toque para trocar)") {
                    m.posMode = m.posMode == 2 ? 0 : 2
                }
            }
            Section(header: Text("✏️ Botões na tela"),
                    footer: Text("Ative/desative cada botão e o analógico, mude posição e tamanho, e escolha analógico fixo ou flutuante (arrasta em qualquer lugar vazio da tela; o dedo fica preso ao analógico até soltar).")) {
                Button("Editar botões e analógico") { m.openEditor() }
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
