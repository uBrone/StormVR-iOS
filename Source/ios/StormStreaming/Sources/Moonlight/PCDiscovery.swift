import Foundation
import Network

/// Busca automática de PCs com Apollo/Sunshine na rede local.
///
/// O Apollo 0.4.6 anuncia `_nvstream._tcp` por mDNS (`src/platform/windows/publish.cpp`, `DnsServiceRegister`), com SRV
/// na porta HTTP 47989 e registro A com o IPv4 do PC. Confirmado no PC de teste com uma consulta mDNS crua. O Moonlight
/// Android procura o mesmo serviço (`MdnsDiscoveryAgent`, `_nvstream._tcp.local.`).
///
/// No iOS isso usa `NWBrowser` com Bonjour, que passa pelo mDNSResponder do sistema. Exige `NSBonjourServices` com
/// `_nvstream._tcp` e `NSLocalNetworkUsageDescription` no Info.plist. Não usa sockets multicast próprios, então não
/// precisa do entitlement `com.apple.developer.networking.multicast` (e funciona com assinatura gratuita).
///
/// Para obter o IP, abre uma conexão TCP curta para o serviço (porta 47989 do próprio Apollo, que só responde HTTP
/// quando recebe uma requisição) e lê o endereço remoto resolvido. Nada é enviado.
public final class PCDiscovery {
    public struct Found: Equatable, Identifiable {
        public let serviceName: String
        public var ipv4: String?
        /// Porta HTTP anunciada no SRV (47989 no Apollo padrão).
        public var port: Int?
        public var id: String { serviceName }

        public init(serviceName: String, ipv4: String?, port: Int? = nil) {
            self.serviceName = serviceName; self.ipv4 = ipv4; self.port = port
        }

        /// Endereço para cadastrar: só o IP na porta padrão; "IP:porta" se o servidor usa outra porta.
        public var address: String? {
            guard let ip = ipv4 else { return nil }
            guard let p = port, p != NvHTTPClient.defaultHTTPPort else { return ip }
            return "\(ip):\(p)"
        }
    }

    public static let serviceType = "_nvstream._tcp"

    /// Chamado na fila principal com a lista atual (ordenada pelo nome).
    public var onChange: (([Found]) -> Void)?
    /// Chamado na fila principal quando a busca falha (ex.: permissão de Rede Local negada).
    public var onError: ((String) -> Void)?

    private let queue = DispatchQueue(label: "StormVR-PCDiscovery")
    private var browser: NWBrowser?
    private var found: [String: Found] = [:]
    private var resolvers: [String: NWConnection] = [:]

    public init() {}

    deinit { stopOnQueue() }

    public func start() {
        queue.async { [weak self] in
            guard let self = self, self.browser == nil else { return }
            let params = NWParameters()
            params.includePeerToPeer = false
            let b = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: params)
            b.stateUpdateHandler = { [weak self] st in
                if case .failed(let e) = st { self?.report(Self.describe(e)) }
                if case .waiting(let e) = st { self?.report(Self.describe(e)) }
            }
            b.browseResultsChangedHandler = { [weak self] results, _ in self?.update(results) }
            self.browser = b
            b.start(queue: self.queue)
        }
    }

    public func stop() { queue.async { [weak self] in self?.stopOnQueue() } }

    private func stopOnQueue() {
        browser?.cancel(); browser = nil
        resolvers.values.forEach { $0.cancel() }; resolvers = [:]
        found = [:]
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var names = Set<String>()
        for r in results {
            guard case let .service(name, _, _, _) = r.endpoint else { continue }
            names.insert(name)
            if found[name] == nil {
                found[name] = Found(serviceName: name, ipv4: nil)
                resolve(name, r.endpoint)
            }
        }
        for gone in Set(found.keys).subtracting(names) {
            found[gone] = nil
            resolvers[gone]?.cancel(); resolvers[gone] = nil
        }
        publish()
    }

    private func resolve(_ name: String, _ endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 5
        let params = NWParameters(tls: nil, tcp: tcp)
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let c = NWConnection(to: endpoint, using: params)
        resolvers[name] = c
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self = self, let c = c else { return }
            switch st {
            case .ready:
                let remote = c.currentPath?.remoteEndpoint
                c.cancel()
                self.resolvers[name] = nil
                if var f = self.found[name] {
                    f.ipv4 = remote.flatMap(Self.ipv4)
                    if case let .hostPort(_, port)? = remote { f.port = Int(port.rawValue) }
                    self.found[name] = f
                    self.publish()
                }
            case .failed, .waiting:
                c.cancel()
                self.resolvers[name] = nil
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func publish() {
        let list = Self.sorted(Array(found.values))
        DispatchQueue.main.async { [weak self] in self?.onChange?(list) }
    }

    private func report(_ why: String) {
        DispatchQueue.main.async { [weak self] in self?.onError?(why) }
    }

    // MARK: partes puras (testadas)

    public static func sorted(_ l: [Found]) -> [Found] {
        l.sorted { $0.serviceName.localizedCaseInsensitiveCompare($1.serviceName) == .orderedAscending }
    }

    /// IPv4 em texto a partir do endpoint resolvido (aceita IPv4 mapeado em IPv6). Outros tipos: nil.
    public static func ipv4(_ e: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = e else { return nil }
        switch host {
        case .ipv4(let a):
            return a.rawValue.map { String($0) }.joined(separator: ".")
        case .ipv6(let a):
            let b = [UInt8](a.rawValue)
            guard b.count == 16, b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xFF, b[11] == 0xFF else { return nil }
            return b[12...].map { String($0) }.joined(separator: ".")
        default:
            return nil
        }
    }

    static func describe(_ e: NWError) -> String {
        if case .dns(let code) = e, code == -65570 /* kDNSServiceErr_PolicyDenied */ {
            return "Busca bloqueada: ative Ajustes > Privacidade e Segurança > Rede Local > StormVR."
        }
        return "Busca automática indisponível: \(e.localizedDescription)"
    }
}
