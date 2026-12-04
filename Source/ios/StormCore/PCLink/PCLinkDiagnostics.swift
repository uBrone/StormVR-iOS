import Foundation

/// Pacotes SINTÉTICOS de diagnóstico. Não são rastreamento: a pose é fixa (identidade, origem) e as mãos vão
/// sem `KBT_HS_TRACKED`, para que o driver registre o recebimento sem inventar mãos no SteamVR.
///
/// O que o driver original faz com cada um (sem modificação):
/// - cabeça: registra "Pose da cabeca: recebendo de <IP>" (driver.cpp:1831) e o HMD aparece olhando para a frente;
/// - mãos: registra "Maos rastreadas: recebendo de <IP>" (driver.cpp:1957); sem TRACKED nenhuma mão é desenhada;
/// - controle: ocupa uma mão como "celular" (driver.cpp:1599) e RESPONDE com `KbtCommand SET_MODE` para a porta de
///   origem (driver.cpp:1676-1681). Essa resposta é a única confirmação de recebimento que o protocolo oferece.
public enum PCLinkDiagnostics {
    /// Níveis de evidência, do mais fraco ao mais forte. O app nunca pula etapas.
    public enum Evidence: Int, Comparable, CaseIterable, CustomStringConvertible {
        case none = 0
        case socketReady
        case packetSent
        case responseReceived
        case driverConfirmed
        /// Só o usuário pode atestar (olhando o SteamVR/log do driver); o app não marca sozinho.
        case physicallyValidated

        public static func < (a: Evidence, b: Evidence) -> Bool { a.rawValue < b.rawValue }

        public var description: String {
            switch self {
            case .none: return "nada ainda"
            case .socketReady: return "socket preparado"
            case .packetSent: return "pacote enviado (UDP não confirma entrega)"
            case .responseReceived: return "resposta recebida"
            case .driverConfirmed: return "recebimento confirmado pelo driver (KbtCommand)"
            case .physicallyValidated: return "validado no SteamVR (confirmado por você)"
            }
        }
    }

    /// Avalia a evidência de um canal a partir do estado real do link.
    public static func evidence(_ s: PCLink.ChannelStatus) -> Evidence {
        if s.validCommands > 0 { return .driverConfirmed }
        if s.received > 0 { return .responseReceived }
        if s.sent > 0 { return .packetSent }
        if s.state.isReady { return .socketReady }
        return .none
    }

    /// Rajada padrão: 3 s a 60 Hz. O driver considera a cabeça viva por `head_hold` (5 s) e liga um controle após
    /// pacotes contínuos; 180 pacotes bastam para os registros do driver sem ocupar o SteamVR por muito tempo.
    public static let burstCount = 180
    public static let burstIntervalMs = 16

    /// Controle sintético: centro do analógico, sem botões, rssi/gyro zerados (celular), `KBT_FLAG_CALIBRATED`
    /// e, na porta esquerda, `KBT_FLAG_HAND_LEFT` (ControllerSender.kt:65-77).
    public static func controllerPacket(left: Bool, uptimeMs: UInt32) -> KbtPacket {
        KbtPacket(buttons: 0, joyX: 2048, joyY: 2048, rpy: .zero, gyro: .zero, uptimeMs: uptimeMs, rssi: 0,
                  flags: Kbt.Flag.calibrated | (left ? Kbt.Flag.handLeft : 0))
    }

    /// Mãos sintéticas: nenhum lado rastreado, sem F_POS/F_PINCH.
    public static let emptyHand = KbtHandSide()

    /// Uma linha de log para cópia/análise (sem dados sensíveis: só IP do PC, portas e campos do pacote).
    public static func logLine(_ channel: PCLink.Channel, _ event: PCLink.Event, port: UInt16) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withTime, .withFractionalSeconds, .withColonSeparatorInTime]
        switch event {
        case .state(_, let s):
            return "\(f.string(from: Date())) \(channel) :\(port) estado: \(s)"
        case .sent(_, let i):
            let t = i.timeUs.map { " timeUs=\($0)" } ?? ""
            return "\(f.string(from: i.at)) \(channel) :\(port) ENVIADO \(i.kind) \(i.size)B seq=\(i.seq)\(t)\(i.synthetic ? " [SINTÉTICO]" : "")"
        case .sendFailed(_, let why):
            return "\(f.string(from: Date())) \(channel) :\(port) ERRO de envio: \(why)"
        case .received(_, let r):
            let hex = r.bytes.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ")
            if let c = r.command { return "\(f.string(from: r.at)) \(channel) :\(port) RECEBIDO do driver: KbtCommand \(c.summary) [\(hex)]" }
            return "\(f.string(from: r.at)) \(channel) :\(port) RECEBIDO \(r.bytes.count)B inválido (\(r.invalidReason ?? "?")) [\(hex)]"
        }
    }
}

/// Contratos para as fases seguintes: quem produz pose real (ARKit/CoreMotion na Fase 4, mãos na Fase 5,
/// controles na Fase 8) entrega amostras; o `PCLink` só serializa e envia. Nenhuma implementação nesta fase.
public struct HeadPoseSample: Equatable {
    public var quat: KbtQuat              // eixos SteamVR
    public var pos: KbtVec3
    public var flags: UInt16              // KBT_HEAD_F_POS / KBT_HEAD_F_EXTRA
    public var trackingMode: UInt8        // 1 = 6DoF
    public var recenterCount: UInt32
    public var captureTimeUs: UInt64      // instante da captura (KbtClock)
    public init(quat: KbtQuat, pos: KbtVec3, flags: UInt16, trackingMode: UInt8, recenterCount: UInt32, captureTimeUs: UInt64) {
        self.quat = quat; self.pos = pos; self.flags = flags; self.trackingMode = trackingMode
        self.recenterCount = recenterCount; self.captureTimeUs = captureTimeUs
    }
}

public protocol HeadPoseProvider: AnyObject {
    /// Bloqueia até a próxima pose ou até `timeout` (o Android espera até 25 ms, PcLink.kt:85-89).
    func nextHeadPose(timeout: TimeInterval) -> HeadPoseSample?
}

public struct HandsSample: Equatable {
    public var flags: UInt16              // KBT_HAND_F_*
    public var left: KbtHandSide
    public var right: KbtHandSide
    public var timeUs: UInt64
    public init(flags: UInt16, left: KbtHandSide, right: KbtHandSide, timeUs: UInt64) {
        self.flags = flags; self.left = left; self.right = right; self.timeUs = timeUs
    }
}

public protocol HandsProvider: AnyObject {
    func latestHands() -> HandsSample?
}

extension PCLink {
    @discardableResult
    public func send(_ s: HeadPoseSample) -> KbtHeadPacket {
        sendHead(quat: s.quat, pos: s.pos, flags: s.flags, trackingMode: s.trackingMode, recenterCount: s.recenterCount, timeUs: s.captureTimeUs)
    }

    @discardableResult
    public func send(_ s: HandsSample) -> KbtHandPacket {
        sendHands(flags: s.flags, left: s.left, right: s.right, timeUs: s.timeUs)
    }
}
