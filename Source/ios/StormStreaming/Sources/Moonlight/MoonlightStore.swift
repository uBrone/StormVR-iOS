import Foundation

/// Preferências do Moonlight dentro do StormVR: porte de `MoonlightStore.java` (SharedPreferences "stormvr_moonlight").
/// - `hosts`: IPs separados por vírgula, na ordem de cadastro (mesma chave e formato do Android);
/// - `uid`: id do cliente, 16 dígitos hex;
/// - certificado fixado de cada PC: no Android `cert_<ip>` em Base64 nas preferências; aqui `cert_<ip>` (DER) no
///   Keychain, junto com a identidade do cliente.
/// As chaves de qualidade do vídeo (w, h, fps, kbps, ...) entram com o streaming (Fase 6).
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
        guard !h.isEmpty, !h.contains(","), !h.contains(" ") else { return false }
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

    public func client(for ip: String, transport: NvTransport = NWHTTPTransport()) throws -> NvHTTPClient {
        NvHTTPClient(host: ip, uniqueId: uniqueId(), identity: try identity(), pinnedServerCertDER: cert(ip), transport: transport)
    }
}
