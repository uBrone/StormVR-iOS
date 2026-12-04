import Network
import StormStreaming
import XCTest

/// ⚠️ Testes contra o MockApolloServer (servidor SIMULADO). Exercitam o cliente com TCP/TLS reais em loopback.
/// Eles NÃO declaram compatibilidade com o Apollo real; isso fica para o teste físico (PHASE_3_DEVICE_TEST.md).
final class ApolloMockIntegrationTests: XCTestCase {
    private var mock: MockApolloServer!
    private var defaults: UserDefaults!
    private var suite: String!
    private var secrets: InMemorySecretStore!
    private let ip = "127.0.0.1"

    override func setUpWithError() throws {
        mock = try MockApolloServer(certPEM: try TestResources.testKey("server.crt.pem"), keyDER: try TestResources.testKey("server.key.der"))
        try mock.start()
        suite = "stormvr.mock.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        secrets = InMemorySecretStore()
    }

    override func tearDown() {
        mock?.stop()
        defaults?.removePersistentDomain(forName: suite)
    }

    /// Simula "abrir o app": novo store sobre as MESMAS preferências e o MESMO cofre de segredos.
    private func openStore() -> MoonlightStore { MoonlightStore(defaults: defaults, secrets: secrets) }

    private func client(_ store: MoonlightStore) throws -> NvHTTPClient {
        NvHTTPClient(host: ip, httpPort: Int(mock.httpPort), uniqueId: store.uniqueId(), identity: try store.identity(),
                     pinnedServerCertDER: store.cert(ip))
    }

    private func pair(_ store: MoonlightStore, pin: String) async throws -> PairingManager.Result {
        let c = try client(store)
        let info = try await c.serverInfo()
        let r = try await PairingManager(http: c, identity: try store.identity()).pair(serverInfo: info, pin: pin)
        if r.state == .paired, let der = r.serverCertDER { try store.saveCert(ip, der: der) }
        return r
    }

    // MARK: fluxo feliz

    func testPairListAppsCoverArtAndLaunchCommands() async throws {
        let store = openStore()
        XCTAssertTrue(store.addHost(ip))
        let before = try await client(store).serverInfo()
        XCTAssertFalse(before.pairStatus)
        XCTAssertEqual(before.hostname, "MOCK-APOLLO")
        XCTAssertTrue(before.looksLikeApollo)
        XCTAssertEqual(before.httpsPort, Int(mock.httpsPort))

        mock.pin = "4821"
        let r = try await pair(store, pin: "4821")
        XCTAssertEqual(r.state, .paired, r.step)
        XCTAssertEqual(r.serverCertDER, mock.certDER, "o certificado fixado é o do servidor")
        XCTAssertEqual(mock.paired.count, 1)
        XCTAssertTrue(store.paired(ip))

        let c = try client(store)
        let after = try await c.serverInfo()
        XCTAssertTrue(after.pairStatus, "com o certificado fixado o serverinfo vai por HTTPS e o PC confirma o pareamento")
        let apps = try await c.appList()
        XCTAssertEqual(apps.map(\.appName), ["Desktop", "Steam Big Picture"])
        let art = try await c.boxArt(appId: apps[0].appId)
        XCTAssertEqual([UInt8](art), MockApolloServer.png)

        // launch/resume/cancel: preparados e testados, sem streaming nesta fase.
        let p = LaunchParameters(appId: apps[0].appId, appUUID: apps[0].appUUID, width: 1920, height: 1080, fps: 60,
                                 riKey: try StormCrypto.random(16), riKeyId: 7, localAudio: false, coreQuery: "&corever=1")
        let l = try await c.launch(.launch, p)
        XCTAssertTrue(l.accepted); XCTAssertEqual(l.rtspSessionURL, "rtsp://127.0.0.1:48010")
        let v1 = try await c.serverInfo().currentGame
        XCTAssertEqual(v1, 881448767)
        let v2 = try await c.launch(.resume, p).accepted
        XCTAssertTrue(v2)
        let v3 = try await c.cancel()
        XCTAssertTrue(v3)
        let v4 = try await c.serverInfo().currentGame
        XCTAssertEqual(v4, 0)
        let reqs = mock.requests
        XCTAssertTrue(reqs.contains("http /pair") && reqs.contains("https /pair"), "\(reqs)")
        XCTAssertTrue(reqs.contains("https /applist") && reqs.contains("https /appasset") && reqs.contains("https /launch"))
    }

    // MARK: falhas do pareamento

    func testWrongPinIsDetectedAndNothingIsPinned() async throws {
        let store = openStore()
        mock.pin = "1111"
        let r = try await pair(store, pin: "4821")
        XCTAssertEqual(r.state, .pinWrong)
        XCTAssertNil(r.serverCertDER)
        XCTAssertFalse(store.paired(ip))
        XCTAssertTrue(mock.paired.isEmpty)
        XCTAssertTrue(mock.requests.contains("http /unpair"), "PIN errado desfaz o pareamento no servidor, como o Android")
    }

    func testCancelWhileWaitingForPin() async throws {
        let store = openStore()
        mock.pin = nil                                                  // o "usuário" não digita o PIN
        let c = try client(store)
        let info = try await c.serverInfo()
        let id = try store.identity()
        let task = Task { try await PairingManager(http: c, identity: id).pair(serverInfo: info, pin: "4821") }
        try await Task.sleep(nanoseconds: 400_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("deveria ter sido cancelado")
        } catch {
            XCTAssertEqual(error as? NvHTTPError, .cancelled)
        }
        XCTAssertNil(c.pinnedServerCertDER, "cancelar não deixa certificado fixado")
        XCTAssertFalse(store.paired(ip))
    }

    func testAnotherClientAlreadyPairing() async throws {
        mock.behavior = .anotherClientPairing
        let r = try await pair(openStore(), pin: "4821")
        XCTAssertEqual(r.state, .alreadyInProgress)
    }

    // MARK: rede

    func testServerUnavailableFailsFastWithClearError() async throws {
        mock.stop()
        let store = openStore()
        let start = Date()
        do {
            _ = try await client(store).serverInfo()
            XCTFail("sem servidor não pode haver resposta")
        } catch let e as NvHTTPError {
            guard case .unreachable = e else { return XCTFail("esperava unreachable, veio \(e)") }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 4.5, "porta fechada falha na hora, como o OkHttp")
    }

    /// Tempo de leitura: o NvHTTPClient usa 7 s (READ_TIMEOUT do Android); aqui o transporte é chamado com 1 s
    /// para o teste ser rápido. A constante é conferida à parte.
    func testReadTimeoutWhenServerStalls() async throws {
        XCTAssertEqual(NvHTTPClient.readTimeout, 7.0)
        XCTAssertEqual(NvHTTPClient.longConnectTimeout, 5.0)
        XCTAssertEqual(NvHTTPClient.shortConnectTimeout, 3.0)
        mock.stallServerInfo = true
        let req = NvRequest(scheme: .http, host: ip, port: Int(mock.httpPort),
                            target: HTTPWire.target(path: "serverinfo", query: nil, deviceName: "t", uniqueId: "u"),
                            connectTimeout: 3, readTimeout: 1)
        do {
            _ = try await NWHTTPTransport().perform(req, tls: nil)
            XCTFail("o servidor não respondeu; deveria esgotar o tempo")
        } catch let e as NvHTTPError {
            guard case .timeout = e else { return XCTFail("esperava timeout, veio \(e)") }
        }
    }

    // MARK: certificado e persistência

    func testReinstalledServerWithNewCertificateIsDetected() async throws {
        let store = openStore()
        mock.pin = "4821"
        let v5 = try await pair(store, pin: "4821").state
        XCTAssertEqual(v5, .paired)
        try mock.reinstall(certPEM: try TestResources.testKey("server2.crt.pem"), keyDER: try TestResources.testKey("server2.key.der"))
        let c = try client(store)
        // serverinfo cai para HTTP e mostra "não pareado" (NvHTTP.getServerInfo), sem aceitar o certificado novo.
        let v6 = try await c.serverInfo().pairStatus
        XCTAssertFalse(v6)
        do {
            _ = try await c.appList()
            XCTFail("certificado diferente do fixado não pode ser aceito")
        } catch {
            XCTAssertEqual(error as? NvHTTPError, .certificateMismatch)
        }
        // Parear de novo fixa o certificado novo.
        mock.pin = "2468"
        let r = try await pair(store, pin: "2468")
        XCTAssertEqual(r.state, .paired)
        XCTAssertEqual(store.cert(ip), mock.certDER)
        let v7 = try await client(store).serverInfo().pairStatus
        XCTAssertTrue(v7)
    }

    func testServerRestartKeepsPairing() async throws {
        let store = openStore()
        mock.pin = "4821"
        let v8 = try await pair(store, pin: "4821").state
        XCTAssertEqual(v8, .paired)
        try mock.restart()
        let v9 = try await client(store).serverInfo().pairStatus
        XCTAssertTrue(v9)
        let v10 = try await client(store).appList().count
        XCTAssertEqual(v10, 2)
    }

    func testReopeningTheAppKeepsIdentityHostsAndPairing() async throws {
        let first = openStore()
        first.addHost(ip)
        mock.pin = "4821"
        let v11 = try await pair(first, pin: "4821").state
        XCTAssertEqual(v11, .paired)
        let uid = first.uniqueId(), cert = try first.identity().certPEM

        let reopened = openStore()
        XCTAssertEqual(reopened.hosts(), [ip])
        XCTAssertEqual(reopened.uniqueId(), uid)
        XCTAssertEqual(try reopened.identity().certPEM, cert, "mesma identidade do cliente: o PC continua reconhecendo o celular")
        XCTAssertTrue(reopened.paired(ip))
        let v12 = try await client(reopened).serverInfo().pairStatus
        XCTAssertTrue(v12)
    }

    func testRemoveHostThenPairAgain() async throws {
        let store = openStore()
        store.addHost(ip)
        mock.pin = "4821"
        let v13 = try await pair(store, pin: "4821").state
        XCTAssertEqual(v13, .paired)
        try store.removeHost(ip)
        XCTAssertEqual(store.hosts(), [])
        XCTAssertFalse(store.paired(ip))
        let v14 = try await client(store).serverInfo().pairStatus
        XCTAssertFalse(v14, "sem certificado fixado o app não usa HTTPS")
        store.addHost(ip)
        let v15 = try await pair(store, pin: "4821").state
        XCTAssertEqual(v15, .paired)
        let v16 = try await client(store).serverInfo().pairStatus
        XCTAssertTrue(v16)
    }

    func testUnpairOnServerSide() async throws {
        let store = openStore()
        mock.pin = "4821"
        let v17 = try await pair(store, pin: "4821").state
        XCTAssertEqual(v17, .paired)
        let c = try client(store)
        try await c.unpair()
        XCTAssertTrue(mock.paired.isEmpty)
        // O PC respondeu 401 no HTTPS -> NvHTTP cai para HTTP e o PC aparece como não pareado.
        let v18 = try await c.serverInfo().pairStatus
        XCTAssertFalse(v18)
        do { _ = try await c.appList(); XCTFail("applist sem pareamento") } catch {
            guard case .hostResponse(401, _)? = error as? NvHTTPError else { return XCTFail("esperava 401, veio \(error)") }
        }
    }
}

/// Revisão da Fase 3, item 7 e B13 (contra o servidor SIMULADO; o comportamento real do Apollo está no teste físico).
final class UnpairAndCertificateReviewTests: XCTestCase {
    private var mock: MockApolloServer!
    private var defaults: UserDefaults!
    private var suite: String!
    private var secrets: InMemorySecretStore!
    private let ip = "127.0.0.1"

    override func setUpWithError() throws {
        mock = try MockApolloServer(certPEM: try TestResources.testKey("server.crt.pem"), keyDER: try TestResources.testKey("server.key.der"))
        try mock.start()
        suite = "stormvr.review.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        secrets = InMemorySecretStore()
    }

    override func tearDown() {
        mock?.stop()
        defaults?.removePersistentDomain(forName: suite)
    }

    private func store() -> MoonlightStore { MoonlightStore(defaults: defaults, secrets: secrets) }

    private func client(_ s: MoonlightStore, _ host: String? = nil) throws -> NvHTTPClient {
        let h = host ?? ip
        return NvHTTPClient(host: ip, httpPort: Int(mock.httpPort), uniqueId: s.uniqueId(), identity: try s.identity(),
                            pinnedServerCertDER: s.cert(h))
    }

    private func pairNow(_ s: MoonlightStore, as host: String? = nil) async throws {
        mock.pin = "4821"
        let c = try client(s, host)
        let info = try await c.serverInfo()
        let r = try await PairingManager(http: c, identity: try s.identity()).pair(serverInfo: info, pin: "4821")
        XCTAssertEqual(r.state, .paired)
        try s.saveCert(host ?? ip, der: try XCTUnwrap(r.serverCertDER))
    }

    /// Apollo real: `/unpair` dá 404. O app NÃO pode dizer que despareou, NÃO apaga o pareamento local e orienta o painel.
    func testApolloWithoutUnpairKeepsLocalPairingAndGuidesToThePanel() async throws {
        mock.supportsUnpair = false
        let s = store()
        try await pairNow(s)
        let outcome = try await client(s).revokeThisClient()
        XCTAssertEqual(outcome, .unsupportedByServer)
        XCTAssertFalse(PairingGuidance.clearsLocalPairing(outcome))
        XCTAssertEqual(mock.paired.count, 1, "o PC continua reconhecendo o celular")
        XCTAssertTrue(s.paired(ip), "nada é apagado neste celular sem confirmação do PC")
        let msg = PairingGuidance.unpairMessage(outcome, deviceName: "iPhone12,8")
        XCTAssertTrue(msg.contains("Gerenciamento de Dispositivos"), msg)
        XCTAssertTrue(msg.contains("iPhone12,8"), msg)
        XCTAssertFalse(msg.contains("Endereço não encontrado"), msg)
        let still = try await client(s).serverInfo().pairStatus
        XCTAssertTrue(still)
    }

    /// Servidor com `/unpair`: revogação confirmada pelo serverinfo HTTPS depois do pedido (como o Moonlight oficial).
    func testUnpairIsConfirmedByTheServerBeforeClearingLocalPairing() async throws {
        let s = store()
        try await pairNow(s)
        let outcome = try await client(s).revokeThisClient()
        XCTAssertEqual(outcome, .revoked)
        XCTAssertTrue(mock.paired.isEmpty)
        XCTAssertTrue(PairingGuidance.clearsLocalPairing(outcome))
    }

    /// "O PC não reconhece mais este celular": aparelho apagado no painel → 401 no HTTPS, com o MESMO certificado do PC.
    func testDeviceRemovedInPanelIsDistinguishedFromCertificateChange() async throws {
        let s = store()
        try await pairNow(s)
        mock.removeClientsInPanel()
        let c = try client(s)
        let paired = try await c.serverInfo().pairStatus
        XCTAssertFalse(paired)
        XCTAssertEqual(c.lastTrust, .clientNotRecognized)
        XCTAssertTrue(PairingGuidance.trustWarning(c.lastTrust).contains("painel"))
        let outcome = try await client(s).revokeThisClient()
        XCTAssertEqual(outcome, .notPairedOnServer)
    }

    /// B13: certificado do PC trocado. Detectado, NÃO aceito, nada é revogado, o certificado antigo fica até um novo
    /// pareamento por PIN, e outro PC salvo no celular não é afetado.
    func testServerCertificateChangeIsDetectedNotAcceptedAndOtherHostsKeepTheirPairing() async throws {
        let s = store()
        try await pairNow(s)
        let oldCert = try XCTUnwrap(s.cert(ip))
        try s.saveCert("10.0.0.99", der: [0x30, 0x03, 0x02, 0x01, 0x01])     // "outro PC" salvo neste celular
        let identity = try s.identity().certPEM

        try mock.reinstall(certPEM: try TestResources.testKey("server2.crt.pem"), keyDER: try TestResources.testKey("server2.key.der"))
        let c = try client(s)
        let paired = try await c.serverInfo().pairStatus
        XCTAssertFalse(paired)
        XCTAssertEqual(c.lastTrust, .serverCertificateChanged)
        XCTAssertTrue(PairingGuidance.trustWarning(c.lastTrust).contains("certificado"))
        let outcome = try await client(s).revokeThisClient()
        XCTAssertEqual(outcome, .serverCertificateChanged)
        XCTAssertFalse(PairingGuidance.clearsLocalPairing(outcome))
        XCTAssertEqual(s.cert(ip), oldCert, "o certificado novo não é aceito sozinho")
        do { _ = try await c.appList(); XCTFail("certificado novo aceito sem pareamento") } catch {
            XCTAssertEqual(error as? NvHTTPError, .certificateMismatch)
        }

        try await pairNow(s)                                                     // novo pareamento por PIN
        XCTAssertEqual(s.cert(ip), mock.certDER)
        XCTAssertNotEqual(s.cert(ip), oldCert)
        XCTAssertEqual(s.cert("10.0.0.99"), [0x30, 0x03, 0x02, 0x01, 0x01], "outro PC não é afetado")
        XCTAssertEqual(try s.identity().certPEM, identity, "a identidade do celular não muda")
        let v = try await client(s).serverInfo().pairStatus
        XCTAssertTrue(v)
    }

    /// Apagar o pareamento local de um PC não mexe em outro PC nem na identidade do celular.
    func testLocalForgetAffectsOnlyThatHost() throws {
        let s = store()
        s.addHost("10.0.0.1"); s.addHost("10.0.0.2")
        try s.saveCert("10.0.0.1", der: [1]); try s.saveCert("10.0.0.2", der: [2])
        let id = try s.identity().certPEM
        try s.forgetCert("10.0.0.1")
        XCTAssertFalse(s.paired("10.0.0.1"))
        XCTAssertTrue(s.paired("10.0.0.2"))
        try s.removeHost("10.0.0.2")
        XCTAssertEqual(s.hosts(), ["10.0.0.1"])
        XCTAssertEqual(try s.identity().certPEM, id)
    }

    func testOutcomeWithoutLocalPairing() async throws {
        let s = store()
        let o = try await client(s).revokeThisClient()
        XCTAssertEqual(o, .noLocalPairing)
        XCTAssertFalse(PairingGuidance.clearsLocalPairing(o))
    }
}

/// Persistência do MoonlightStore (sem rede).
final class MoonlightStoreTests: XCTestCase {
    func testHostsUniqueIdAndCertificates() throws {
        let suite = "stormvr.store.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = MoonlightStore(defaults: d, secrets: InMemorySecretStore())
        XCTAssertTrue(s.addHost(" 192.168.0.10 "))
        XCTAssertFalse(s.addHost("192.168.0.10"))
        XCTAssertFalse(s.addHost("a,b")); XCTAssertFalse(s.addHost(""))
        XCTAssertTrue(s.addHost("192.168.0.11"))
        XCTAssertEqual(s.hosts(), ["192.168.0.10", "192.168.0.11"])
        XCTAssertEqual(d.string(forKey: "hosts"), "192.168.0.10,192.168.0.11", "mesmo formato do Android")

        let uid = s.uniqueId()
        XCTAssertEqual(uid.count, 16)
        XCTAssertTrue(uid.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertEqual(s.uniqueId(), uid)

        try s.saveCert("192.168.0.10", der: [1, 2, 3])
        XCTAssertTrue(s.paired("192.168.0.10")); XCTAssertFalse(s.paired("192.168.0.11"))
        try s.removeHost("192.168.0.10")
        XCTAssertFalse(s.paired("192.168.0.10"))
        XCTAssertEqual(s.hosts(), ["192.168.0.11"])
    }
}
