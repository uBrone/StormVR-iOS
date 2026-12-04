import Foundation
import StormNative

/// Wrapper Swift das primitivas de `StormCrypto.c` (OpenSSL 3.5.10). Nada aqui registra material sensível.
public enum StormCrypto {
    public struct Failure: Error, CustomStringConvertible {
        public let operation: String
        public var description: String { "falha criptográfica em \(operation)" }
    }

    public enum Hash: Int32 {
        case sha1 = 1
        case sha256 = 256
        public var length: Int { self == .sha1 ? 20 : 32 }
    }

    private static func out(_ op: String, cap: Int, _ body: (UnsafeMutablePointer<UInt8>, Int, UnsafeMutablePointer<Int>) -> Int32) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: cap)
        var n = 0
        let ok = buf.withUnsafeMutableBufferPointer { b in body(b.baseAddress!, cap, &n) }
        guard ok == 1, n <= cap else { throw Failure(operation: op) }
        return Array(buf.prefix(n))
    }

    /// RSA-2048 + certificado X.509 autoassinado igual ao do AndroidCryptoProvider.
    /// Devolve o certificado em PEM (quebras "\n") e a chave privada PKCS#8 DER.
    public static func generateClientIdentity() throws -> (certPEM: [UInt8], keyDER: [UInt8]) {
        var cert = [UInt8](repeating: 0, count: 8192), key = [UInt8](repeating: 0, count: 8192)
        var cl = 0, kl = 0
        let ok = cert.withUnsafeMutableBufferPointer { c in
            key.withUnsafeMutableBufferPointer { k in
                storm_crypto_generate_client_identity(c.baseAddress!, 8192, &cl, k.baseAddress!, 8192, &kl)
            }
        }
        defer { key.withUnsafeMutableBufferPointer { p in for i in p.indices { p[i] = 0 } } }
        guard ok == 1 else { throw Failure(operation: "gerar identidade do cliente") }
        return (Array(cert.prefix(cl)), Array(key.prefix(kl)))
    }

    public static func pkcs12(cert: [UInt8], keyDER: [UInt8], password: String) throws -> [UInt8] {
        try out("PKCS#12", cap: 16384) { o, cap, n in
            cert.withUnsafeBufferPointer { c in
                keyDER.withUnsafeBufferPointer { k in
                    storm_crypto_make_pkcs12(c.baseAddress, c.count, k.baseAddress, k.count, password, o, cap, n)
                }
            }
        }
    }

    public static func certificateDER(_ cert: [UInt8]) throws -> [UInt8] {
        try out("certificado (DER)", cap: 16384) { o, cap, n in
            cert.withUnsafeBufferPointer { storm_crypto_cert_to_der($0.baseAddress, $0.count, o, cap, n) }
        }
    }

    /// `X509Certificate.getSignature()`.
    public static func certificateSignature(_ cert: [UInt8]) throws -> [UInt8] {
        try out("assinatura do certificado", cap: 4096) { o, cap, n in
            cert.withUnsafeBufferPointer { storm_crypto_cert_signature($0.baseAddress, $0.count, o, cap, n) }
        }
    }

    public static func digest(_ h: Hash, _ data: [UInt8]) throws -> [UInt8] {
        try out("hash", cap: 64) { o, cap, n in
            data.withUnsafeBufferPointer { storm_crypto_digest(h.rawValue, $0.baseAddress, $0.count, o, cap, n) }
        }
    }

    /// `performBlockCipher`: completa com zeros até múltiplo de 16 e cifra/decifra bloco a bloco (ECB, sem padding).
    public static func aes128ECB(encrypt: Bool, key: [UInt8], _ input: [UInt8]) throws -> [UInt8] {
        guard key.count == 16 else { throw Failure(operation: "AES (chave de \(key.count) B)") }
        let rounded = (input.count + 15) & ~15
        guard rounded > 0 else { return [] }
        var padded = input; padded.append(contentsOf: repeatElement(0, count: rounded - input.count))
        var output = [UInt8](repeating: 0, count: rounded)
        let ok = key.withUnsafeBufferPointer { k in
            padded.withUnsafeBufferPointer { i in
                output.withUnsafeMutableBufferPointer { o in
                    storm_crypto_aes128_ecb(encrypt ? 1 : 0, k.baseAddress, i.baseAddress, rounded, o.baseAddress)
                }
            }
        }
        guard ok == 1 else { throw Failure(operation: "AES-128-ECB") }
        return output
    }

    public static func signSHA256(keyDER: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try out("assinatura SHA-256", cap: 1024) { o, cap, n in
            keyDER.withUnsafeBufferPointer { k in
                data.withUnsafeBufferPointer { d in storm_crypto_sign_sha256(k.baseAddress, k.count, d.baseAddress, d.count, o, cap, n) }
            }
        }
    }

    /// true = assinatura válida para a chave pública do certificado.
    public static func verifySHA256(cert: [UInt8], data: [UInt8], signature: [UInt8]) throws -> Bool {
        let r = cert.withUnsafeBufferPointer { c in
            data.withUnsafeBufferPointer { d in
                signature.withUnsafeBufferPointer { s in
                    storm_crypto_verify_sha256(c.baseAddress, c.count, d.baseAddress, d.count, s.baseAddress, s.count)
                }
            }
        }
        if r < 0 { throw Failure(operation: "verificar assinatura (certificado inválido)") }
        return r == 1
    }

    public static func random(_ count: Int) throws -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        let ok = b.withUnsafeMutableBufferPointer { storm_crypto_random($0.baseAddress, count) }
        guard ok == 1 else { throw Failure(operation: "gerador aleatório") }
        return b
    }
}

/// Hex como o `bytesToHex` do PairingManager/NvHTTP (MAIÚSCULAS) e o `hexToBytes` correspondente.
public enum Hex {
    private static let digits = Array("0123456789ABCDEF".utf8)

    public static func encode(_ bytes: [UInt8]) -> String {
        var out = [UInt8](); out.reserveCapacity(bytes.count * 2)
        for b in bytes { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 0x0F)]) }
        return String(decoding: out, as: UTF8.self)
    }

    public static func decode(_ s: String) throws -> [UInt8] {
        let u = Array(s.utf8)
        guard u.count % 2 == 0 else { throw StormCrypto.Failure(operation: "hex de tamanho ímpar (\(u.count))") }
        func v(_ c: UInt8) throws -> UInt8 {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: throw StormCrypto.Failure(operation: "hex inválido")
            }
        }
        var out = [UInt8](); out.reserveCapacity(u.count / 2)
        var i = 0
        while i < u.count { out.append(try v(u[i]) << 4 | v(u[i + 1])); i += 2 }
        return out
    }
}
