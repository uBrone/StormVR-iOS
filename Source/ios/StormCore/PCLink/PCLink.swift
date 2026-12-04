import Foundation
import Network

/// Comunicação UDP com o driver SteamVR original (porte de `PcLink.kt`, `PoseSender.kt` e `ControllerSender.kt`).
///
/// - Cabeça: `KbtHeadPacket` (60 B) para `host:headPort` (padrão 5556, a porta configurável do Android).
/// - Mãos: `KbtHandPacket` (92 B) para `host:5557`.
/// - Controles: `KbtPacket` (42 B) ou `KbtPacketP` (54 B) para `host:5555` (direita) ou `host:5558` (esquerda).
///
/// Cada canal é um `NWConnection` UDP unicast (sem broadcast/multicast, que exigiriam o entitlement
/// `com.apple.developer.networking.multicast`). O socket também ESCUTA: o driver responde com `KbtCommand` para a
/// porta de origem de quem envia controles (driver.cpp:499-509 `SendCmdTo`, 1676-1681 `SET_MODE` ao conectar).
///
/// Semântica honesta dos contadores: "enviado" = o datagrama foi entregue à pilha de rede do iOS sem erro.
/// UDP não confirma entrega; só um `KbtCommand` válido vindo do driver prova que ele recebeu algo.
///
/// Thread-safety: todos os métodos podem ser chamados de qualquer thread; o estado vive numa fila serial própria.
/// Os eventos (`onEvent`) chegam nessa fila; a interface deve repassá-los à main thread.
public final class PCLink {
    public enum Channel: Int, CaseIterable, Identifiable, CustomStringConvertible {
        case head, hand, controllerRight, controllerLeft
        public var id: Int { rawValue }
        public var description: String {
            switch self {
            case .head: return "Cabeça"
            case .hand: return "Mãos"
            case .controllerRight: return "Controle direito"
            case .controllerLeft: return "Controle esquerdo"
            }
        }
    }

    public struct Config: Equatable {
        public var host: String
        public var headPort: UInt16
        public var handPort: UInt16
        public var controllerPort: UInt16
        public var controllerLeftPort: UInt16
        public var deviceId: UInt32

        public init(host: String, headPort: UInt16 = Kbt.portHead, handPort: UInt16 = Kbt.portHand,
                    controllerPort: UInt16 = Kbt.portPC, controllerLeftPort: UInt16 = Kbt.portPCLeft, deviceId: UInt32) {
            self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            self.headPort = headPort; self.handPort = handPort
            self.controllerPort = controllerPort; self.controllerLeftPort = controllerLeftPort; self.deviceId = deviceId
        }

        public func port(of c: Channel) -> UInt16 {
            switch c {
            case .head: return headPort
            case .hand: return handPort
            case .controllerRight: return controllerPort
            case .controllerLeft: return controllerLeftPort
            }
        }

        /// Validação mínima antes de abrir sockets (o Android só descobre o erro no `InetAddress.getByName`).
        public var hostProblem: String? {
            if host.isEmpty { return "Informe o IP do PC." }
            if host.contains(" ") { return "O endereço não pode ter espaços." }
            for c in Channel.allCases where port(of: c) == 0 { return "Porta inválida (0) para \(c)." }
            return nil
        }
    }

    public enum SocketState: Equatable, CustomStringConvertible {
        case idle, preparing, ready, waiting(String), failed(String), cancelled
        public var description: String {
            switch self {
            case .idle: return "parado"
            case .preparing: return "preparando"
            case .ready: return "socket preparado"
            case .waiting(let why): return "aguardando rede: \(why)"
            case .failed(let why): return "falhou: \(why)"
            case .cancelled: return "encerrado"
            }
        }
        public var isReady: Bool { self == .ready }
    }

    /// Resumo de um datagrama entregue à pilha de rede.
    public struct SentInfo: Equatable {
        public let kind: String
        public let size: Int
        public let seq: UInt32
        public let timeUs: UInt64?
        public let synthetic: Bool
        public let at: Date

        public init(kind: String, size: Int, seq: UInt32, timeUs: UInt64?, synthetic: Bool, at: Date = Date()) {
            self.kind = kind; self.size = size; self.seq = seq; self.timeUs = timeUs; self.synthetic = synthetic; self.at = at
        }
    }

    /// Datagrama recebido de volta (do driver ou de qualquer remetente na porta).
    public struct Received: Equatable {
        public let bytes: [UInt8]
        public let command: KbtCommand?
        public let invalidReason: String?
        public let at: Date
    }

    public enum Event {
        case state(Channel, SocketState)
        case sent(Channel, SentInfo)
        case sendFailed(Channel, String)
        case received(Channel, Received)
    }

    public struct ChannelStatus: Equatable {
        public var state: SocketState = .idle
        public var sent: UInt64 = 0
        public var sendErrors: UInt64 = 0
        public var bytesSent: UInt64 = 0
        public var received: UInt64 = 0
        public var validCommands: UInt64 = 0
        /// Erro EM VIGOR: some quando o canal se recupera (envio bem-sucedido ou socket pronto de novo).
        public var activeError: String?
        /// Histórico: o último erro visto, mesmo já resolvido (com `lastErrorAt` e `recoveredAt`).
        public var lastError: String?
        public var lastErrorAt: Date?
        public var recoveredAt: Date?
        /// Envios seguidos que falharam (zera no primeiro envio bem-sucedido).
        public var consecutiveSendErrors: UInt64 = 0
        /// Interface usada até o PC (Wi-Fi, Acesso Pessoal, dados móveis...), lida do caminho real do socket.
        public var route: PCLinkDiagnostics.InterfaceKind?
        public var lastSent: SentInfo?
        public var lastReceived: Received?

        public init() {}

        public mutating func noteError(_ why: String, at: Date = Date()) {
            activeError = why
            lastError = why
            lastErrorAt = at
            recoveredAt = nil
        }

        public mutating func noteSendError(_ why: String, at: Date = Date()) {
            sendErrors += 1
            consecutiveSendErrors += 1
            noteError(why, at: at)
        }

        public mutating func noteSendSuccess(_ info: SentInfo, bytes: Int, at: Date = Date()) {
            sent += 1
            bytesSent += UInt64(bytes)
            lastSent = info
            consecutiveSendErrors = 0
            clearActiveError(at: at)
        }

        /// Recuperação: o erro deixa de estar em vigor, mas continua no histórico.
        public mutating func clearActiveError(at: Date = Date()) {
            guard activeError != nil else { return }
            activeError = nil
            recoveredAt = at
        }

        /// Estado mostrado ao usuário: o socket pode estar "pronto" para o iOS e mesmo assim os envios falharem
        /// (ex.: Acesso Pessoal desligado → POSIX 49). Nesse caso o estado diz isso.
        public var stateDescription: String {
            if state.isReady, consecutiveSendErrors > 0, let e = activeError {
                return "socket aberto, mas os envios estão falhando (\(consecutiveSendErrors) seguidos): \(e)"
            }
            return state.description
        }
    }

    public let config: Config
    /// Nova a cada criação do link (cada abertura, como no Android).
    public let session: UInt32

    public var onEvent: ((Event) -> Void)? {
        get { queue.sync { handler } }
        set { queue.sync { handler = newValue } }
    }

    private let queue = DispatchQueue(label: "StormVR-PCLink", qos: .userInteractive)
    private var handler: ((Event) -> Void)?
    private var connections: [Channel: NWConnection] = [:]
    private var status: [Channel: ChannelStatus] = [:]
    private var running = false
    private var headSeq: UInt32 = 0
    private var handSeq: UInt32 = 0
    private var controllerSeq: [Channel: UInt16] = [:]

    public init(config: Config, session: UInt32 = PcIdentity.makeSession()) {
        self.config = config
        self.session = session
        for c in Channel.allCases { status[c] = ChannelStatus() }
    }

    deinit { for (_, c) in connections { c.cancel() } }

    // MARK: ciclo de vida

    /// Abre os sockets pedidos (padrão: os quatro, como o teste de conexão). Idempotente.
    /// O rastreamento da cabeça abre só `.head`, como o PoseService do Android (só o socket da porta 5556).
    public func start(channels: [Channel] = Channel.allCases) {
        queue.async { [self] in
            guard !running else { return }
            if let p = config.hostProblem {
                for c in channels { setState(c, .failed(p)) }
                return
            }
            running = true
            for c in channels { open(c) }
        }
    }

    /// Fecha tudo (encerramento seguro: cancela os sockets, sem reabrir).
    public func stop() {
        queue.sync {
            running = false
            for (c, conn) in connections { conn.cancel(); setState(c, .cancelled) }
            connections.removeAll()
        }
    }

    public var isRunning: Bool { queue.sync { running } }

    public func status(of c: Channel) -> ChannelStatus { queue.sync { status[c] ?? ChannelStatus() } }

    /// Espera os envios pendentes da fila (usado pelos testes e pelo diagnóstico).
    public func flush() { queue.sync {} }

    private func open(_ c: Channel) {
        guard running, let port = NWEndpoint.Port(rawValue: config.port(of: c)) else { return }
        let params = NWParameters.udp
        params.serviceClass = .responsiveData          // equivalente ao trafficClass 0x10 (IPTOS_LOWDELAY) do Android
        let conn = NWConnection(host: NWEndpoint.Host(config.host), port: port, using: params)
        connections[c] = conn
        setState(c, .preparing)
        conn.stateUpdateHandler = { [weak self, weak conn] st in
            guard let self = self, let conn = conn else { return }
            self.handleState(st, channel: c, conn: conn)
        }
        conn.pathUpdateHandler = { [weak self, weak conn] path in
            guard let self = self, let conn = conn, self.connections[c] === conn else { return }
            self.status[c]?.route = Self.route(of: path)
        }
        conn.start(queue: queue)
        receive(on: conn, channel: c)
    }

    /// A interface real até o PC (o caminho do próprio socket, não o "Wi-Fi/dados" genérico do aparelho).
    static func route(of path: NWPath) -> PCLinkDiagnostics.InterfaceKind? {
        guard let i = path.availableInterfaces.first else { return nil }
        return PCLinkDiagnostics.InterfaceKind(type: i.type, name: i.name)
    }

    private func handleState(_ st: NWConnection.State, channel c: Channel, conn: NWConnection) {
        guard connections[c] === conn else { return }
        switch st {
        case .setup, .preparing: setState(c, .preparing)
        case .ready:
            if let p = conn.currentPath { status[c]?.route = Self.route(of: p) }
            setState(c, .ready)
        case .waiting(let e): setState(c, .waiting(Self.describe(e)))
        case .failed(let e):
            setState(c, .failed(Self.describe(e)))
            conn.cancel()
            connections[c] = nil
            // Mesmo comportamento do Android: fecha o socket e tenta de novo após 500 ms (PoseSender.kt:105-110).
            queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self, self.running, self.connections[c] == nil else { return }
                self.open(c)
            }
        case .cancelled: break
        @unknown default: break
        }
    }

    private func receive(on conn: NWConnection, channel c: Channel) {
        conn.receiveMessage { [weak self, weak conn] data, _, _, error in
            guard let self = self, let conn = conn, self.connections[c] === conn else { return }
            if let data = data, !data.isEmpty {
                let bytes = [UInt8](data)
                var cmd: KbtCommand?
                var invalid: String?
                do { cmd = try KbtCommand.decode(bytes) } catch { invalid = "\(error)" }
                let r = Received(bytes: bytes, command: cmd, invalidReason: invalid, at: Date())
                self.status[c]?.received += 1
                if cmd != nil { self.status[c]?.validCommands += 1 }
                self.status[c]?.lastReceived = r
                self.handler?(.received(c, r))
            }
            if error == nil {
                self.receive(on: conn, channel: c)
            } else {
                // Um erro de recepção (ex.: ICMP "porta inalcançável" no UDP, rede mudando) não fecha o socket; sem
                // rearmar, o canal pararia de ouvir o KbtCommand do driver para sempre. Rearma com um pequeno atraso.
                self.queue.asyncAfter(deadline: .now() + 0.2) { [weak self, weak conn] in
                    guard let self = self, let conn = conn, self.running, self.connections[c] === conn else { return }
                    self.receive(on: conn, channel: c)
                }
            }
        }
    }

    private func setState(_ c: Channel, _ s: SocketState) {
        guard status[c]?.state != s else { return }
        status[c]?.state = s
        switch s {
        case .failed(let why), .waiting(let why): status[c]?.noteError(why)
        case .ready: status[c]?.clearActiveError()
        default: break
        }
        handler?(.state(c, s))
    }

    static func describe(_ e: NWError) -> String {
        switch e {
        case .posix(let code):
            switch code {
            case .ENETUNREACH: return "rede inacessível (Wi-Fi desligado ou sem rota para o PC)"
            case .EHOSTUNREACH: return "PC inacessível nesta rede"
            case .ECONNREFUSED: return "porta recusada pelo PC (ICMP)"
            case .EPERM, .EACCES: return "permissão negada (Rede Local desativada para o StormVR?)"
            case .EADDRNOTAVAIL: return "POSIX 49: sem endereço de rede para chegar ao PC (Wi-Fi ou Acesso Pessoal desligado?)"
            case .ENETDOWN: return "POSIX 50: rede desativada (a interface até o PC caiu ou ainda não subiu)"
            default: return "POSIX \(code.rawValue): \(e.localizedDescription)"
            }
        case .dns(let code): return "DNS \(code): \(e.localizedDescription) — confira o IP ou a permissão de Rede Local"
        default: return e.localizedDescription
        }
    }

    // MARK: envio

    /// Pose da cabeça (`PcLink.handLoop`/`PoseSender.run`). `timeUs` deve ser o instante de CAPTURA da pose.
    /// Devolve o pacote montado (com o seq usado), para diagnóstico e testes.
    @discardableResult
    public func sendHead(quat: KbtQuat, pos: KbtVec3 = .zero, flags: UInt16 = 0, trackingMode: UInt8 = 0,
                         recenterCount: UInt32 = 0, timeUs: UInt64 = KbtClock.nowUs(), synthetic: Bool = false) -> KbtHeadPacket {
        queue.sync {
            let p = KbtHeadPacket(deviceId: config.deviceId, session: session, seq: headSeq, timeUs: timeUs, flags: flags,
                                  trackingMode: trackingMode, quat: quat, recenterCount: recenterCount, pos: pos)
            headSeq &+= 1
            send(.head, p.encode(), SentInfo(kind: "KbtHeadPacket", size: Kbt.Size.head, seq: p.seq, timeUs: timeUs, synthetic: synthetic, at: Date()))
            return p
        }
    }

    /// Mãos rastreadas (`PcLink.handLoop`): `left` = side[0], `right` = side[1].
    @discardableResult
    public func sendHands(flags: UInt16, left: KbtHandSide, right: KbtHandSide, timeUs: UInt64 = KbtClock.nowUs(),
                          synthetic: Bool = false) -> KbtHandPacket {
        queue.sync {
            let p = KbtHandPacket(deviceId: config.deviceId, session: session, seq: handSeq, timeUs: timeUs, flags: flags,
                                  left: left, right: right)
            handSeq &+= 1
            send(.hand, p.encode(), SentInfo(kind: "KbtHandPacket", size: Kbt.Size.hand, seq: p.seq, timeUs: timeUs, synthetic: synthetic, at: Date()))
            return p
        }
    }

    /// Controle (`ControllerSender.run`). O seq de 16 bits é atribuído aqui; com `position` o pacote vira `KbtPacketP`
    /// (54 B) e o flag `KBT_FLAG_POS` é ligado, como no Android.
    @discardableResult
    public func sendController(_ packet: KbtPacket, position: KbtVec3? = nil, left: Bool, synthetic: Bool = false) -> [UInt8] {
        queue.sync {
            let c: Channel = left ? .controllerLeft : .controllerRight
            var p = packet
            p.seq = controllerSeq[c, default: 0]
            controllerSeq[c] = p.seq &+ 1
            let bytes: [UInt8]
            let kind: String
            if let pos = position {
                p.flags |= Kbt.Flag.pos
                bytes = KbtPacketP(base: p, pos: pos).encode(); kind = "KbtPacketP"
            } else {
                bytes = p.encode(); kind = "KbtPacket"
            }
            send(c, bytes, SentInfo(kind: kind, size: bytes.count, seq: UInt32(p.seq), timeUs: nil, synthetic: synthetic, at: Date()))
            return bytes
        }
    }

    /// Chamado dentro da fila.
    private func send(_ c: Channel, _ bytes: [UInt8], _ info: SentInfo) {
        guard running, let conn = connections[c] else {
            let why = running ? "socket fechado (reabrindo)" : "link parado"
            status[c]?.noteSendError(why)
            handler?(.sendFailed(c, why))
            return
        }
        guard status[c]?.state == .ready else {
            let why = "socket não pronto: \(status[c]?.state.description ?? "?")"
            status[c]?.noteSendError(why)
            handler?(.sendFailed(c, why))
            return
        }
        conn.send(content: Data(bytes), completion: .contentProcessed { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                let why = Self.describe(error)
                self.status[c]?.noteSendError(why)
                self.handler?(.sendFailed(c, why))
            } else {
                self.status[c]?.noteSendSuccess(info, bytes: bytes.count)
                self.handler?(.sent(c, info))
            }
        })
    }
}
