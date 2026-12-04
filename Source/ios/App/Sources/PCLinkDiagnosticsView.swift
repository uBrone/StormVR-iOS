import Network
import StormCore
import SwiftUI
import UIKit

/// Teste de conexão com o driver SteamVR original (Fase 3). Envia pacotes SINTÉTICOS de diagnóstico — não é
/// rastreamento — e mostra, por canal, até onde vai a evidência: socket preparado → pacote enviado → resposta
/// recebida → confirmado pelo driver → validado por você no SteamVR.
@MainActor
final class PCLinkDiagnosticsModel: ObservableObject {
    struct ChannelView: Identifiable {
        let channel: PCLink.Channel
        var status = PCLink.ChannelStatus()
        var bursting = false
        var userConfirmed = false
        var id: Int { channel.rawValue }
    }

    @Published var host: String
    @Published var headPort: String
    @Published private(set) var channels: [ChannelView] = PCLink.Channel.allCases.map { ChannelView(channel: $0) }
    @Published private(set) var log = PCLinkLog(capacity: 400)
    @Published private(set) var running = false
    /// Interfaces do aparelho (NWPathMonitor); `nil` até a primeira leitura.
    @Published private var devicePath: (satisfied: Bool, interfaces: [PCLinkDiagnostics.InterfaceKind])?
    /// Linha "Rede do celular": combina as interfaces do aparelho com as rotas reais dos canais (o monitor não vê a
    /// interface bridge do Acesso Pessoal; o socket vê).
    var network: String {
        guard let d = devicePath else { return "verificando…" }
        let routes = channels.compactMap { $0.status.route }
        return PCLinkDiagnostics.networkSummary(satisfied: d.satisfied, interfaces: d.interfaces, channelRoutes: routes)
    }
    @Published var problem: String?

    private let settings: StormSettings
    private var link: PCLink?
    private var refreshTimer: Timer?
    private let monitor = NWPathMonitor()
    private var backgroundObserver: NSObjectProtocol?
    private let burstQueue = DispatchQueue(label: "StormVR-PCLink-burst", qos: .userInitiated)
    private let history = PCLinkSessionHistory()
    private var sessionStarted: Date?
    /// Sessão já encerrada e salva no histórico, mas ainda na tela: não se repete como "anterior" no relatório.
    private var shownRecordStart: Date?

    init(settings: StormSettings = StormSettings()) {
        self.settings = settings
        host = settings.host
        headPort = String(settings.port)
        monitor.pathUpdateHandler = { [weak self] path in
            // Todas as interfaces, não só a rota padrão: com o Acesso Pessoal a rota padrão é o celular (dados móveis),
            // mas o PC está na interface bridge (ver PCLinkDiagnostics.InterfaceKind).
            let kinds = path.availableInterfaces.map { PCLinkDiagnostics.InterfaceKind(type: $0.type, name: $0.name) }
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in self?.devicePath = (satisfied, kinds) }
        }
        monitor.start(queue: DispatchQueue(label: "StormVR-PCLink-path"))
        // Encerramento seguro: o iOS suspende o app em segundo plano; os sockets são fechados antes.
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop(reason: "app em segundo plano") }
        }
    }

    deinit {
        monitor.cancel()
        refreshTimer?.invalidate()
        link?.stop()
        if let o = backgroundObserver { NotificationCenter.default.removeObserver(o) }
    }

    var deviceId: UInt32 { settings.deviceId }
    var session: UInt32? { link?.session }

    func port(of c: PCLink.Channel) -> UInt16 {
        switch c {
        case .head: return UInt16(headPort) ?? 0
        case .hand: return Kbt.portHand
        case .controllerRight: return Kbt.portPC
        case .controllerLeft: return Kbt.portPCLeft
        }
    }

    func start() {
        guard !running else { return }
        problem = nil
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hp = UInt16(headPort), hp > 0 else { problem = "Porta da cabeça inválida."; return }
        let config = PCLink.Config(host: h, headPort: hp, deviceId: settings.deviceId)
        if let p = config.hostProblem { problem = p; return }
        settings.host = h
        settings.port = Int(hp)
        let l = PCLink(config: config)
        l.onEvent = { [weak self] e in
            let m: (at: Date, text: String)?
            switch e {
            case .sent(let c, let info):
                // Uma linha a cada 60 envios (a contagem completa fica nos contadores).
                m = (info.seq % 60 == 0) ? PCLinkDiagnostics.logMessage(c, e, port: config.port(of: c)) : nil
            case .state(let c, _), .sendFailed(let c, _), .received(let c, _):
                m = PCLinkDiagnostics.logMessage(c, e, port: config.port(of: c))
            }
            if let m = m { Task { @MainActor [weak self] in self?.append(m.text, at: m.at) } }
        }
        link = l
        for i in channels.indices { channels[i] = ChannelView(channel: channels[i].channel) }
        log.removeAll()
        sessionStarted = Date()
        shownRecordStart = nil
        if PCLinkDiagnostics.isPersonalHotspotAddress(h) {
            append("— o IP do PC está na faixa do Acesso Pessoal (172.20.10.x): o PC deve estar ligado ao celular pelo cabo ou pelo Wi-Fi do celular")
        }
        append("— início: PC \(h), cabeça :\(hp), mãos :\(Kbt.portHand), controles :\(Kbt.portPC)/:\(Kbt.portPCLeft), deviceId \(String(format: "%08X", settings.deviceId)), sessão \(String(format: "%08X", l.session))")
        l.start()
        running = true
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    func stop(reason: String = "parado pelo usuário") {
        guard running, let l = link else { return }
        refresh()
        l.stop()
        refreshTimer?.invalidate(); refreshTimer = nil
        running = false
        refresh(from: l)
        link = nil
        append("— fim: \(reason)")
        if let st = sessionStarted {
            history.add(PCLinkSessionRecord(started: st, ended: Date(), reason: reason,
                                            summary: ["PC \(host) · rede: \(network)"] + channelLines(),
                                            tail: log.lines))
            shownRecordStart = st
            sessionStarted = nil
        }
    }

    private func channelLines() -> [String] {
        channels.flatMap { PCLinkDiagnostics.statusLines($0.channel, $0.status, evidence: evidence($0), declared: $0.userConfirmed) }
    }

    private func refresh() { if let l = link { refresh(from: l) } }

    private func refresh(from l: PCLink) {
        let snapshot = PCLink.Channel.allCases.map { l.status(of: $0) }
        for (i, s) in snapshot.enumerated() { channels[i].status = s }
    }

    private func append(_ line: String, at: Date = Date()) {
        log.append(line, at: at)
    }

    /// Rajada de 180 pacotes SINTÉTICOS a ~60 Hz num canal.
    func burst(_ c: PCLink.Channel) {
        guard running, let l = link, let i = channels.firstIndex(where: { $0.channel == c }), !channels[i].bursting else { return }
        channels[i].bursting = true
        append("— rajada SINTÉTICA em \(c): \(PCLinkDiagnostics.burstCount) pacotes")
        burstQueue.async { [weak self] in
            for _ in 0..<PCLinkDiagnostics.burstCount {
                guard l.isRunning else { break }
                switch c {
                case .head:
                    // Pose fixa (identidade, origem) e 3DoF: o HMD fica olhando para a frente.
                    l.sendHead(quat: .identity, synthetic: true)
                case .hand:
                    // Nenhum lado com TRACKED: o driver registra o recebimento sem desenhar mãos.
                    l.sendHands(flags: 0, left: PCLinkDiagnostics.emptyHand, right: PCLinkDiagnostics.emptyHand, synthetic: true)
                case .controllerRight, .controllerLeft:
                    let left = c == .controllerLeft
                    l.sendController(PCLinkDiagnostics.controllerPacket(left: left, uptimeMs: KbtClock.uptimeMs32()), left: left, synthetic: true)
                }
                Thread.sleep(forTimeInterval: Double(PCLinkDiagnostics.burstIntervalMs) / 1000)
            }
            Task { @MainActor [weak self] in
                guard let self = self, let j = self.channels.firstIndex(where: { $0.channel == c }) else { return }
                self.channels[j].bursting = false
                self.refresh()
            }
        }
    }

    func toggleUserConfirmation(_ c: PCLink.Channel) {
        guard let i = channels.firstIndex(where: { $0.channel == c }) else { return }
        channels[i].userConfirmed.toggle()
        append("— \(c): você \(channels[i].userConfirmed ? "MARCOU" : "desmarcou") a confirmação no SteamVR (declaração manual)")
    }

    func evidence(_ v: ChannelView) -> PCLinkDiagnostics.Evidence {
        v.userConfirmed ? .physicallyValidated : PCLinkDiagnostics.evidence(v.status)
    }

    /// Texto para copiar: sem segredos (só IP do PC, portas, ids aleatórios e campos dos pacotes).
    func report() -> String {
        let info = AppInfo()
        var out = ["StormVR iOS \(info.version) (\(info.build)) commit \(info.shortCommit)",
                   "Aparelho \(DiagnosticsView.machine()) iOS \(UIDevice.current.systemVersion) · rede: \(network)",
                   "PC \(host) · cabeça :\(headPort) · mãos :\(Kbt.portHand) · controles :\(Kbt.portPC)/:\(Kbt.portPCLeft)",
                   "Pacotes de teste são SINTÉTICOS (pose fixa, mãos sem TRACKED, controle parado).", ""]
        out.append(contentsOf: channelLines())
        out.append("")
        out.append("Registro desta sessão (linhas repetidas agrupadas com ×N e horários da primeira–última):")
        out.append(contentsOf: log.lines)
        out.append("")
        out.append("Sessões anteriores (até \(PCLinkSessionHistory.maxSessions), mais recente primeiro):")
        out.append(contentsOf: PCLinkSessionHistory.reportLines(history.records.filter { $0.started != shownRecordStart }))
        return out.joined(separator: "\n")
    }
}

struct PCLinkDiagnosticsView: View {
    @StateObject private var model = PCLinkDiagnosticsModel()
    @State private var copied = false

    var body: some View {
        List {
            Section(footer: Text("Estes são pacotes de TESTE (sintéticos), não rastreamento. Cabeça: pose fixa olhando para a frente. Mãos: nenhuma mão marcada como rastreada. Controle: parado, sem botões. O rastreamento real chega nas Fases 4 e 5.")) {
                Label("Pacotes sintéticos de diagnóstico", systemImage: "exclamationmark.triangle")
                    .foregroundColor(.orange)
            }
            Section(header: Text("PC com SteamVR"),
                    footer: Text("Na primeira vez o iOS pede acesso à Rede Local: toque em Permitir. Se negou, ative em Ajustes > Privacidade e Segurança > Rede Local > StormVR. O PC precisa estar na mesma rede Wi-Fi e liberar as portas UDP 5555 a 5558 no firewall do Windows.")) {
                HStack {
                    Text("IP do PC")
                    TextField("ex.: 192.168.0.10", text: $model.host)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).disableAutocorrection(true)
                        .multilineTextAlignment(.trailing).disabled(model.running)
                }
                HStack {
                    Text("Porta da cabeça")
                    TextField("5556", text: $model.headPort).keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing).disabled(model.running)
                }
                row("Portas fixas", "mãos \(Kbt.portHand) · controles \(Kbt.portPC) (dir.) / \(Kbt.portPCLeft) (esq.)")
                row("Rede do celular", model.network)
                row("deviceId", String(format: "%08X", model.deviceId))
                if let s = model.session { row("Sessão", String(format: "%08X", s)) }
                if let p = model.problem { Text(p).foregroundColor(.red) }
                if model.running {
                    Button("Parar e fechar os sockets") { model.stop() }.foregroundColor(.red)
                } else {
                    Button("Abrir conexão (4 sockets UDP)") { model.start() }
                }
            }
            ForEach(model.channels) { v in channelSection(v) }
            Section(header: Text("Registro (\(model.log.entries.count) linhas)")) {
                Button(copied ? "Copiado ✓" : "Copiar relatório e registro") {
                    UIPasteboard.general.string = model.report()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                ForEach(Array(model.log.lines.suffix(80).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Teste de conexão SteamVR")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.stop(reason: "tela fechada") }
    }

    @ViewBuilder
    private func channelSection(_ v: PCLinkDiagnosticsModel.ChannelView) -> some View {
        let s = v.status
        let ev = model.evidence(v)
        Section(header: Text("\(v.channel.description) · UDP \(model.port(of: v.channel))"), footer: Text(footer(v.channel))) {
            row("Socket", s.stateDescription)
            if let r = s.route { row("Rota até o PC", r.description) }
            row("Evidência", ev.description)
            evidenceLadder(ev)
            row("Enviados", "\(s.sent) (\(s.bytesSent) B) · erros \(s.sendErrors)")
            if let last = s.lastSent {
                row("Último envio", "\(last.kind) \(last.size) B seq \(last.seq)" + (last.timeUs.map { " t=\($0) µs" } ?? "") + (last.synthetic ? " · SINTÉTICO" : ""))
            }
            row("Recebidos", "\(s.received) · comandos válidos \(s.validCommands)")
            if let r = s.lastReceived {
                row("Última resposta", r.command.map { "KbtCommand \($0.summary)" } ?? "\(r.bytes.count) B inválido: \(r.invalidReason ?? "?")")
            }
            if let e = s.activeError {
                row("Erro", e).foregroundColor(.red)
            } else if let e = s.lastError {
                row("Último erro (resolvido\(s.recoveredAt.map { " às " + PCLinkLog.time($0) } ?? ""))", e).foregroundColor(.secondary)
            }
            Button(v.bursting ? "Enviando…" : "Enviar rajada de teste (\(PCLinkDiagnostics.burstCount) pacotes)") { model.burst(v.channel) }
                .disabled(!model.running || v.bursting)
            Button(v.userConfirmed ? "✓ Você confirmou no SteamVR (toque para desfazer)" : "Marcar: confirmei no SteamVR / log do driver") {
                model.toggleUserConfirmation(v.channel)
            }
            .font(.footnote)
        }
    }

    private func footer(_ c: PCLink.Channel) -> String {
        switch c {
        case .head: return "Confirmação: no PC, o log do driver (vrserver.txt) ou a aba Diagnóstico do painel mostra \"Pose da cabeca: recebendo de <IP do celular>\". O driver não responde à cabeça."
        case .hand: return "Confirmação: \"Maos rastreadas: recebendo de <IP>\" no log/painel. Nenhuma mão aparece, de propósito."
        case .controllerRight, .controllerLeft:
            return "O driver liga o celular como controle e RESPONDE com KbtCommand SET_MODE: isso aparece aqui como \"confirmado pelo driver\". No log: \"Controle celular (<IP>) ocupa a mao ...\"."
        }
    }

    private func evidenceLadder(_ ev: PCLinkDiagnostics.Evidence) -> some View {
        HStack(spacing: 4) {
            ForEach(PCLinkDiagnostics.Evidence.allCases.filter { $0 != .none }, id: \.rawValue) { step in
                Capsule().fill(step <= ev ? Color.green : Color.gray.opacity(0.35)).frame(height: 6)
            }
        }
        .accessibilityLabel("Nível de evidência: \(ev.description)")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
}
