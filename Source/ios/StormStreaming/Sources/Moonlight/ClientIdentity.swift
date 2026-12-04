import Foundation
import Security

/// Armazenamento de segredos. O app usa o Keychain; os testes podem usar `InMemorySecretStore`.
public protocol SecretStore: AnyObject {
    func read(_ account: String) throws -> [UInt8]?
    func write(_ account: String, _ value: [UInt8]) throws
    func delete(_ account: String) throws
}

public struct KeychainError: Error, CustomStringConvertible, Equatable {
    public let status: OSStatus
    public let operation: String
    public var description: String {
        let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
        return "Keychain (\(operation)): \(msg) [\(status)]"
    }
}

/// Itens `kSecClassGenericPassword` do próprio app, acessíveis só neste aparelho e após o primeiro desbloqueio
/// (não vão para backups nem para outros aparelhos).
public final class KeychainSecretStore: SecretStore {
    public let service: String

    public init(service: String = "io.github.stormvr.moonlight") { self.service = service }

    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read(_ account: String) throws -> [UInt8]? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess, let d = out as? Data else { throw KeychainError(status: st, operation: "ler \(account)") }
        return [UInt8](d)
    }

    public func write(_ account: String, _ value: [UInt8]) throws {
        let data = Data(value)
        let upd: [String: Any] = [kSecValueData as String: data,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var st = SecItemUpdate(base(account) as CFDictionary, upd as CFDictionary)
        if st == errSecItemNotFound {
            var add = base(account)
            add.merge(upd) { $1 }
            st = SecItemAdd(add as CFDictionary, nil)
        }
        guard st == errSecSuccess else { throw KeychainError(status: st, operation: "gravar \(account)") }
    }

    public func delete(_ account: String) throws {
        let st = SecItemDelete(base(account) as CFDictionary)
        guard st == errSecSuccess || st == errSecItemNotFound else { throw KeychainError(status: st, operation: "apagar \(account)") }
    }
}

/// Só para testes automatizados (identificado como tal): não persiste nada.
public final class InMemorySecretStore: SecretStore {
    private var items: [String: [UInt8]] = [:]
    private let lock = NSLock()
    public init() {}
    public func read(_ account: String) throws -> [UInt8]? { lock.lock(); defer { lock.unlock() }; return items[account] }
    public func write(_ account: String, _ value: [UInt8]) throws { lock.lock(); items[account] = value; lock.unlock() }
    public func delete(_ account: String) throws { lock.lock(); items[account] = nil; lock.unlock() }
}

/// Identidade do cliente GameStream (porte de `AndroidCryptoProvider`): certificado PEM + chave PKCS#8, criados uma
/// vez e reutilizados para sempre (o servidor reconhece o cliente pareado por este certificado).
/// No Android ficam em `client.crt`/`client.key` no armazenamento interno; aqui, no Keychain.
public final class ClientIdentity {
    public static let certAccount = "client.crt"
    public static let keyAccount = "client.key"

    public let certPEM: [UInt8]
    let keyDER: [UInt8]
    private var cachedIdentity: SecIdentity?
    private let lock = NSLock()

    init(certPEM: [UInt8], keyDER: [UInt8]) { self.certPEM = certPEM; self.keyDER = keyDER }

    /// Mesma lógica de `getClientCertificate`: carrega; se faltar ou estiver corrompido, gera um novo e grava.
    public static func loadOrCreate(store: SecretStore) throws -> ClientIdentity {
        if let c = try store.read(certAccount), let k = try store.read(keyAccount) {
            let id = ClientIdentity(certPEM: c, keyDER: k)
            if (try? id.certificateDER()) != nil, (try? StormCrypto.signSHA256(keyDER: k, [0])) != nil { return id }
        }
        let (c, k) = try StormCrypto.generateClientIdentity()
        try store.write(certAccount, c)
        try store.write(keyAccount, k)
        return ClientIdentity(certPEM: c, keyDER: k)
    }

    /// Só para testes: identidade fixa a partir de material de teste conhecido.
    public static func testIdentity(certPEM: [UInt8], keyDER: [UInt8]) -> ClientIdentity { ClientIdentity(certPEM: certPEM, keyDER: keyDER) }

    public func certificateDER() throws -> [UInt8] { try StormCrypto.certificateDER(certPEM) }

    /// `cert.getSignature()` usado no hash do desafio.
    public func certificateSignature() throws -> [UInt8] { try StormCrypto.certificateSignature(certPEM) }

    public func sign(_ data: [UInt8]) throws -> [UInt8] { try StormCrypto.signSHA256(keyDER: keyDER, data) }

    /// SecIdentity para o TLS com certificado de cliente (PKCS#12 efêmero em memória -> SecPKCS12Import).
    public func secIdentity() throws -> SecIdentity {
        lock.lock(); defer { lock.unlock() }
        if let i = cachedIdentity { return i }
        let password = Hex.encode(try StormCrypto.random(16))
        let p12 = try StormCrypto.pkcs12(cert: certPEM, keyDER: keyDER, password: password)
        var items: CFArray?
        let st = SecPKCS12Import(Data(p12) as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        guard st == errSecSuccess, let arr = items as? [[String: Any]], let first = arr.first,
              let ref = first[kSecImportItemIdentity as String] else {
            throw KeychainError(status: st, operation: "importar identidade PKCS#12")
        }
        let identity = ref as! SecIdentity      // swiftlint:disable:this force_cast — tipo CF garantido pelo SecPKCS12Import
        cachedIdentity = identity
        return identity
    }
}
