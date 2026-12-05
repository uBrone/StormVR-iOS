import Foundation
import Network
import Security
import StormStreaming

/// ⚠️ MOCK — SERVIDOR APOLLO SIMULADO, SÓ PARA TESTES AUTOMATIZADOS. ⚠️
///
/// Reproduz o lado servidor do GameStream do Sunshine/Apollo (`src/nvhttp.cpp`) o bastante para exercitar o cliente
/// iOS com TCP, TLS e certificado de cliente REAIS em 127.0.0.1: serverinfo, pareamento por PIN em 5 etapas, applist,
/// appasset, launch/resume/cancel e unpair. NÃO prova compatibilidade com o Apollo real; isso só o teste no aparelho
/// (docs/ios/historico/PHASE_3_DEVICE_TEST.md) demonstra. Usa as chaves SÓ DE TESTE de Tests/Golden/testkeys.
final class MockApolloServer {
    enum PairingBehavior { case normal, anotherClientPairing }

    // Configuração do cenário (alterar só antes das requisições ou dentro de `queue`).
    var pin: String?                                  // nil = espera o "usuário" digitar (getservercert fica pendente)
    var behavior: PairingBehavior = .normal
    var stallServerInfo = false                       // não responde ao serverinfo (teste de tempo esgotado)
    /// O Apollo 0.4.6 e o Sunshine atual NÃO têm `/unpair` (404). `true` imita servidores GameStream antigos.
    var supportsUnpair = true
    let hostname = "MOCK-APOLLO"
    let uniqueId = "0000MOCKAPOLLO00"
    static let png: [UInt8] = try! Hex.decode(
        "89504E470D0A1A0A0000000D49484452000000010000000108060000001F15C4890000000D49444154789C63D0CABFF21F0004A1026D284158FA0000000049454E44AE426082")

    private(set) var httpPort: UInt16 = 0
    private(set) var httpsPort: UInt16 = 0
    private var log: [String] = []                    // caminhos pedidos ("http /serverinfo", "https /applist"...)
    var requests: [String] { queue.sync { log } }
    private var listenerFailed = false
    private(set) var running = false
    var paired: Set<[UInt8]> { queue.sync { pairedCerts } }

    let queue = DispatchQueue(label: "mock-apollo")
    private var certPEM: [UInt8]
    private var keyDER: [UInt8]
    private var identity: SecIdentity
    private var httpListener: NWListener?
    private var httpsListener: NWListener?
    private var conns: [ObjectIdentifier: NWConnection] = [:]
    private var pairedCerts = Set<[UInt8]>()           // DER dos certificados de cliente pareados
    private var session: PairSession?
    private var currentGame = 0

    private struct PairSession {
        var clientCertPEM: [UInt8]
        var aesKey: [UInt8]
        var serverSecret: [UInt8] = []
        var serverChallenge: [UInt8] = []
        var clientHash: [UInt8] = []
    }

    init(certPEM: [UInt8], keyDER: [UInt8]) throws {
        self.certPEM = certPEM; self.keyDER = keyDER
        identity = try ClientIdentity.testIdentity(certPEM: certPEM, keyDER: keyDER).secIdentity()
    }

    var certDER: [UInt8] { (try? StormCrypto.certificateDER(certPEM)) ?? [] }

    /// Troca o certificado do servidor e reinicia (como reinstalar o Apollo: as chaves mudam e os pareamentos se perdem).
    func reinstall(certPEM: [UInt8], keyDER: [UInt8]) throws {
        let id = try ClientIdentity.testIdentity(certPEM: certPEM, keyDER: keyDER).secIdentity()
        queue.sync { self.certPEM = certPEM; self.keyDER = keyDER; self.identity = id; self.pairedCerts.removeAll() }
        try restart()
    }

    // MARK: ciclo de vida

    func start() throws {
        try queue.sync {
            listenerFailed = false
            httpListener = try makeListener(tls: false, port: httpPort)
            httpsListener = try makeListener(tls: true, port: httpsPort)
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let ok: Bool = try queue.sync {
                if listenerFailed { throw NSError(domain: "MockApollo", code: 2, userInfo: [NSLocalizedDescriptionKey: "porta ocupada"]) }
                // Antes de `.ready` o NWListener devolve a porta 0 (não nil): só vale uma porta já atribuída.
                guard let h = httpListener?.port?.rawValue, let s = httpsListener?.port?.rawValue, h != 0, s != 0,
                      httpListener?.state == .ready, httpsListener?.state == .ready else { return false }
                httpPort = h; httpsPort = s; running = true
                return true
            }
            if ok { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw NSError(domain: "MockApollo", code: 1, userInfo: [NSLocalizedDescriptionKey: "listeners não ficaram prontos"])
    }

    /// Para tudo (como fechar o Apollo). Os pareamentos ficam guardados, como no `sunshine_state.json`.
    func stop() {
        queue.sync {
            httpListener?.cancel(); httpsListener?.cancel()
            httpListener = nil; httpsListener = nil
            for (_, c) in conns { c.cancel() }
            conns.removeAll(); running = false
        }
    }

    /// Reinicia nas MESMAS portas (tenta de novo enquanto o sistema ainda não liberou a porta).
    func restart() throws {
        var lastError: Error?
        for _ in 0..<30 {
            stop()
            Thread.sleep(forTimeInterval: 0.1)
            do { try start(); return } catch { lastError = error }
        }
        throw lastError!
    }

    private func makeListener(tls: Bool, port: UInt16) throws -> NWListener {
        let params: NWParameters
        if tls {
            let opts = NWProtocolTLS.Options()
            let sec = opts.securityProtocolOptions
            sec_protocol_options_set_local_identity(sec, sec_identity_create(identity)!)
            // Como o Sunshine: pede o certificado do cliente e aceita qualquer um no TLS; a autorização é decidida
            // depois, na camada HTTP (401 para cliente não pareado).
            sec_protocol_options_set_peer_authentication_required(sec, true)
            sec_protocol_options_set_verify_block(sec, { _, _, complete in complete(true) }, queue)
            params = NWParameters(tls: opts, tcp: NWProtocolTCP.Options())
        } else {
            params = .tcp
        }
        params.allowLocalEndpointReuse = true
        let l: NWListener
        if port == 0 { l = try NWListener(using: params) } else { l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!) }
        l.newConnectionHandler = { [weak self] c in self?.accept(c, tls: tls) }
        l.stateUpdateHandler = { [weak self] st in if case .failed = st { self?.listenerFailed = true } }
        l.start(queue: queue)
        return l
    }

    private func accept(_ c: NWConnection, tls: Bool) {
        conns[ObjectIdentifier(c)] = c
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self = self, let c = c else { return }
            switch st {
            case .ready: self.readRequest(c, tls: tls, buffer: Data())
            case .failed, .cancelled: self.conns[ObjectIdentifier(c)] = nil
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func readRequest(_ c: NWConnection, tls: Bool, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self = self else { return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                self.handle(c, tls: tls, target: target)
            } else if !done && error == nil {
                self.readRequest(c, tls: tls, buffer: buf)
            } else {
                c.cancel()
            }
        }
    }

    private func clientCertDER(_ c: NWConnection) -> [UInt8]? {
        guard let meta = c.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        var der: [UInt8]?
        sec_protocol_metadata_access_peer_certificate_chain(meta.securityProtocolMetadata) { cert in
            if der == nil { der = [UInt8](SecCertificateCopyData(sec_certificate_copy_ref(cert).takeRetainedValue()) as Data) }
        }
        return der
    }

    // MARK: roteamento (nvhttp.cpp)

    private func handle(_ c: NWConnection, tls: Bool, target: String) {
        let comps = URLComponents(string: "http://x" + target)
        let path = comps?.path ?? "/"
        var q: [String: String] = [:]
        for i in comps?.queryItems ?? [] { q[i.name] = i.value ?? "" }
        log.append((tls ? "https " : "http ") + path)

        let peer = tls ? clientCertDER(c) : nil
        let authorized = peer.map { pairedCerts.contains($0) } ?? false
        if tls && !authorized {
            return respond(c, status: 401, xml: "<root status_code=\"401\" status_message=\"The client is not authorized. Certificate verification failed.\"/>")
        }
        guard q["uniqueid"] != nil, q["uuid"] != nil else {
            return respond(c, status: 400, xml: "<root status_code=\"400\" status_message=\"faltou uniqueid/uuid\"/>")
        }

        switch path {
        case "/serverinfo":
            if stallServerInfo { return }                                   // nunca responde
            respond(c, xml: serverInfo(https: tls, pairStatus: authorized))
        case "/pair":
            pair(c, q, tls: tls)
        case "/unpair" where !supportsUnpair:
            respond(c, status: 404, xml: "<root status_code=\"404\"/>")
        case "/unpair":
            pairedCerts.removeAll(); session = nil
            respond(c, xml: "<root status_code=\"200\"></root>")
        case "/applist" where tls:
            respond(c, xml: """
                <?xml version="1.0" encoding="utf-8"?><root status_code="200">\
                <App><IsHdrSupported>0</IsHdrSupported><AppTitle>Desktop</AppTitle><UUID>MOCK-DESKTOP</UUID><ID>881448767</ID></App>\
                <App><IsHdrSupported>1</IsHdrSupported><AppTitle>Steam Big Picture</AppTitle><UUID>MOCK-STEAM</UUID><ID>1093255277</ID></App></root>
                """)
        case "/appasset" where tls:
            respond(c, status: 200, type: "image/png", body: Data(Self.png))
        case "/launch" where tls, "/resume" where tls:
            currentGame = Int(q["appid"] ?? "") ?? 0
            let tag = path == "/launch" ? "gamesession" : "resume"
            respond(c, xml: "<root status_code=\"200\"><sessionUrl0>rtsp://127.0.0.1:48010</sessionUrl0><\(tag)>1</\(tag)></root>")
        case "/cancel" where tls:
            currentGame = 0
            respond(c, xml: "<root status_code=\"200\"><cancel>1</cancel></root>")
        default:
            respond(c, status: 404, xml: "<root status_code=\"404\"/>")
        }
    }

    private func serverInfo(https: Bool, pairStatus: Bool) -> String {
        let state = currentGame != 0 ? "SUNSHINE_SERVER_BUSY" : "SUNSHINE_SERVER_FREE"
        return """
        <?xml version="1.0" encoding="utf-8"?><root status_code="200"><hostname>\(hostname)</hostname><appversion>7.1.431.-1</appversion>\
        <GfeVersion>3.23.0.74</GfeVersion><uniqueid>\(uniqueId)</uniqueid><HttpsPort>\(httpsPort)</HttpsPort><ExternalPort>\(httpPort)</ExternalPort>\
        <mac>00:00:00:00:00:00</mac><Permission>1835263</Permission><VirtualDisplayCapable>true</VirtualDisplayCapable>\
        <VirtualDisplayDriverReady>true</VirtualDisplayDriverReady><LocalIP>127.0.0.1</LocalIP><ServerCodecModeSupport>3843</ServerCodecModeSupport>\
        <PairStatus>\(https && pairStatus ? 1 : 0)</PairStatus><currentgame>\(currentGame)</currentgame><state>\(state)</state></root>
        """
    }

    // MARK: pareamento — lado servidor (nvhttp.cpp: getservercert / clientchallenge / serverchallengeresp /
    // clientpairingsecret / pairchallenge), com SHA-256 (servidor geração 7).

    private func pair(_ c: NWConnection, _ q: [String: String], tls: Bool) {
        let fail = "<root status_code=\"200\"><paired>0</paired></root>"
        do {
            if q["phrase"] == "getservercert" {
                guard behavior == .normal else {
                    return respond(c, xml: "<root status_code=\"200\"><paired>1</paired><plaincert></plaincert></root>")
                }
                let salt = try Hex.decode(q["salt"] ?? "")
                let clientPEM = try Hex.decode(q["clientcert"] ?? "")
                waitForPin(c) { [self] pin in
                    do {
                        let key = Array(try StormCrypto.digest(.sha256, salt + Array(pin.utf8)).prefix(16))
                        session = PairSession(clientCertPEM: clientPEM, aesKey: key)
                        respond(c, xml: "<root status_code=\"200\"><paired>1</paired><plaincert>\(Hex.encode(certPEM))</plaincert></root>")
                    } catch { respond(c, xml: fail) }
                }
            } else if let enc = q["clientchallenge"] {
                guard var s = session else { return respond(c, xml: fail) }
                let challenge = Array(try StormCrypto.aes128ECB(encrypt: false, key: s.aesKey, try Hex.decode(enc)).prefix(16))
                s.serverSecret = try StormCrypto.random(16)
                s.serverChallenge = try StormCrypto.random(16)
                let hash = try StormCrypto.digest(.sha256, challenge + (try StormCrypto.certificateSignature(certPEM)) + s.serverSecret)
                let resp = try StormCrypto.aes128ECB(encrypt: true, key: s.aesKey, hash + s.serverChallenge)
                session = s
                respond(c, xml: "<root status_code=\"200\"><paired>1</paired><challengeresponse>\(Hex.encode(resp))</challengeresponse></root>")
            } else if let enc = q["serverchallengeresp"] {
                guard var s = session else { return respond(c, xml: fail) }
                s.clientHash = Array(try StormCrypto.aes128ECB(encrypt: false, key: s.aesKey, try Hex.decode(enc)).prefix(32))
                session = s
                let secret = s.serverSecret + (try StormCrypto.signSHA256(keyDER: keyDER, s.serverSecret))
                respond(c, xml: "<root status_code=\"200\"><paired>1</paired><pairingsecret>\(Hex.encode(secret))</pairingsecret></root>")
            } else if let hex = q["clientpairingsecret"] {
                guard let s = session else { return respond(c, xml: fail) }
                session = nil
                let data = try Hex.decode(hex)
                guard data.count > 16 else { return respond(c, xml: fail) }
                let clientSecret = Array(data[0..<16]), sig = Array(data[16...])
                let expected = try StormCrypto.digest(.sha256, s.serverChallenge + (try StormCrypto.certificateSignature(s.clientCertPEM)) + clientSecret)
                let sigOK = try StormCrypto.verifySHA256(cert: s.clientCertPEM, data: clientSecret, signature: sig)
                guard expected == s.clientHash, sigOK else { return respond(c, xml: fail) }
                pairedCerts.insert(try StormCrypto.certificateDER(s.clientCertPEM))
                respond(c, xml: "<root status_code=\"200\"><paired>1</paired></root>")
            } else if q["phrase"] == "pairchallenge" && tls {
                respond(c, xml: "<root status_code=\"200\"><paired>1</paired></root>")
            } else {
                respond(c, xml: fail)
            }
        } catch {
            respond(c, xml: fail)
        }
    }

    /// O getservercert do Sunshine só responde depois que o usuário digita o PIN no painel web.
    private func waitForPin(_ c: NWConnection, _ then: @escaping (String) -> Void) {
        if let p = pin { return then(p) }
        guard conns[ObjectIdentifier(c)] != nil else { return }                  // cliente desistiu
        queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.waitForPin(c, then) }
    }

    func enterPin(_ p: String) { queue.async { self.pin = p } }

    /// Imita apagar o aparelho no painel do Apollo (Gerenciamento de Dispositivos).
    func removeClientsInPanel() { queue.sync { pairedCerts.removeAll() } }

    private func respond(_ c: NWConnection, status: Int = 200, xml: String) {
        respond(c, status: status, type: "application/xml", body: Data(xml.utf8))
    }

    private func respond(_ c: NWConnection, status: Int, type: String, body: Data) {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found"][status] ?? "Status"
        var d = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        d.append(body)
        c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
    }
}
