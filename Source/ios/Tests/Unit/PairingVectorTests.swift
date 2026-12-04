import Security
import StormStreaming
import XCTest

/// Criptografia do pareamento contra os vetores de Tests/Golden/pairing_vectors.json (gerados em Python e conferidos
/// no CI pelo PairingHarness.java, que reproduz o PairingManager.java original com o JCE).
final class PairingVectorTests: XCTestCase {
    private var doc: [String: Any]!
    private var inputs: [String: String]!
    private var clientCert: [UInt8]!, serverCert: [UInt8]!, clientKey: [UInt8]!, serverKey: [UInt8]!

    override func setUpWithError() throws {
        doc = try TestResources.json("pairing_vectors")
        inputs = try XCTUnwrap(doc["inputs"] as? [String: String])
        clientCert = try TestResources.testKey("client.crt.pem")
        serverCert = try TestResources.testKey("server.crt.pem")
        clientKey = try TestResources.testKey("client.key.der")
        serverKey = try TestResources.testKey("server.key.der")
    }

    private func input(_ k: String) throws -> [UInt8] { try Hex.decode(inputs[k]!) }
    private func s(_ k: String) -> String { doc[k] as! String }

    func testCertificateSignaturesLikeJavaGetSignature() throws {
        XCTAssertEqual(Hex.encode(try StormCrypto.certificateSignature(clientCert)), s("clientCertSignature"))
        XCTAssertEqual(Hex.encode(try StormCrypto.certificateSignature(serverCert)), s("serverCertSignature"))
        // DER e PEM do mesmo certificado dão a mesma assinatura.
        XCTAssertEqual(try StormCrypto.certificateSignature(try StormCrypto.certificateDER(serverCert)),
                       try StormCrypto.certificateSignature(serverCert))
    }

    func testGetServerCertArgumentsAndOtp() throws {
        let args = try PairingCrypto.getServerCertArgs(salt: try input("salt"), clientCertPEM: clientCert, pin: inputs["pin"]!, passphrase: nil)
        XCTAssertEqual(args, s("getServerCertArgs"))
        let otp = try PairingCrypto.getServerCertArgs(salt: try input("salt"), clientCertPEM: clientCert, pin: inputs["pin"]!,
                                                      passphrase: inputs["passphrase"]!)
        XCTAssertEqual(otp, s("getServerCertArgs") + "&otpauth=" + s("otpauth"))
    }

    func testSignaturesAreDeterministicAndVerifiable() throws {
        let clientSecret = try input("clientSecret"), serverSecret = try input("serverSecret")
        XCTAssertEqual(Hex.encode(clientSecret + (try StormCrypto.signSHA256(keyDER: clientKey, clientSecret))), s("clientPairingSecret"))
        let pairing = try Hex.decode(s("pairingSecret"))
        XCTAssertEqual(Hex.encode(serverSecret + (try StormCrypto.signSHA256(keyDER: serverKey, serverSecret))), s("pairingSecret"))
        XCTAssertTrue(try StormCrypto.verifySHA256(cert: serverCert, data: Array(pairing[0..<16]), signature: Array(pairing[16...])))
        var bad = Array(pairing[16...]); bad[10] ^= 0x01
        XCTAssertFalse(try StormCrypto.verifySHA256(cert: serverCert, data: Array(pairing[0..<16]), signature: bad))
        // Assinado pelo servidor, verificado com o certificado do CLIENTE: inválido (detecção de intermediário).
        XCTAssertFalse(try StormCrypto.verifySHA256(cert: clientCert, data: Array(pairing[0..<16]), signature: Array(pairing[16...])))
    }

    func testChallengeFlowForBothHashGenerations() throws {
        let hashes = try XCTUnwrap(doc["hashes"] as? [String: [String: Any]])
        for (name, h) in [("sha256", StormCrypto.Hash.sha256), ("sha1", StormCrypto.Hash.sha1)] {
            let v = try XCTUnwrap(hashes[name])
            XCTAssertEqual(v["hashLength"] as? Int, h.length)
            let key = try PairingCrypto.aesKey(h, salt: try input("salt"), pin: inputs["pin"]!)
            XCTAssertEqual(Hex.encode(key), v["aesKey"] as? String, name)
            XCTAssertEqual(Hex.encode(try StormCrypto.aes128ECB(encrypt: true, key: key, try input("randomChallenge"))),
                           v["encryptedChallenge"] as? String, name)

            // Resposta do servidor decifrada e separada como o PairingManager faz.
            let dec = try StormCrypto.aes128ECB(encrypt: false, key: key, try Hex.decode(v["challengeResponse"] as! String))
            let (resp, chal) = PairingCrypto.splitServerChallengeResponse(dec, hashLength: h.length)
            XCTAssertEqual(Hex.encode(resp), v["expectedServerResponse"] as? String, name)
            XCTAssertEqual(chal, try input("serverChallenge"), name)
            let expected = try PairingCrypto.expectedServerResponse(h, randomChallenge: try input("randomChallenge"),
                                                                    serverCertSignature: try StormCrypto.certificateSignature(serverCert),
                                                                    serverSecret: try input("serverSecret"))
            XCTAssertEqual(expected, resp, "PIN correto deve conferir (\(name))")

            let crh = try PairingCrypto.challengeResponseHash(h, serverChallenge: chal,
                                                              clientCertSignature: try StormCrypto.certificateSignature(clientCert),
                                                              clientSecret: try input("clientSecret"))
            XCTAssertEqual(Hex.encode(crh), v["challengeResponseHash"] as? String, name)
            XCTAssertEqual(Hex.encode(try StormCrypto.aes128ECB(encrypt: true, key: key, crh)), v["encryptedChallengeResponseHash"] as? String, name)

            // PIN errado: chave diferente -> a resposta decifrada não confere (PIN_WRONG).
            let wrong = try PairingCrypto.aesKey(h, salt: try input("salt"), pin: "0000")
            let decWrong = try StormCrypto.aes128ECB(encrypt: false, key: wrong, try Hex.decode(v["challengeResponse"] as! String))
            XCTAssertNotEqual(PairingCrypto.splitServerChallengeResponse(decWrong, hashLength: h.length).response, expected)
        }
    }

    func testCopyOfRangeSemanticsForShortResponses() {
        let (r, c) = PairingCrypto.splitServerChallengeResponse([1, 2, 3], hashLength: 2)
        XCTAssertEqual(r, [1, 2]); XCTAssertEqual(c, [3] + Array(repeating: 0, count: 15))
    }

    func testAesRejectsBadKeyAndPadsLikePerformBlockCipher() throws {
        XCTAssertThrowsError(try StormCrypto.aes128ECB(encrypt: true, key: [1, 2, 3], [0]))
        let k = Array(repeating: UInt8(7), count: 16)
        XCTAssertEqual(try StormCrypto.aes128ECB(encrypt: true, key: k, [1, 2, 3]),
                       try StormCrypto.aes128ECB(encrypt: true, key: k, [1, 2, 3] + Array(repeating: 0, count: 13)))
        XCTAssertEqual(try StormCrypto.aes128ECB(encrypt: true, key: k, Array(repeating: 9, count: 20)).count, 32)
    }

    func testHexMatchesJavaHelpers() throws {
        XCTAssertEqual(Hex.encode([0x00, 0xAB, 0x7F]), "00AB7F")
        XCTAssertEqual(try Hex.decode("00ab7F"), [0x00, 0xAB, 0x7F])
        XCTAssertThrowsError(try Hex.decode("ABC"))
        XCTAssertThrowsError(try Hex.decode("ZZ"))
    }

    func testPinFormat() throws {
        for _ in 0..<200 {
            let p = try PairingManager.generatePin()
            XCTAssertEqual(p.count, 4); XCTAssertTrue(p.allSatisfy(\.isNumber))
        }
    }
}

/// Identidade do cliente (AndroidCryptoProvider) e importação para o TLS.
final class ClientIdentityTests: XCTestCase {
    func testGeneratedIdentityMatchesAndroidCertificate() throws {
        let store = InMemorySecretStore()
        let id = try ClientIdentity.loadOrCreate(store: store)
        let pem = String(decoding: id.certPEM, as: UTF8.self)
        XCTAssertTrue(pem.hasPrefix("-----BEGIN CERTIFICATE-----\n"))
        XCTAssertFalse(pem.contains("\r"), "o servidor exige PEM com quebras UNIX")
        let der = try id.certificateDER()
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, Data(der) as CFData))
        XCTAssertEqual(SecCertificateCopySubjectSummary(cert) as String?, "NVIDIA GameStream Client")
        let key = try XCTUnwrap(SecCertificateCopyKey(cert))
        let attrs = SecKeyCopyAttributes(key) as! [String: Any]
        XCTAssertEqual(attrs[kSecAttrKeySizeInBits as String] as? Int, 2048)
        XCTAssertEqual(attrs[kSecAttrKeyType as String] as? String, kSecAttrKeyTypeRSA as String)
        // Assina com a chave e verifica com o certificado (par consistente).
        let sig = try id.sign([1, 2, 3])
        XCTAssertTrue(try StormCrypto.verifySHA256(cert: id.certPEM, data: [1, 2, 3], signature: sig))
        // Persistência: a segunda leitura devolve a MESMA identidade (o servidor reconhece o cliente por ela).
        XCTAssertEqual(try ClientIdentity.loadOrCreate(store: store).certPEM, id.certPEM)
        XCTAssertNotNil(try store.read(ClientIdentity.keyAccount))
    }

    func testCorruptedStoredIdentityIsRegenerated() throws {
        let store = InMemorySecretStore()
        try store.write(ClientIdentity.certAccount, Array("lixo".utf8))
        try store.write(ClientIdentity.keyAccount, [1, 2, 3])
        let id = try ClientIdentity.loadOrCreate(store: store)
        XCTAssertNoThrow(try id.certificateDER())
    }

    func testPkcs12ImportProducesSecIdentity() throws {
        let id = ClientIdentity.testIdentity(certPEM: try TestResources.testKey("client.crt.pem"), keyDER: try TestResources.testKey("client.key.der"))
        let sid = try id.secIdentity()
        var cert: SecCertificate?
        XCTAssertEqual(SecIdentityCopyCertificate(sid, &cert), errSecSuccess)
        XCTAssertEqual([UInt8](SecCertificateCopyData(cert!) as Data), try id.certificateDER())
    }

    /// Keychain real. Num bundle de testes sem app hospedeiro, o simulador pode negar o Keychain (errSecMissingEntitlement);
    /// nesse caso o teste é PULADO e a mensagem diz só o que aconteceu: este teste NÃO roda no CI. No aparelho, o Keychain
    /// foi exercitado indiretamente (pareamento que sobrevive a fechar o app), não por este teste (PHASE_3_REVIEW.md, item 6).
    func testKeychainStoreRoundTrip() throws {
        let k = KeychainSecretStore(service: "io.github.stormvr.tests.\(UUID().uuidString)")
        do {
            try k.write("a", [1, 2, 3])
        } catch let e as KeychainError where e.status == errSecMissingEntitlement {
            throw XCTSkip("NÃO EXECUTADO: o Keychain não está disponível neste bundle de testes sem app hospedeiro (\(e)). "
                          + "Este teste não validou o Keychain; a única evidência é indireta, no aparelho (pareamento persistiu após fechar o app).")
        }
        XCTAssertEqual(try k.read("a"), [1, 2, 3])
        try k.write("a", [4])
        XCTAssertEqual(try k.read("a"), [4])
        try k.delete("a")
        XCTAssertNil(try k.read("a"))
        XCTAssertNoThrow(try k.delete("a"))
    }
}
