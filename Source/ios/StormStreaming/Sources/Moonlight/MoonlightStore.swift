import Foundation

/// Preferências do Moonlight dentro do StormVR: porte de `MoonlightStore.java` (SharedPreferences "stormvr_moonlight").
/// - `hosts`: IPs separados por vírgula, na ordem de cadastro (mesma chave e formato do Android);
/// - `uid`: id do cliente, 16 dígitos hex;
/// - certificado fixado de cada PC: no Android `cert_<ip>` em Base64 nas preferências; aqui `cert_<ip>` (DER) no
///   Keychain, junto com a identidade do cliente.
/// Qualidade do vídeo, áudio, proporção e mouse: mesmas chaves e padrões do Android (w, h, fps, kbps, fill, localaudio,
/// mousemode).
public final class MoonlightStore {
    public static let suiteName = "stormvr_moonlight"

    private let defaults: UserDefaults
    public let secrets: SecretStore

    public init(defaults: UserDefaults? = UserDefaults(suiteName: MoonlightStore.suiteName),
                secrets: SecretStore = KeychainSecretStore()) {
        self.defaults = defaults ?? .standard
        self.secrets = secrets
    }

    public func hosts() -> [String] {
        (defaults.string(forKey: "hosts") ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Normaliza (sem espaços) e ignora duplicados, como `addHost`.
    @discardableResult
    public func addHost(_ ip: String) -> Bool {
        let h = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty, !h.contains(","), !h.contains(" "), Self.splitHostPort(h) != nil else { return false }
        var list = hosts()
        guard !list.contains(h) else { return false }
        list.append(h)
        defaults.set(list.joined(separator: ","), forKey: "hosts")
        return true
    }

    /// `removeHost`: tira da lista e apaga o certificado fixado.
    public func removeHost(_ ip: String) throws {
        defaults.set(hosts().filter { $0 != ip }.joined(separator: ","), forKey: "hosts")
        defaults.removeObject(forKey: "name_" + ip)
        try secrets.delete("cert_" + ip)
    }

    /// `uniqueId`: criado na primeira leitura (16 hex) e persistido.
    public func uniqueId() -> String {
        if let id = defaults.string(forKey: "uid"), id.count == 16 { return id }
        let bytes = (try? StormCrypto.random(8)) ?? (0..<8).map { _ in UInt8.random(in: 0...255) }
        let id = Hex.encode(bytes).lowercased()
        defaults.set(id, forKey: "uid")
        return id
    }

    public func saveCert(_ ip: String, der: [UInt8]) throws { try secrets.write("cert_" + ip, der) }
    public func cert(_ ip: String) -> [UInt8]? { try? secrets.read("cert_" + ip) }
    public func forgetCert(_ ip: String) throws { try secrets.delete("cert_" + ip) }
    /// Como no Android: "pareado" = existe certificado fixado para o IP. O estado real no servidor é conferido pelo
    /// `serverinfo` HTTPS (`PairStatus`).
    public func paired(_ ip: String) -> Bool { cert(ip) != nil }

    /// Nome do PC visto no último `serverinfo` (só exibição; o Android mostra apenas o IP na lista).
    public func lastKnownName(_ ip: String) -> String? { defaults.string(forKey: "name_" + ip) }
    public func setLastKnownName(_ ip: String, _ name: String) { defaults.set(name, forKey: "name_" + ip) }

    private var cachedIdentity: ClientIdentity?
    private let lock = NSLock()

    /// Identidade do cliente (criada uma vez e guardada no Keychain).
    public func identity() throws -> ClientIdentity {
        lock.lock(); defer { lock.unlock() }
        if let i = cachedIdentity { return i }
        let i = try ClientIdentity.loadOrCreate(store: secrets)
        cachedIdentity = i
        return i
    }

    /// O endereço cadastrado pode trazer a porta HTTP, como no Moonlight ("192.168.0.10:48989" ou "[fe80::1]:48989").
    /// Sem porta, 47989. O certificado fixado fica na chave do endereço inteiro: duas instâncias do Apollo no mesmo PC
    /// (portas diferentes) têm pareamentos separados.
    public static func splitHostPort(_ address: String) -> (host: String, port: Int)? {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return nil }
        if a.hasPrefix("[") {
            guard let close = a.firstIndex(of: "]") else { return nil }
            let host = String(a[a.index(after: a.startIndex)..<close])
            let rest = a[a.index(after: close)...]
            if rest.isEmpty { return (host, NvHTTPClient.defaultHTTPPort) }
            guard rest.hasPrefix(":"), let p = Int(rest.dropFirst()), (1...65535).contains(p) else { return nil }
            return (host, p)
        }
        let parts = a.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1: return (a, NvHTTPClient.defaultHTTPPort)
        case 2:
            guard !parts[0].isEmpty, let p = Int(parts[1]), (1...65535).contains(p) else { return nil }
            return (String(parts[0]), p)
        default: return (a, NvHTTPClient.defaultHTTPPort)          // IPv6 sem colchetes: sem porta
        }
    }

    // MARK: streaming (MoonlightStore.java: mesmas chaves e padrões)
    public var width: Int { int("w", 1920) }
    public var height: Int { int("h", 1080) }
    public var fps: Int { int("fps", 60) }
    public var bitrateKbps: Int { int("kbps", 20000) }
    public func setResolution(_ w: Int, _ h: Int) { defaults.set(w, forKey: "w"); defaults.set(h, forKey: "h") }
    public func setFps(_ f: Int) { defaults.set(f, forKey: "fps") }
    public func setBitrateKbps(_ k: Int) { defaults.set(k, forKey: "kbps") }
    /// false = mantém a proporção (barras pretas); true = preenche a tela.
    public var fill: Bool { get { bool("fill", false) } set { defaults.set(newValue, forKey: "fill") } }
    /// Áudio também no PC (padrão: sim).
    public var localAudio: Bool { get { bool("localaudio", true) } set { defaults.set(newValue, forKey: "localaudio") } }
    /// 0 = absoluto, 1 = touchpad, 2 = toque nativo.
    public var mouseMode: Int { get { min(max(int("mousemode", 0), 0), 2) } set { defaults.set(newValue, forKey: "mousemode") } }

    /// Gamepad → Xbox 360 no PC durante a transmissão (`padtopc`, padrão ligado; Start 2x alterna).
    public var padToPc: Bool { get { bool("padtopc", true) } set { defaults.set(newValue, forKey: "padtopc") } }

    /// Telona da Sala VR: "mesmo modo nos dois" (`ptrsame`, padrão true) e modo de cada controle (`ptrmode0/1`: 0 mouse, 1 toque).
    public var ptrSame: Bool { get { bool("ptrsame", true) } set { defaults.set(newValue, forKey: "ptrsame") } }
    public func ptrMode(_ k: Int) -> Int { min(max(int("ptrmode\(k == 0 ? 0 : 1)", 0), 0), 1) }
    public func setPtrMode(_ k: Int, _ m: Int) { defaults.set(m, forKey: "ptrmode\(k == 0 ? 0 : 1)") }

    /// TV da Sala VR: app aberto no PC pela peça "Moonlight" da telona (`tvapp`, padrão "Desktop") e se pergunta qual app
    /// abrir quando há mais de um (`askapp`, padrão sim) — `MoonlightStore.java`.
    public var tvApp: String { get { defaults.string(forKey: "tvapp") ?? "Desktop" } set { defaults.set(newValue, forKey: "tvapp") } }
    public var askApp: Bool { get { bool("askapp", true) } set { defaults.set(newValue, forKey: "askapp") } }
    /// Primeiro PC pareado (`hosts().firstOrNull { paired(it) }`), o que a TV da Sala VR usa.
    public func firstPairedHost() -> String? { hosts().first { paired($0) } }
    /// Todos os PCs pareados, na ordem da lista. A Sala usa para perguntar em qual conectar quando há mais de um
    /// (divergência aprovada: o Android abre sempre o primeiro, sem avisar).
    public func pairedHosts() -> [String] { hosts().filter { paired($0) } }

    private func int(_ k: String, _ def: Int) -> Int { defaults.object(forKey: k) == nil ? def : defaults.integer(forKey: k) }
    private func bool(_ k: String, _ def: Bool) -> Bool { defaults.object(forKey: k) == nil ? def : defaults.bool(forKey: k) }

    public func client(for address: String, transport: NvTransport = NWHTTPTransport()) throws -> NvHTTPClient {
        guard let hp = Self.splitHostPort(address) else { throw NvHTTPError.unreachable("endereço inválido: \(address)") }
        return NvHTTPClient(host: hp.host, httpPort: hp.port, uniqueId: uniqueId(), identity: try identity(),
                            pinnedServerCertDER: cert(address), transport: transport)
    }
}
