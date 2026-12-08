import AVFoundation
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
    /// Posição (`posMode`): 0 = desligada (3DoF), 1 = câmera deste celular (ARKit no lugar do ARCore), 2 = bolinhas. Compatível com o "sixdof".
    var posMode: Int {
        get { d.object(forKey: "pos_mode") != nil ? min(max(d.integer(forKey: "pos_mode"), 0), 2) : (d.bool(forKey: "sixdof") ? 1 : 0) }
        nonmutating set { d.set(newValue, forKey: "pos_mode") }
    }
    func axSrc(_ i: Int) -> Int { d.object(forKey: "axs\(i)") == nil ? i : min(max(d.integer(forKey: "axs\(i)"), 0), 2) }
    func axInv(_ i: Int) -> Bool { d.bool(forKey: "axi\(i)") }
    func setAx(_ i: Int, src: Int, inv: Bool) { d.set(src, forKey: "axs\(i)"); d.set(inv, forKey: "axi\(i)") }
    /// Posição 6DoF (`p6s`, `p6i`, `p6scale` do `savePos6`): de onde vem cada eixo, inversão e escala.
    func p6Src(_ i: Int) -> Int { d.object(forKey: "p6s\(i)") == nil ? i : min(max(d.integer(forKey: "p6s\(i)"), 0), 2) }
    func p6Inv(_ i: Int) -> Bool { d.bool(forKey: "p6i\(i)") }
    var p6Scale: Float { d.object(forKey: "p6scale") == nil ? 1 : min(max(d.float(forKey: "p6scale"), 0.25), 3) }
    func savePos6(src: [Int], inv: [Bool], scale: Float) {
        for i in 0..<3 { d.set(src[i], forKey: "p6s\(i)"); d.set(inv[i], forKey: "p6i\(i)") }
        d.set(scale, forKey: "p6scale")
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
    /// Modo edição dos botões (`showPad(edit = true)`) e a barra de baixo (`updateEditBar`).
    @Published var editing = false
    @Published var editSel: String?
    @Published var editSelEnabled = false
    @Published var editFloating = false
    @Published var axSrc: [Int]
    @Published var axInv: [Bool]
    @Published var posMode: Int { didSet { prefs.posMode = posMode; applyPosMode() } }
    @Published var p6Src: [Int]
    @Published var p6Inv: [Bool]
    @Published var p6Scale: Float
    /// Transmitindo (`sender != null`) e se o controle já foi aberto (`padOpened`: "Voltar ao controle").
    @Published var sending = false
    @Published var padOpened = false
    /// Linha de status do topo (`tvStatus`) e a lista de gamepads (`tvPads`).
    @Published var statusLine = "○ Parado"
    @Published var pads = "Nenhum gamepad conectado"
    private var savedBrightness: CGFloat?

    let prefs = ControllerPrefs()
    let pad: PadTouchView
    let state = PhoneControllerState()
    private var sender: PhoneControllerSender?
    private var ar: PhoneArPose6?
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
        p6Src = (0..<3).map(p.p6Src); p6Inv = (0..<3).map(p.p6Inv); p6Scale = p.p6Scale
        posMode = p.posMode
        let st = state
        pad.onChange = { b, x, y in st.setPad(bits: b, x: x, y: y) }
        pad.onSelect = { [weak self] _ in self?.updateEditBar() }
        pad.onMenu = { [weak self] in self?.showConfig() }             // ≡ = configuração; a transmissão continua
    }

    // MARK: modo edição

    /// "Editar botões e analógico" (`padOpened = true; showPad(true)`).
    func openEditor() {
        padOpened = true
        pad.layout = mirror ? 1 : 0
        pad.dots = posMode == 2
        pad.editMode = true
        updateEditBar()
        editing = true
    }
    /// "Abrir controle" / "Voltar ao controle" (`showPad(false)`).
    func openPad() {
        padOpened = true
        pad.layout = mirror ? 1 : 0
        pad.dots = posMode == 2
        pad.editMode = false
        editing = false
        padShown = true
    }
    /// `showConfig`: volta à configuração sem parar a transmissão (≡, "Concluir").
    func showConfig() { pad.editMode = false; editing = false; padShown = false; refresh() }

    func updateEditBar() {
        let id = pad.selectedId
        editSel = id == "stick" ? "Analógico" : pad.item(id ?? "")?.label
        editSelEnabled = pad.selectedEnabled()
        editFloating = pad.stickFloating
    }

    var destinationList: [String] { destinations.split(whereSeparator: { ",; ".contains($0) }).map(String.init).filter { !$0.isEmpty } }

    func saveAxes() { for i in 0..<3 { prefs.setAx(i, src: axSrc[i], inv: axInv[i]) } }

    /// `onResume`: atualiza o status a cada 300 ms (`poll`) e aplica o brilho das bolinhas.
    func appear() {
        applyBrightness()
        ar?.resume()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    /// `onPause`: só para de atualizar o status (abrir a tela do Gamepad não para a transmissão).
    func disappear() { timer?.invalidate(); timer = nil; ar?.pause() }

    /// `onDestroy`: ao fechar o modo controle, para a transmissão e devolve o brilho.
    deinit {
        timer?.invalidate()
        gamepad.stop()
        sender?.stop()
        ar?.stop()
        if let b = savedBrightness { UIScreen.main.brightness = b }
    }

    /// "▶ Iniciar transmissão" / "■ Parar transmissão".
    func toggleSending() { if sender == nil { startSending() } else { stopSending() }; refresh() }

    /// `startSending`.
    private func startSending() {
        let dest = destinationList
        if dest.isEmpty { status = "Informe o IP de destino (PC ou celular do headset)."; return }
        prefs.destinations = dest.joined(separator: ", ")
        StormSettings().host = dest[0]                                  // a tela inicial usa o mesmo IP
        var c = PhoneControllerSender.Config(destinations: Array(dest.prefix(2)), leftHand: left)   // PC e celular do headset
        c.axSrc = axSrc; c.axInv = axInv
        let s = PhoneControllerSender(config: c, state: state)
        if let e = s.start() { status = e; return }
        sender = s
        sending = true
        gamepad.start { [weak self] g in self?.gamepadChanged(g) }
        status = "Transmissão iniciada. Toque em \"Abrir controle\"."
        start6dof()
    }

    /// `stopSending`.
    func stopSending() {
        gamepad.stop()
        pad.releaseAll()
        state.setGamepad(bits: 0, x: 0, y: 0)
        sender?.stop(); sender = nil
        sending = false
        ar?.stop(); ar = nil
    }

    /// `applyPosMode`: bolinhas = brilho no máximo; fora do modo câmera o 6DoF para, nele começa se já estiver transmitindo.
    private func applyPosMode() {
        applyBrightness()
        if posMode != 1 { ar?.stop(); ar = nil } else if sender != nil { start6dof() }
        state.position = nil
    }

    /// `start6dof`: só no modo câmera, com a permissão de câmera.
    private func start6dof() {
        guard posMode == 1, ar == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { [weak self] in
                    if ok { self?.start6dof() } else { self?.status = "Sem permissão de câmera o 6DoF não funciona." }
                }
            }
            return
        default: status = "Sem permissão de câmera o 6DoF não funciona."; return
        }
        let a = PhoneArPose6(state: state)
        a.setMapping(src: p6Src, inv: p6Inv, scale: p6Scale)
        if a.start() { ar = a } else { status = a.status }
    }

    /// `applyPosMode`: bolinhas = brilho no máximo enquanto esta tela está aberta.
    private func applyBrightness() {
        pad.dots = posMode == 2
        if posMode == 2 {
            if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
            UIScreen.main.brightness = 1
        } else if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
    }

    func cycleStickSource() { stickSource = (stickSource + 1) % Self.stickNames.count }
    func restoreAxes() { axSrc = [0, 1, 2]; axInv = [false, false, false]; saveAxes() }
    func savePos6() { prefs.savePos6(src: p6Src, inv: p6Inv, scale: p6Scale); ar?.setMapping(src: p6Src, inv: p6Inv, scale: p6Scale) }
    func cycleP6Scale() { let k = p6Scale; p6Scale = k >= 2.9 ? 0.5 : k + 0.25; savePos6() }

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

    /// `refresh`: status do topo, lista de gamepads e o texto do controle.
    private func refresh() {
        let s = sender
        statusLine = (s == nil ? "○ Parado" : String(format: "● Enviando %.0f pacotes/s (total %llu)", s!.rateHz, s!.sent)) +
            (s != nil && !s!.lastError.isEmpty ? "\n⚠ " + s!.lastError : "") +
            (posMode == 1 ? "\n" + (ar?.status ?? "6DoF: ligado (inicia com a transmissão)")
                : posMode == 2 ? "\n6DoF por bolinhas: bolinhas visíveis na tela do controle" : "")
        pads = GamepadReader.name.map { "🎮 " + $0 } ?? "Nenhum gamepad conectado"
        pad.info = s != nil ? String(format: "Controle ativo · %.0f pct/s", s!.rateHz) + (state.hasPos ? " · 6DoF" : "") + " · Voltar = configuração"
                            : "Transmissão PARADA · Voltar = configuração"
    }

    func recenter() { sender?.recenter(); ar?.recenter() }

}

/// Modo controle: este celular vira um controle 3DoF, ou 6DoF pela câmera ou pelas bolinhas (ControllerActivity.kt).
struct ControllerModeView: View {
    @StateObject private var m = ControllerModeModel()
    @State private var tab = 0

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
                PadTouchRepresentable(view: m.pad).ignoresSafeArea()
                .statusBar(hidden: true)
                .navigationBarHidden(true)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true; OrientationLock.set(.landscape) }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; OrientationLock.set(.portrait) }
            } else { config }
        }
        .onAppear { m.appear() }
        .onDisappear { m.disappear() }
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
                small("Concluir") { m.showConfig() }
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

    static let tabs = ["📡 Conexão", "🔘 Botões", "🎮 Gamepad", "🧭 Eixos", "📍 6DoF", "✒️ S Pen"]

    /// Configuração (`buildConfig`): topo fixo com transmitir / abrir o controle / recentrar / status, e as abas.
    private var config: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("🕹  Modo controle").font(.system(size: 24, weight: .bold))
                    Text("Este celular vira um controle e envia por Wi-Fi. Direita → porta 5555, esquerda → porta 5558.")
                        .font(.system(size: 13)).foregroundColor(Theme.muted)
                }
                HStack(spacing: 12) {
                    Button(m.sending ? "■ Parar transmissão" : "▶ Iniciar transmissão") { m.toggleSending() }
                        .buttonStyle(StormButtonStyle(primary: true))
                    Button(m.padOpened ? "Voltar ao controle" : "Abrir controle") { m.openPad() }
                        .buttonStyle(StormButtonStyle())
                }
                Button("🎯 Recentrar (apontar para a frente)") { m.recenter() }.buttonStyle(StormButtonStyle())
                Text(m.statusLine).font(.system(size: 13))
                if !m.status.isEmpty { Text(m.status).font(.system(size: 13)).foregroundColor(Theme.ok) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.tabs.indices, id: \.self) { i in
                            Button { tab = i } label: {
                                Text(Self.tabs[i]).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(tab == i ? Theme.accent : Color.white.opacity(0.08)).cornerRadius(18)
                            }
                        }
                    }
                }
                Group {
                    switch tab {
                    case 0: pageConn
                    case 1: pageBtn
                    case 2: pageGp
                    case 3: pageAx
                    case 4: page6
                    default: pageSpen
                    }
                }
            }
            .padding(16)
        }
        .foregroundColor(.white)
        .background(Theme.screenBackground)
        .navigationTitle("Modo controle")
    }

    private func muted(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundColor(Theme.muted) }

    private var pageConn: some View {
        SectionCard(emoji: "📡", title: "Conexão", subtitle: "Um único IP: o do PC (driver StormVR) ou o do celular do headset (Sala VR).") {
            muted("IP de destino — vazio = não enviar. Para enviar a dois destinos, separe por vírgula (o 1º é o PC).")
            TextField("<IP-do-PC-no-Wi-Fi>", text: $m.destinations).keyboardType(.numbersAndPunctuation)
                .autocapitalization(.none).disableAutocorrection(true)
                .padding(10).background(Color.white.opacity(0.08)).cornerRadius(8)
        }
    }

    private var pageBtn: some View {
        VStack(spacing: 12) {
            SectionCard(emoji: "🎚", title: "Mão, layout e volume", subtitle: "Qual mão este controle representa e o que os botões de volume fazem.") {
                muted("Mão que este controle representa")
                Button(m.left ? "Mão ESQUERDA" : "Mão DIREITA") { m.left.toggle() }.buttonStyle(StormButtonStyle())
                muted("Layout dos botões na tela")
                Button(m.mirror ? "Espelhado (canhoto)" : "Padrão (analógico à esquerda)") { m.mirror.toggle() }.buttonStyle(StormButtonStyle())
                muted("Botões de volume (mapeáveis)")
                muted("No iOS os botões de volume não podem ser lidos como botões (LIMITATIONS L-07).")
            }
            SectionCard(emoji: "✏️", title: "Botões na tela", subtitle: "Ative/desative, mova e redimensione cada botão; analógico fixo ou flutuante.") {
                muted("Ative/desative cada botão e o analógico, mude posição e tamanho, e escolha analógico fixo ou flutuante (arrasta em qualquer lugar vazio da tela; o dedo fica preso ao analógico até soltar).")
                Button("Editar botões e analógico") { m.openEditor() }.buttonStyle(StormButtonStyle())
            }
        }
    }

    private var pageGp: some View {
        SectionCard(emoji: "🎮", title: "Gamepad", subtitle: "Um mapeamento só: o que você mapear em “Mapear gamepad” vale no Moonlight, na Sala VR e aqui.") {
            muted("Gamepad ligado ao celular (USB, Bluetooth ou outro; Joy-Con e Pro Controller também)")
            Text(m.pads).font(.system(size: 13))
            muted("Os botões do gamepad viram os botões do controle pelo mapeamento global (RT = Trigger, RB = Grip, LB = R2, A/B/X/Y, Start, L3). Só valem os botões que estiverem ativos na tela de edição.")
            Button("Analógico da tela ← " + ControllerModeModel.stickNames[m.stickSource] + " (toque para trocar)") { m.cycleStickSource() }
                .buttonStyle(StormButtonStyle())
            NavigationLink(destination: GamepadView()) { Text("Mapear gamepad e inverter analógicos (vale para tudo)") }
                .buttonStyle(StormButtonStyle(primary: true))
        }
    }

    private var pageAx: some View {
        SectionCard(emoji: "🧭", title: "Eixos do celular", subtitle: "Escolha qual eixo faz o quê e inverta cada um.") {
            muted("Eixos do celular-controle (escolha qual eixo faz o quê e inverta cada um)")
            ForEach(0..<3) { o in
                HStack {
                    small(ControllerModeModel.axNames[o] + " ← " + ControllerModeModel.axNames[m.axSrc[o]]) { m.axSrc[o] = (m.axSrc[o] + 1) % 3; m.saveAxes() }
                    small(m.axInv[o] ? "Inverter: SIM" : "Inverter: não") { m.axInv[o].toggle(); m.saveAxes() }
                }
            }
            Button("Restaurar eixos") { m.restoreAxes() }.buttonStyle(StormButtonStyle())
        }
    }

    private static let p6Names = ["frente", "esquerda", "cima"]
    private static let posNames = ["desligada (3DoF)", "ARKit (câmera deste celular)", "Bolinhas (lidas pelo celular do headset) — prévia"]

    private var page6: some View {
        SectionCard(emoji: "📍", title: "Posição (6DoF)", subtitle: "ARKit (câmera deste celular) ou bolinhas lidas pelo celular do headset.") {
            muted("Posição (6DoF) do celular-controle")
            Button("Posição: " + Self.posNames[min(max(m.posMode, 0), 2)] + "  (toque para trocar)") {
                m.posMode = (m.posMode + 1) % 3
            }.buttonStyle(StormButtonStyle())
            muted("ARKit: a câmera deste celular mede a posição (app na tela, câmera e luz). Bolinhas (prévia): este celular mostra bolinhas e o celular do HEADSET as lê. Em qualquer modo 6DoF o Arm Model é desligado só para este controle. Segure o celular na vertical, com o TOPO para a frente, e toque em Recentrar.")
            ForEach(0..<3) { o in
                HStack {
                    small("Posição " + Self.p6Names[o] + " ← " + Self.p6Names[m.p6Src[o]]) { m.p6Src[o] = (m.p6Src[o] + 1) % 3; m.savePos6() }
                    small(m.p6Inv[o] ? "Inverter: SIM" : "Inverter: não") { m.p6Inv[o].toggle(); m.savePos6() }
                }
            }
            Button(String(format: "Escala da posição: %.2fx (toque para mudar)", m.p6Scale)) { m.cycleP6Scale() }.buttonStyle(StormButtonStyle())
        }
    }

    private var pageSpen: some View {
        SectionCard(emoji: "✒️", title: "S Pen", subtitle: "A S Pen vira um segundo controle ao ser removida do celular.") {
            muted("A S Pen é só dos Galaxy S Ultra: não existe no iPhone.")
        }
    }
}
