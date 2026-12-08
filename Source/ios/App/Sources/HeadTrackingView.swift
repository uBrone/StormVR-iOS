import MetalKit
import StormCore
import StormRender
import StormTracking
import SwiftUI
import UIKit
import simd

/// Rastreamento REAL da cabeça (Fase 4): CoreMotion (3DoF) ou CoreMotion + ARKit (6DoF) → driver SteamVR (UDP 5556).
/// Mãos (Fase 5): MediaPipe sobre os quadros do ARKit (6DoF) ou da AVFoundation (3DoF) → UDP 5557.
/// Separado do "Teste de conexão" da Fase 3, que continua enviando só pacotes SINTÉTICOS.
@MainActor
final class HeadTrackingModel: ObservableObject {
    @Published var host: String
    @Published var mode: HeadTrackingMode
    @Published var landscape: HeadsetLandscape
    @Published private(set) var snap: HeadTrackingSession.Snapshot?
    @Published private(set) var running = false
    @Published private(set) var log = PCLinkLog(capacity: 400)
    @Published var problem: String?
    @Published private(set) var cpu: Double?
    @Published private(set) var memoryMB: Double?
    @Published private(set) var thermal = ProcessMetrics.thermalLabel()
    @Published var handsOn: Bool { didSet { settings.handsOn = handsOn } }
    @Published var twoHands: Bool { didSet { settings.twoHands = twoHands } }
    @Published var handFps: Int { didSet { settings.handMaxFps = handFps } }
    @Published var handScale: Float { didSet { settings.handScale = handScale } }
    /// Último estado do ARKit visto (o relatório copiado depois de Parar mantém formato e luz).
    private var lastAR: ARCameraSource.Status?
    private var lastYprLog: Date?
    private var mismatchLogged = false

    private let settings: StormSettings
    private(set) var session: HeadTrackingSession?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var started: Date?

    init(settings: StormSettings = StormSettings()) {
        self.settings = settings
        host = settings.host
        mode = settings.sixDof ? .sixDoF : .threeDoF
        landscape = HeadsetLandscape(rawValue: settings.orientation) ?? .default
        handsOn = settings.handsOn
        twoHands = settings.twoHands
        handFps = settings.handMaxFps
        handScale = settings.handScale
        let nc = NotificationCenter.default
        // O iOS suspende o app em segundo plano: sensores, câmera e sockets são encerrados antes (sem envio "congelado").
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop(reason: "app em segundo plano") }
        })
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.thermal = ProcessMetrics.thermalLabel()
                if self.running { self.append("estado térmico: \(self.thermal)") }
            }
        })
    }

    deinit {
        timer?.invalidate()
        session?.stop(reason: "tela fechada")
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    var deviceId: UInt32 { settings.deviceId }

    func setMode(_ m: HeadTrackingMode) {
        guard !running else { return }
        mode = m
        settings.sixDof = m == .sixDoF
    }

    func setLandscape(_ l: HeadsetLandscape) {
        guard !running else { return }
        landscape = l
        settings.orientation = l.rawValue
    }

    func start() {
        guard !running else { return }
        problem = nil
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = UInt16(clamping: settings.port)
        let hands: HeadTrackingSession.Config.Hands? = handsOn
            ? .init(tracker: .init(maxHands: twoHands ? 2 : 1, maxFps: handFps, handScale: handScale),
                    sendPos: settings.sendHandPos, sendPinch: settings.sendHandPinch)
            : nil
        let s = HeadTrackingSession(config: .init(host: h, headPort: port, deviceId: settings.deviceId, mode: mode,
                                                  landscape: landscape, rateHz: settings.rateHz, hands: hands))
        s.onEvent = { [weak self] e in Task { @MainActor [weak self] in self?.append(e) } }
        s.link.onEvent = { [weak self] e in
            let m: (at: Date, text: String)?
            switch e {
            case .state(let c, _), .sendFailed(let c, _), .received(let c, _):
                m = PCLinkDiagnostics.logMessage(c, e, port: port)
            case .sent:
                m = nil
            }
            if let m = m { Task { @MainActor [weak self] in self?.append(m.text, at: m.at) } }
        }
        log.removeAll()
        lastAR = nil; lastYprLog = Date(); mismatchLogged = false
        if PCLinkDiagnostics.isPersonalHotspotAddress(h) {
            append("o IP do PC está na faixa do Acesso Pessoal (172.20.10.x): o PC deve estar ligado ao celular pelo cabo ou pelo Wi-Fi do celular")
        }
        if let why = s.start() {
            problem = why
            append("não iniciou: \(why)")
            return
        }
        settings.host = h
        session = s
        running = true
        HomeView.applyBtForward()                             // `PoseService`: controles Bluetooth vão ao PC junto com a pose
        started = Date()
        UIApplication.shared.isIdleTimerDisabled = true      // como a Sala VR: a tela não apaga durante o rastreamento
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        refresh()
    }

    func stop(reason: String = "parado pelo usuário") {
        guard running, let s = session else { return }
        s.stop(reason: reason)
        timer?.invalidate(); timer = nil
        running = false
        snap = s.snapshot
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func recenter() { session?.recenter() }

    /// Pose para o renderizador (a MESMA que foi enviada por último ao PC). Barata: só uma trava.
    nonisolated static func renderPose(from s: HeadTrackingSession?) -> RenderHeadPose? {
        guard let p = s?.engine.snapshot.lastPose else { return nil }
        let q = simd_quatf(ix: Float(p.quat.x), iy: Float(p.quat.y), iz: Float(p.quat.z), r: Float(p.quat.w))
        let pos = p.position.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) } ?? .zero
        return RenderHeadPose(orientation: q, position: pos)
    }

    private func refresh() {
        guard let s = session else { return }
        let sn = s.snapshot
        snap = sn
        if let a = sn.ar { lastAR = a }
        if let last = lastYprLog, Date().timeIntervalSince(last) >= 30, let ypr = sn.engine.yawPitchRoll {
            lastYprLog = Date()
            var line = String(format: "a cada 30 s: yaw=%.1f° pitch=%.1f° roll=%.1f°", ypr.yaw, ypr.pitch, ypr.roll)
            if let p = sn.engine.lastPose?.position { line += String(format: " pos=(%.2f, %.2f, %.2f) m", p.x, p.y, p.z) }
            if sn.hands != nil { line += " mãos: E=\(sn.handsOutput.valid[0] ? "sim" : "não") D=\(sn.handsOutput.valid[1] ? "sim" : "não")" }
            append(line)
        }
        if sn.engine.landscapeMismatch && !mismatchLogged {
            mismatchLogged = true
            append("aviso: pela gravidade, o topo do celular parece estar do OUTRO lado do escolhido (\(landscape.label.lowercased()))")
        }
        cpu = ProcessMetrics.cpuPercent()
        memoryMB = ProcessMetrics.memoryMB()
        thermal = ProcessMetrics.thermalLabel()
    }

    private func append(_ line: String, at: Date = Date()) { log.append(line, at: at) }

    // MARK: textos (também usados no relatório)

    var positionSourceLine: String {
        guard let s = snap else { return "—" }
        if s.engine.mode == .threeDoF { return "sem posição (3DoF): só rotação" }
        if s.engine.positionFresh { return "MEDIDA pelo ARKit (pacote 6DoF)" }
        return "FALLBACK 3DoF: sem posição medida agora (\(s.engine.arTracking.label)); o pacote sai só com rotação"
    }

    func lines() -> [String] {
        guard let s = snap else { return ["(sem sessão)"] }
        let e = s.engine
        var out: [String] = []
        out.append("modo=\(e.mode.rawValue) celular=\(e.landscape.label.lowercased()) executando=\(s.running ? "sim" : "não")\(s.stopReason.map { " fim=\($0)" } ?? "")")
        out.append("posição: \(positionSourceLine)")
        if let p = e.lastPose {
            out.append(String(format: "quat w=%.4f x=%.4f y=%.4f z=%.4f", p.quat.w, p.quat.x, p.quat.y, p.quat.z))
            if let ypr = e.yawPitchRoll { out.append(String(format: "yaw=%.1f° pitch=%.1f° roll=%.1f° (mesma fórmula do painel do driver)", ypr.yaw, ypr.pitch, ypr.roll)) }
            if let v = p.position { out.append(String(format: "pos x=%.3f y=%.3f z=%.3f m (SteamVR, relativa ao recentro)", v.x, v.y, v.z)) }
            out.append("pacote: flags=\(p.flags) trackingMode=\(p.trackingMode) recenterCount=\(p.recenterCount) timeUs=\(p.timeUs)")
        }
        out.append(String(format: "recentro: rumo %.1f°", e.heading0Degrees) + " · \(e.recenterPending ? "pendente" : "aplicado") · contagem \(e.recenterCount)")
        out.append("convenção do quaternion do CoreMotion: \(e.convention.verdict.rawValue) (votos \(e.convention.votesHamilton)/\(e.convention.votesTransposed), erro da gravidade \(e.convention.lastErrorDegrees.isFinite ? String(format: "%.1f°", e.convention.lastErrorDegrees) : "—"))")
        out.append(String(format: "taxas: sensor %.0f Hz · envio %.0f Hz · ARKit %.0f Hz", s.motionHz, s.sendHz, s.arHz))
        out.append("amostras \(e.motionSamples) · enviados \(s.sent) · rejeitadas (NaN/norma) \(e.rejectedPoses) · atrasadas descartadas \(s.staleDropped) · sem socket pronto \(s.notReadySkipped) · timeUs corrigidos \(e.timestampCorrections)")
        out.append(String(format: "latência LOCAL (amostra do sensor → pacote entregue ao socket): média %.1f ms, máx. %.1f ms (2 s). NÃO é a latência ponta a ponta.", s.localLatency.avgMs, s.localLatency.maxMs))
        out.append("socket da cabeça: \(s.link.stateDescription) rota=\(s.link.route?.description ?? "?") enviados=\(s.link.sent) (\(s.link.bytesSent) B) erros=\(s.link.sendErrors)")
        if e.landscapeMismatch {
            out.append("AVISO: pela gravidade, o topo do celular parece estar do OUTRO lado do escolhido (cena de cabeça para baixo)")
        }
        if e.mode == .sixDoF {
            let a = s.ar ?? lastAR
            out.append("ARKit: \(e.arTracking.label) · quadros \(e.arFrames) · formato \(a?.videoFormat ?? "—") · interrupções \(a?.interruptions ?? 0)\(a?.interrupted == true ? " (interrompido agora)" : "") · luz \(a?.ambientLux.map { String(format: "%.0f lm", $0) } ?? "—")")
            out.append(String(format: "alinhamento AR↔giroscópio %.1f° · atraso da câmera %.0f ms", e.yawOffsetDegrees, e.cameraLatencyMs))
            if let f = a?.failure { out.append("ARKit falhou: \(f)") }
        }
        out.append(contentsOf: handLines(s))
        out.append("CPU \(cpu.map { String(format: "%.0f%%", $0) } ?? "—") · memória \(memoryMB.map { String(format: "%.0f MB", $0) } ?? "—") · térmico \(thermal)")
        return out
    }

    static func handState(_ o: HandsOutput, _ i: Int) -> String {
        guard o.valid[i] else { return "não vista" }
        return (o.pinch[i] ? "PINÇA" : "aberta") + String(format: " (razão %.2f)", o.ratio[i])
    }

    func handLines(_ s: HeadTrackingSession.Snapshot) -> [String] {
        guard let d = s.hands else { return handsOn || s.handLink != nil ? ["mãos: desligadas nesta sessão"] : [] }
        var out: [String] = []
        let src = s.engine.mode == .sixDoF ? "quadros do ARKit (mesma câmera do 6DoF)" : "câmera pela AVFoundation (3DoF)"
        out.append("mãos: \(d.stage) · \(d.delegate)\(d.halfResolution ? " ½res" : "") · imagem \(d.imageSize) · fonte: \(src)")
        out.append(String(format: "mãos: %ld/%ld qps (processadas/câmera) · %.0f ms por quadro (média %.0f) · atraso da câmera %.0f ms", d.procFps, d.camFps, d.lastMs, d.avgMs, d.cameraLatencyMs))
        out.append("mãos: entregues \(d.submitted) · processadas \(d.processed) · substituídas (só o mais recente) \(d.dropped) · erros \(d.errors) · detectadas no último \(d.lastHands) · votos do rótulo \(d.swapVotes)")
        out.append("mão esquerda: \(Self.handState(s.handsOutput, 0)) · mão direita: \(Self.handState(s.handsOutput, 1))")
        for o in d.overlay {
            out.append("  detalhe \(o.slot == 0 ? "esquerda" : "direita"): rótulo \(o.label.isEmpty ? "—" : o.label) " + String(format: "%.0f%% · %.0f cm · pinça %.2f", o.score * 100, o.depth * 100, o.ratio))
        }
        if let l = s.handLink {
            out.append("socket das mãos (5557): " + "\(l.stateDescription) enviados=\(l.sent) erros=\(l.sendErrors)" + String(format: " · %.0f pacotes/s", s.handSendHz))
        }
        if let c = s.avCamera { out.append("câmera AVFoundation: \(c.format) · intrínsecos \(c.intrinsicsSource) · quadros \(c.frames)\(c.interrupted ? " (interrompida)" : "")\(c.failure.map { " · falha: \($0)" } ?? "")") }
        if !d.lastError.isEmpty { out.append("mãos: último erro: \(d.lastError)") }
        return out
    }

    func report() -> String {
        let info = AppInfo()
        var out = ["StormVR iOS \(info.version) (\(info.build)) commit \(info.shortCommit) — RASTREAMENTO REAL DA CABEÇA\(handsOn ? " E DAS MÃOS" : "") (sensores e câmera, não sintético)",
                   "Aparelho \(DiagnosticsView.machine()) iOS \(UIDevice.current.systemVersion)",
                   "PC \(host):\(settings.port) · deviceId \(String(format: "%08X", deviceId))\(session.map { String(format: " · sessão %08X", $0.link.session) } ?? "")",
                   "início \(started.map { ISO8601DateFormatter().string(from: $0) } ?? "—")", ""]
        out.append(contentsOf: lines())
        out.append("")
        out.append("Registro (linhas repetidas agrupadas com ×N):")
        out.append(contentsOf: log.lines)
        return out.joined(separator: "\n")
    }
}

struct HeadTrackingView: View {
    @StateObject private var model = HeadTrackingModel()
    @State private var copied = false
    @State private var stereo = false

    var body: some View {
        ZStack {
            list
            if stereo {
                StereoOverlay(model: model, close: { setStereo(false) })
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .navigationTitle("Rastreamento (cabeça e mãos)")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(stereo)
        .statusBar(hidden: stereo)
        .onDisappear {
            setStereo(false)
            model.stop(reason: "tela fechada")
        }
    }

    private var list: some View {
        List {
            Section(footer: Text("Pose REAL dos sensores do iPhone. Para pacotes de teste sintéticos use \"Testar conexão com o SteamVR\" na tela inicial.")) {
                Label("Rastreamento real (CoreMotion\(model.mode == .sixDoF ? " + ARKit" : ""))", systemImage: "gyroscope")
                    .foregroundColor(Theme.ok)
            }
            Section(header: Text("Configuração"),
                    footer: Text(model.mode == .sixDoF
                                 ? "6DoF: rotação pelo giroscópio e posição pela câmera traseira (ARKit). Sem posição medida, o app envia só rotação (3DoF) e avisa aqui."
                                 : "3DoF: só rotação pelo giroscópio (CoreMotion). Não usa a câmera. No iOS, só funciona com o app aberto na tela.")) {
                HStack {
                    Text("IP do PC")
                    TextField("ex.: 192.168.0.10", text: $model.host)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).disableAutocorrection(true)
                        .multilineTextAlignment(.trailing).disabled(model.running)
                }
                Picker("Modo", selection: Binding(get: { model.mode }, set: { model.setMode($0) })) {
                    ForEach(HeadTrackingMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).disabled(model.running)
                Picker("Celular no headset", selection: Binding(get: { model.landscape }, set: { model.setLandscape($0) })) {
                    ForEach(HeadsetLandscape.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .disabled(model.running)
                Toggle("Mãos pela câmera (MediaPipe)", isOn: $model.handsOn).disabled(model.running)
                if model.handsOn {
                    Toggle("2 mãos (mais pesado)", isOn: $model.twoHands).disabled(model.running)
                    Picker("Mãos: máximo de quadros/s", selection: $model.handFps) {
                        ForEach([15, 20, 30, 45, 60], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .disabled(model.running)
                    VStack(alignment: .leading) {
                        Text("Tamanho da mão (calibra a distância): \(Int((model.handScale * 100).rounded()))%")
                        Slider(value: Binding(get: { Double(model.handScale) }, set: { model.handScale = Float($0) }), in: 0.80...1.30, step: 0.01)
                    }
                    .disabled(model.running)
                }
                if let p = model.problem { Text(p).foregroundColor(.red) }
                if model.running {
                    Button("Recentralizar (olhe para a frente)") { model.recenter() }
                    Button("Visualização estéreo de diagnóstico") { setStereo(true) }
                    Button("Parar") { model.stop() }.foregroundColor(.red)
                } else {
                    Button(model.mode == .sixDoF ? "Iniciar rastreamento 6DoF" : "Iniciar rastreamento 3DoF") { model.start() }
                }
            }
            if let s = model.snap, s.engine.landscapeMismatch {
                Section {
                    Text("Pela gravidade, o topo do celular parece estar do OUTRO lado do escolhido em \"Celular no headset\". A cena fica de cabeça para baixo: pare e escolha o outro lado.")
                        .foregroundColor(.orange)
                }
            }
            if let s = model.snap, s.hands != nil {
                Section(header: Text("Mãos"), footer: Text("Imagem que o MediaPipe recebe (em pé) com os pontos detectados: esquerda em azul, direita em laranja. Rótulo = o que o MediaPipe disse (ele vem trocado com a câmera traseira e o app corrige); distância estimada pelo tamanho da mão; pinça: liga abaixo de 0,40 e solta acima de ~0,46–0,58. Mudanças vão para o registro.")) {
                    HandOverlayView(session: model.session)
                        .frame(height: 200)
                    row("Esquerda / direita", "\(HeadTrackingModel.handState(s.handsOutput, 0)) / \(HeadTrackingModel.handState(s.handsOutput, 1))")
                    if let d = s.hands {
                        ForEach(d.overlay.indices, id: \.self) { i in
                            let o = d.overlay[i]
                            row(o.slot == 0 ? "Esquerda (detalhe)" : "Direita (detalhe)",
                                "rótulo \(o.label.isEmpty ? "—" : o.label) " + String(format: "%.0f%% · %.0f cm · pinça %.2f", o.score * 100, o.depth * 100, o.ratio))
                        }
                        row("MediaPipe", "\(d.stage) · \(d.delegate)\(d.halfResolution ? " ½res" : "")")
                        row("Quadros/s (mãos/câmera)", "\(d.procFps) / \(d.camFps)")
                        row("Tempo por quadro", String(format: "%.0f ms (média %.0f)", d.lastMs, d.avgMs))
                        if !d.lastError.isEmpty { row("Erro", d.lastError).foregroundColor(.orange) }
                    }
                    if let l = s.handLink { row("Socket das mãos (5557)", "\(l.stateDescription) · \(s.handSent) enviados") }
                }
            }
            if let s = model.snap {
                Section(header: Text("Estado")) {
                    row("Posição", model.positionSourceLine)
                        .foregroundColor(s.engine.mode == .sixDoF && !s.engine.positionFresh ? .orange : .primary)
                    if s.engine.mode == .sixDoF { row("ARKit", s.engine.arTracking.label) }
                    if let ypr = s.engine.yawPitchRoll {
                        row("Yaw / pitch / roll", String(format: "%.0f° / %.0f° / %.0f°", ypr.yaw, ypr.pitch, ypr.roll))
                    }
                    if let p = s.engine.lastPose?.position {
                        row("Posição (m)", String(format: "x %.2f · y %.2f · z %.2f", p.x, p.y, p.z))
                    }
                    row("Recentro", s.engine.recenterPending ? "pendente (olhe para a frente, não para cima/baixo)" : "aplicado (\(s.engine.recenterCount))")
                    row("Sensor / envio / ARKit", String(format: "%.0f / %.0f / %.0f Hz", s.motionHz, s.sendHz, s.arHz))
                    row("Socket da cabeça", s.link.stateDescription)
                    row("Rota", s.link.route?.description ?? "—")
                    row("Enviados / erros", "\(s.sent) / \(s.link.sendErrors)")
                    row("Latência local", String(format: "%.1f ms (máx. %.1f)", s.localLatency.avgMs, s.localLatency.maxMs))
                    row("CPU / memória", "\(model.cpu.map { String(format: "%.0f%%", $0) } ?? "—") / \(model.memoryMB.map { String(format: "%.0f MB", $0) } ?? "—")")
                    row("Térmico", model.thermal)
                }
            }
            Section(header: Text("Relatório e registro (\(model.log.entries.count) linhas)"),
                    footer: Text("A latência local vai da amostra do sensor até o pacote ser entregue ao socket. Ela não inclui a rede, o driver nem o SteamVR.")) {
                Button(copied ? "Copiado ✓" : "Copiar relatório") {
                    UIPasteboard.general.string = model.report()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                ForEach(Array(model.lines().enumerated()), id: \.offset) { _, l in
                    Text(l).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
                ForEach(Array(model.log.lines.suffix(60).enumerated()), id: \.offset) { _, l in
                    Text(l).font(.system(size: 11, design: .monospaced)).foregroundColor(Theme.muted)
                }
            }
        }
    }

    private func row(_ t: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(t)
            Spacer()
            Text(v).multilineTextAlignment(.trailing).foregroundColor(.secondary)
        }
    }

    private func setStereo(_ on: Bool) {
        guard on != stereo else { return }
        stereo = on
        OrientationLock.set(on ? OrientationLock.mask(for: model.landscape) : .portrait)
    }
}

/// Tela cheia em paisagem com o renderizador estéreo. Toque duplo: recentralizar; botão ✕: sair.
private struct StereoOverlay: View {
    @ObservedObject var model: HeadTrackingModel
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            StereoMetalView(model: model).onTapGesture(count: 2) { model.recenter() }
            VStack(alignment: .trailing, spacing: 6) {
                Button(action: close) {
                    Text("✕").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.55)))
                }
                Text(model.positionSourceLine).font(.system(size: 10)).foregroundColor(.white.opacity(0.8))
                    .padding(4).background(Color.black.opacity(0.4))
            }
            .padding(12)
        }
        .background(Color.black)
    }
}

private struct StereoMetalView: UIViewRepresentable {
    let model: HeadTrackingModel

    final class Coordinator { var renderer: StereoDiagnosticsRenderer? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        let r = StereoDiagnosticsRenderer(view: v)
        let session = model.session
        r?.poseProvider = { HeadTrackingModel.renderPose(from: session) }
        context.coordinator.renderer = r
        return v
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        uiView.isPaused = true
        uiView.delegate = nil
        coordinator.renderer = nil
    }
}

/// Desenho de diagnóstico dos 21 pontos de cada mão (imagem em pé, 0..1), atualizado a ~30 qps.
private struct HandOverlayView: View {
    let session: HeadTrackingSession?
    static let bones: [(Int, Int)] = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (5, 9), (9, 10), (10, 11), (11, 12),
                                      (9, 13), (13, 14), (14, 15), (15, 16), (13, 17), (0, 17), (17, 18), (18, 19), (19, 20)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let d = session?.handTracker?.diagnostics
            Canvas { ctx, size in
                let aspect = CGFloat(d?.overlayAspect ?? 16.0 / 9)
                var w = size.width, h = w / aspect
                if h > size.height { h = size.height; w = h * aspect }
                let rect = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
                ctx.fill(Path(rect), with: .color(.black))
                if let img = d?.preview {
                    ctx.draw(Image(decorative: img, scale: 1), in: rect)        // o que o MediaPipe recebeu
                }
                for hand in d?.overlay ?? [] where hand.points.count >= 21 {
                    let color: Color = hand.slot == 0 ? .blue : .orange
                    func pt(_ i: Int) -> CGPoint {
                        CGPoint(x: rect.minX + CGFloat(hand.points[i].x) * rect.width, y: rect.minY + CGFloat(hand.points[i].y) * rect.height)
                    }
                    var path = Path()
                    for (a, b) in Self.bones { path.move(to: pt(a)); path.addLine(to: pt(b)) }
                    ctx.stroke(path, with: .color(color), lineWidth: 2)
                    for i in 0..<21 {
                        let p = pt(i)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
                    }
                }
                if let d = d {
                    ctx.draw(Text("\(d.procFps) qps · \(Int(d.lastMs)) ms · \(d.lastHands) mão(s)").font(.system(size: 11)).foregroundColor(.white),
                             at: CGPoint(x: rect.minX + 6, y: rect.minY + 6), anchor: .topLeading)
                }
            }
        }
    }
}
