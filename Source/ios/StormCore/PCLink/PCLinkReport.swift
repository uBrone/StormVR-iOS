import Foundation
import Network

// Peças testáveis do relatório do "Teste de conexão SteamVR" (revisão da Fase 3):
// - classificação da rede, distinguindo o Acesso Pessoal (USB/Wi-Fi) de "só dados móveis";
// - registro agrupado: erros repetidos viram uma linha com contagem e horários do primeiro e do último;
// - histórico limitado das sessões anteriores, para o relatório copiado.

extension PCLinkDiagnostics {
    /// Tipo de interface de um caminho de rede. No iPhone, o Acesso Pessoal aparece como interface `bridgeNNN`
    /// (clientes por USB ou Wi-Fi) e o `NWInterface.type` dela não é `.wifi` nem `.cellular`. Antes da revisão, o app
    /// via só o celular (dados móveis) e dizia "só dados móveis" mesmo com o PC ligado pelo cabo.
    public enum InterfaceKind: Equatable, CustomStringConvertible {
        case wifi
        case personalHotspot(String)
        case wired
        case cellular
        case loopback
        case other(String)

        public init(type: NWInterface.InterfaceType, name: String) {
            let n = name.lowercased()
            if n.hasPrefix("bridge") { self = .personalHotspot(name); return }
            switch type {
            case .wifi: self = .wifi
            case .wiredEthernet: self = .wired
            case .cellular: self = .cellular
            case .loopback: self = .loopback
            default: self = .other(name)
            }
        }

        public var description: String {
            switch self {
            case .wifi: return "Wi-Fi"
            case .personalHotspot(let n): return "Acesso Pessoal (\(n))"
            case .wired: return "rede cabeada"
            case .cellular: return "dados móveis"
            case .loopback: return "loopback"
            case .other(let n): return "interface \(n)"
            }
        }

        var isHotspot: Bool { if case .personalHotspot = self { return true } else { return false } }
    }

    /// Resumo da rede do aparelho a partir das interfaces disponíveis (de `NWPath.availableInterfaces`) e das rotas
    /// reais dos canais até o PC (`NWConnection.currentPath`). No aparelho (R1), o `NWPathMonitor` não lista a
    /// interface `bridge100` do Acesso Pessoal; só a rota do socket a mostra. Por isso as rotas dos canais também contam.
    public static func networkSummary(satisfied: Bool, interfaces: [InterfaceKind],
                                      channelRoutes: [InterfaceKind] = []) -> String {
        let hotspot = interfaces.contains { $0.isHotspot } || channelRoutes.contains { $0.isHotspot }
        let wifi = interfaces.contains(.wifi)
        let wired = interfaces.contains(.wired)
        let cell = interfaces.contains(.cellular)
        var parts: [String] = []
        if wifi { parts.append("Wi-Fi conectado") }
        if hotspot { parts.append("Acesso Pessoal com cliente (PC pelo cabo USB ou pelo Wi-Fi do celular)") }
        if wired { parts.append("rede cabeada") }
        if !parts.isEmpty {
            if cell { parts.append("dados móveis") }
            return parts.joined(separator: " + ")
        }
        if !satisfied { return "sem rede" }
        if cell { return "só dados móveis (o PC precisa estar na mesma rede Wi-Fi ou ligado pelo Acesso Pessoal)" }
        return "conectado"
    }

    /// Faixa padrão do Acesso Pessoal do iPhone (172.20.10.0/28): o PC recebe 172.20.10.2…14 e o celular é .1.
    public static func isPersonalHotspotAddress(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { UInt8($0) }
        guard p.count == 4, ip.split(separator: ".").count == 4 else { return false }
        return p[0] == 172 && p[1] == 20 && p[2] == 10 && p[3] < 16
    }
}

/// Registro com agrupamento: uma linha repetida em sequência (mesma mensagem) não vira centenas de linhas,
/// mas uma só com `×N`, o horário da primeira e o da última. Limitado a `capacity` entradas (as mais antigas saem).
public struct PCLinkLog: Equatable {
    public struct Entry: Equatable {
        public let message: String
        public let first: Date
        public var last: Date
        public var count: Int
    }

    public private(set) var entries: [Entry] = []
    /// Linhas descartadas pelo limite (o relatório diz quantas).
    public private(set) var dropped = 0
    public let capacity: Int

    public init(capacity: Int = 400) { self.capacity = max(1, capacity) }

    public mutating func append(_ message: String, at: Date = Date()) {
        if var e = entries.last, e.message == message {
            e.count += 1
            e.last = at
            entries[entries.count - 1] = e
            return
        }
        entries.append(Entry(message: message, first: at, last: at, count: 1))
        if entries.count > capacity {
            dropped += entries.count - capacity
            entries.removeFirst(entries.count - capacity)
        }
    }

    public mutating func removeAll() { entries = []; dropped = 0 }

    public var isEmpty: Bool { entries.isEmpty }

    public static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: d)
    }

    public static func render(_ e: Entry) -> String {
        if e.count == 1 { return "\(time(e.first)) \(e.message)" }
        return "\(time(e.first))–\(time(e.last)) \(e.message) (×\(e.count))"
    }

    public var lines: [String] {
        (dropped > 0 ? ["(\(dropped) linhas antigas descartadas)"] : []) + entries.map(Self.render)
    }
}

/// Resumo de uma sessão do teste, guardado para o relatório das próximas. Só dados não sensíveis: IP do PC, portas,
/// contadores e as últimas linhas do registro agrupado (que já não têm segredos).
public struct PCLinkSessionRecord: Codable, Equatable {
    public var started: Date
    public var ended: Date
    public var reason: String
    public var summary: [String]
    public var tail: [String]

    public init(started: Date, ended: Date, reason: String, summary: [String], tail: [String]) {
        self.started = started; self.ended = ended; self.reason = reason; self.summary = summary; self.tail = tail
    }
}

/// Histórico limitado (FIFO) das sessões anteriores, persistido em `UserDefaults`.
public struct PCLinkSessionHistory {
    public static let maxSessions = 5
    public static let maxTailLines = 40
    static let key = "pclink.sessionHistory.v1"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var records: [PCLinkSessionRecord] {
        guard let d = defaults.data(forKey: Self.key),
              let r = try? JSONDecoder().decode([PCLinkSessionRecord].self, from: d) else { return [] }
        return r
    }

    /// Mais recente por último; mantém no máximo `maxSessions`, cada uma com até `maxTailLines` linhas.
    public static func appending(_ r: PCLinkSessionRecord, to list: [PCLinkSessionRecord]) -> [PCLinkSessionRecord] {
        var rec = r
        if rec.tail.count > maxTailLines { rec.tail = Array(rec.tail.suffix(maxTailLines)) }
        return Array((list + [rec]).suffix(maxSessions))
    }

    public func add(_ r: PCLinkSessionRecord) {
        let list = Self.appending(r, to: records)
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: Self.key) }
    }

    public func clear() { defaults.removeObject(forKey: Self.key) }

    /// Bloco de texto para o relatório: as sessões anteriores, da mais recente para a mais antiga.
    public static func reportLines(_ list: [PCLinkSessionRecord]) -> [String] {
        guard !list.isEmpty else { return ["(nenhuma sessão anterior registrada)"] }
        var out: [String] = []
        for (i, r) in list.reversed().enumerated() {
            out.append("· Sessão anterior \(i + 1): \(PCLinkLog.time(r.started)) → \(PCLinkLog.time(r.ended)) (\(r.reason))")
            out.append(contentsOf: r.summary.map { "   " + $0 })
            if !r.tail.isEmpty {
                out.append("   últimas \(r.tail.count) linhas do registro:")
                out.append(contentsOf: r.tail.map { "     " + $0 })
            }
        }
        return out
    }
}

extension PCLinkDiagnostics {
    /// Mensagem de log sem o horário (o horário fica com o `PCLinkLog`, que agrupa mensagens iguais).
    public static func logMessage(_ channel: PCLink.Channel, _ event: PCLink.Event, port: UInt16) -> (at: Date, text: String) {
        switch event {
        case .state(_, let s):
            return (Date(), "\(channel) :\(port) estado: \(s)")
        case .sent(_, let i):
            let t = i.timeUs.map { " timeUs=\($0)" } ?? ""
            return (i.at, "\(channel) :\(port) ENVIADO \(i.kind) \(i.size)B seq=\(i.seq)\(t)\(i.synthetic ? " [SINTÉTICO]" : "")")
        case .sendFailed(_, let why):
            return (Date(), "\(channel) :\(port) ERRO de envio: \(why)")
        case .received(_, let r):
            let hex = r.bytes.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ")
            if let c = r.command { return (r.at, "\(channel) :\(port) RECEBIDO do driver: KbtCommand \(c.summary) [\(hex)]") }
            return (r.at, "\(channel) :\(port) RECEBIDO \(r.bytes.count)B inválido (\(r.invalidReason ?? "?")) [\(hex)]")
        }
    }

    /// Linha de status de um canal para o relatório (erro em vigor separado do último erro já resolvido).
    public static func statusLines(_ c: PCLink.Channel, _ s: PCLink.ChannelStatus, evidence: Evidence, declared: Bool) -> [String] {
        var out = ["\(c): estado=\(s.stateDescription) rota=\(s.route?.description ?? "?") enviados=\(s.sent) (\(s.bytesSent) B) erros=\(s.sendErrors) recebidos=\(s.received) comandos=\(s.validCommands) evidência=\(evidence)\(declared ? " (declarado pelo usuário)" : "")"]
        if let e = s.activeError {
            out.append("   erro EM VIGOR: \(e)" + (s.lastErrorAt.map { " (desde \(PCLinkLog.time($0)))" } ?? ""))
        } else if let e = s.lastError {
            let when = s.lastErrorAt.map { " às \(PCLinkLog.time($0))" } ?? ""
            let rec = s.recoveredAt.map { ", recuperado às \(PCLinkLog.time($0))" } ?? ""
            out.append("   último erro (já resolvido)\(when)\(rec): \(e)")
        }
        return out
    }
}
