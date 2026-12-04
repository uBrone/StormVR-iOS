import Foundation

/// Cálculos do pareamento, isolados da rede para serem comparados com vetores dourados gerados a partir do
/// algoritmo original (`PairingManager.java`). Entradas fixas -> saídas fixas.
public enum PairingCrypto {
    /// Geração 7+ do servidor usa SHA-256; antes, SHA-1 (PairingManager.java:191-199).
    public static func hash(forServerMajorVersion v: Int) -> StormCrypto.Hash { v >= 7 ? .sha256 : .sha1 }

    /// `saltPin`: salt (16 B) seguido dos bytes UTF-8 do PIN.
    public static func saltPin(_ salt: [UInt8], _ pin: String) -> [UInt8] { salt + Array(pin.utf8) }

    /// `generateAesKey`: 16 primeiros bytes de hash(salt ‖ PIN).
    public static func aesKey(_ h: StormCrypto.Hash, salt: [UInt8], pin: String) throws -> [UInt8] {
        Array(try StormCrypto.digest(h, saltPin(salt, pin)).prefix(16))
    }

    /// Argumentos do `getservercert` (com `otpauth` quando há passphrase — OTP do Apollo, não usado pelo StormVR).
    public static func getServerCertArgs(salt: [UInt8], clientCertPEM: [UInt8], pin: String, passphrase: String?) throws -> String {
        let saltStr = Hex.encode(salt)
        var args = "phrase=getservercert&salt=" + saltStr + "&clientcert=" + Hex.encode(clientCertPEM)
        if let pass = passphrase {
            args += "&otpauth=" + Hex.encode(try StormCrypto.digest(.sha256, Array((pin + saltStr + pass).utf8)))
        }
        return args
    }

    /// `Arrays.copyOfRange` do Java: completa com zeros além do fim.
    static func copyOfRange(_ a: [UInt8], _ from: Int, _ to: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: max(0, to - from))
        for i in from..<to where i < a.count { out[i - from] = a[i] }
        return out
    }

    /// Divide a resposta decifrada do servidor em (serverResponse = hashLen bytes, serverChallenge = 16 bytes).
    public static func splitServerChallengeResponse(_ dec: [UInt8], hashLength: Int) -> (response: [UInt8], challenge: [UInt8]) {
        (copyOfRange(dec, 0, hashLength), copyOfRange(dec, hashLength, hashLength + 16))
    }

    /// hash(serverChallenge ‖ assinatura do NOSSO certificado ‖ clientSecret).
    public static func challengeResponseHash(_ h: StormCrypto.Hash, serverChallenge: [UInt8], clientCertSignature: [UInt8],
                                             clientSecret: [UInt8]) throws -> [UInt8] {
        try StormCrypto.digest(h, serverChallenge + clientCertSignature + clientSecret)
    }

    /// Hash esperado do servidor: hash(nosso desafio ‖ assinatura do certificado do SERVIDOR ‖ serverSecret).
    public static func expectedServerResponse(_ h: StormCrypto.Hash, randomChallenge: [UInt8], serverCertSignature: [UInt8],
                                              serverSecret: [UInt8]) throws -> [UInt8] {
        try StormCrypto.digest(h, randomChallenge + serverCertSignature + serverSecret)
    }
}

/// Pareamento por PIN com Apollo/Sunshine: porte fiel de `PairingManager.pair` (PairingManager.java:187-316).
public final class PairingManager {
    public enum PairState: String, Equatable {
        case notPaired = "NOT_PAIRED", paired = "PAIRED", pinWrong = "PIN_WRONG", failed = "FAILED"
        case alreadyInProgress = "ALREADY_IN_PROGRESS"
    }

    public struct Result: Equatable {
        public let state: PairState
        /// Certificado do servidor (DER) a fixar quando `state == .paired`.
        public let serverCertDER: [UInt8]?
        /// Etapa em que parou (diagnóstico; nunca contém segredos).
        public let step: String
    }

    private let http: NvHTTPClient
    private let identity: ClientIdentity

    public init(http: NvHTTPClient, identity: ClientIdentity) { self.http = http; self.identity = identity }

    /// PIN de 4 dígitos como o StormVR Android gera (`String.format("%04d", SecureRandom().nextInt(10000))`,
    /// MoonlightActivity.kt:142). Sem viés de módulo: rejeição de amostras.
    public static func generatePin() throws -> String {
        while true {
            let b = try StormCrypto.random(2)
            let v = Int(b[0]) << 8 | Int(b[1])
            if v < 60000 { return String(format: "%04d", v % 10000) }
        }
    }

    /// `pin`: 4 dígitos digitados no painel do servidor. `passphrase` = nil (o StormVR nunca usa OTP; "" ativaria o
    /// modo de senha única e o servidor recusaria, MoonlightActivity.kt:152).
    public func pair(serverInfo: ServerInfo, pin: String, passphrase: String? = nil) async throws -> Result {
        let previousPin = http.pinnedServerCertDER
        var startedOnServer = false
        do {
            let r = try await pairSteps(serverInfo: serverInfo, pin: pin, passphrase: passphrase, started: &startedOnServer)
            if r.state != .paired { http.pinnedServerCertDER = previousPin }
            return r
        } catch {
            // Erro de rede, tempo esgotado ou cancelamento no meio: volta o certificado fixado anterior e, se o
            // servidor já tinha começado o pareamento, desfaz do lado dele (fora da tarefa cancelada).
            http.pinnedServerCertDER = previousPin
            if startedOnServer {
                let client = http
                Task.detached { try? await client.unpair() }
            }
            throw error
        }
    }

    private func pairSteps(serverInfo: ServerInfo, pin: String, passphrase: String?, started: inout Bool) async throws -> Result {
        let h = PairingCrypto.hash(forServerMajorVersion: try serverInfo.majorVersion())

        let salt = try StormCrypto.random(16)
        let aesKey = try PairingCrypto.aesKey(h, salt: salt, pin: pin)

        // 1) getservercert (HTTP, sem tempo de leitura: o servidor espera o usuário digitar o PIN)
        started = true      // a partir daqui o servidor já abriu uma sessão de pareamento para este cliente
        let getCert = try await http.pairingCommand(
            try PairingCrypto.getServerCertArgs(salt: salt, clientCertPEM: identity.certPEM, pin: pin, passphrase: passphrase),
            enableReadTimeout: false)
        let x1 = try NvXML(getCert)
        guard try x1.required("paired") == "1" else { return Result(state: .failed, serverCertDER: nil, step: "getservercert") }
        guard let plain = x1.string("plaincert") else {
            // Outro cliente pareando ao mesmo tempo: o servidor devolve o certificado vazio.
            await bestEffortUnpair()
            return Result(state: .alreadyInProgress, serverCertDER: nil, step: "getservercert")
        }
        let serverCert = try StormCrypto.certificateDER(try Hex.decode(plain))
        // Exige este certificado no TLS deste host daqui em diante.
        http.pinnedServerCertDER = serverCert

        // 2) clientchallenge
        let randomChallenge = try StormCrypto.random(16)
        let encChallenge = try StormCrypto.aes128ECB(encrypt: true, key: aesKey, randomChallenge)
        let r2 = try NvXML(try await http.pairingCommand("clientchallenge=" + Hex.encode(encChallenge), enableReadTimeout: true))
        guard try r2.required("paired") == "1" else { return await fail("clientchallenge") }

        let encResp = try Hex.decode(try r2.required("challengeresponse"))
        let decResp = try StormCrypto.aes128ECB(encrypt: false, key: aesKey, encResp)
        let (serverResponse, serverChallenge) = PairingCrypto.splitServerChallengeResponse(decResp, hashLength: h.length)

        // 3) serverchallengeresp
        let clientSecret = try StormCrypto.random(16)
        let respHash = try PairingCrypto.challengeResponseHash(h, serverChallenge: serverChallenge,
                                                               clientCertSignature: try identity.certificateSignature(),
                                                               clientSecret: clientSecret)
        let respEnc = try StormCrypto.aes128ECB(encrypt: true, key: aesKey, respHash)
        let r3 = try NvXML(try await http.pairingCommand("serverchallengeresp=" + Hex.encode(respEnc), enableReadTimeout: true))
        guard try r3.required("paired") == "1" else { return await fail("serverchallengeresp") }

        // 4) autenticidade do servidor (assinatura do segredo) e conferência do PIN
        let secretResp = try Hex.decode(try r3.required("pairingsecret"))
        guard secretResp.count >= 16 else { return await fail("pairingsecret") }
        let serverSecret = Array(secretResp[0..<16])
        let serverSignature = Array(secretResp[16...])
        guard try StormCrypto.verifySHA256(cert: serverCert, data: serverSecret, signature: serverSignature) else {
            return await fail("assinatura do servidor (possível intermediário)")       // "Looks like a MITM"
        }
        let expected = try PairingCrypto.expectedServerResponse(h, randomChallenge: randomChallenge,
                                                                serverCertSignature: try StormCrypto.certificateSignature(serverCert),
                                                                serverSecret: serverSecret)
        guard expected == serverResponse else {
            await bestEffortUnpair()
            return Result(state: .pinWrong, serverCertDER: nil, step: "conferência do PIN")
        }

        // 5) clientpairingsecret
        let clientPairingSecret = clientSecret + (try identity.sign(clientSecret))
        let r5 = try NvXML(try await http.pairingCommand("clientpairingsecret=" + Hex.encode(clientPairingSecret), enableReadTimeout: true))
        guard try r5.required("paired") == "1" else { return await fail("clientpairingsecret") }

        // 6) pairchallenge por HTTPS (com o certificado já fixado)
        let r6 = try NvXML(try await http.pairingChallenge())
        guard try r6.required("paired") == "1" else { return await fail("pairchallenge") }

        return Result(state: .paired, serverCertDER: serverCert, step: "concluído")
    }

    private func fail(_ step: String) async -> Result {
        await bestEffortUnpair()
        return Result(state: .failed, serverCertDER: nil, step: step)
    }

    /// O original chama `http.unpair()` ao abortar. Uma falha nessa limpeza não muda o resultado do pareamento.
    private func bestEffortUnpair() async { try? await http.unpair() }
}
