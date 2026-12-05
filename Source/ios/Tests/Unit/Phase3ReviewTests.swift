import Network
import StormCore
import StormStreaming
import XCTest

/// Testes de regressão da revisão da Fase 3 (docs/ios/historico/PHASE_3_REVIEW.md). Itens 1–5: diagnóstico do PCLink;
/// item 7: despareamento; B13: troca de certificado; descoberta automática.
final class PCLinkReviewTests: XCTestCase {
    // MARK: item 1 — rede no Acesso Pessoal por USB

    func testPersonalHotspotIsNotReportedAsCellularOnly() {
        typealias K = PCLinkDiagnostics.InterfaceKind
        XCTAssertEqual(K(type: .other, name: "bridge100"), .personalHotspot("bridge100"))
        XCTAssertEqual(K(type: .wiredEthernet, name: "bridge101"), .personalHotspot("bridge101"))
        XCTAssertEqual(K(type: .wifi, name: "en0"), .wifi)
        XCTAssertEqual(K(type: .cellular, name: "pdp_ip0"), .cellular)

        // Situação do teste A (cabo USB): rota padrão nos dados móveis + interface bridge do Acesso Pessoal.
        let usb = PCLinkDiagnostics.networkSummary(satisfied: true, interfaces: [.cellular, .personalHotspot("bridge100")])
        XCTAssertFalse(usb.contains("só dados móveis"), usb)
        XCTAssertTrue(usb.contains("Acesso Pessoal"), usb)
        XCTAssertTrue(PCLinkDiagnostics.networkSummary(satisfied: true, interfaces: [.cellular]).hasPrefix("só dados móveis"))
        XCTAssertEqual(PCLinkDiagnostics.networkSummary(satisfied: true, interfaces: [.wifi]), "Wi-Fi conectado")
        XCTAssertEqual(PCLinkDiagnostics.networkSummary(satisfied: false, interfaces: []), "sem rede")

        // R1 no aparelho: o NWPathMonitor não listou a bridge100; só a rota do canal a mostrou.
        let r1 = PCLinkDiagnostics.networkSummary(satisfied: true, interfaces: [.cellular],
                                                  channelRoutes: [.personalHotspot("bridge100")])
        XCTAssertFalse(r1.contains("só dados móveis"), r1)
        XCTAssertTrue(r1.contains("Acesso Pessoal"), r1)
        XCTAssertTrue(PCLinkDiagnostics.networkSummary(satisfied: true, interfaces: [.cellular],
                                                       channelRoutes: [.cellular]).hasPrefix("só dados móveis"))

        XCTAssertTrue(PCLinkDiagnostics.isPersonalHotspotAddress("172.20.10.2"))
        XCTAssertFalse(PCLinkDiagnostics.isPersonalHotspotAddress("172.20.10.16"))
        XCTAssertFalse(PCLinkDiagnostics.isPersonalHotspotAddress("192.168.25.26"))
        XCTAssertFalse(PCLinkDiagnostics.isPersonalHotspotAddress("172.20.10"))
    }

    // MARK: item 2 — erros repetidos agrupados

    func testRepeatedLinesAreGroupedWithCountAndTimes() {
        var log = PCLinkLog(capacity: 400)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        log.append("— início", at: t0)
        for i in 0..<180 { log.append("cabeça :5556 ERRO de envio: POSIX 49", at: t0.addingTimeInterval(1 + Double(i) * 0.016)) }
        log.append("cabeça :5556 estado: pronto", at: t0.addingTimeInterval(10))
        XCTAssertEqual(log.entries.count, 3)
        let e = log.entries[1]
        XCTAssertEqual(e.count, 180)
        XCTAssertEqual(e.first, t0.addingTimeInterval(1))
        XCTAssertEqual(e.last, t0.addingTimeInterval(1 + 179 * 0.016))
        let line = log.lines[1]
        XCTAssertTrue(line.hasSuffix("(×180)"), line)
        XCTAssertTrue(line.contains("–"), line)
        XCTAssertFalse(log.lines[0].contains("×"))

        // Mensagens iguais NÃO consecutivas não se fundem (a ordem dos fatos é preservada).
        log.append("cabeça :5556 ERRO de envio: POSIX 49", at: t0.addingTimeInterval(11))
        XCTAssertEqual(log.entries.count, 4)
    }

    func testLogIsBoundedAndSaysHowManyLinesWereDropped() {
        var log = PCLinkLog(capacity: 3)
        for i in 0..<5 { log.append("linha \(i)") }
        XCTAssertEqual(log.entries.map(\.message), ["linha 2", "linha 3", "linha 4"])
        XCTAssertEqual(log.dropped, 2)
        XCTAssertEqual(log.lines.first, "(2 linhas antigas descartadas)")
        log.removeAll()
        XCTAssertTrue(log.isEmpty); XCTAssertEqual(log.dropped, 0)
    }

    // MARK: itens 3 e 4 — erro ativo x histórico, estado do canal na falha

    func testActiveErrorClearsOnRecoveryButHistoryStays() {
        var s = PCLink.ChannelStatus()
        s.state = .ready
        let t1 = Date(timeIntervalSince1970: 100), t2 = Date(timeIntervalSince1970: 105)
        for _ in 0..<3 { s.noteSendError("POSIX 49: sem endereço", at: t1) }
        XCTAssertEqual(s.activeError, "POSIX 49: sem endereço")
        XCTAssertEqual(s.consecutiveSendErrors, 3)
        XCTAssertTrue(s.stateDescription.contains("envios estão falhando (3 seguidos)"), s.stateDescription)
        XCTAssertNotEqual(s.stateDescription, PCLink.SocketState.ready.description, "não pode dizer só 'pronto' durante a falha")

        s.noteSendSuccess(PCLink.SentInfo(kind: "cabeça", size: 60, seq: 1, timeUs: nil, synthetic: true), bytes: 60, at: t2)
        XCTAssertNil(s.activeError)
        XCTAssertEqual(s.lastError, "POSIX 49: sem endereço")
        XCTAssertEqual(s.lastErrorAt, t1)
        XCTAssertEqual(s.recoveredAt, t2)
        XCTAssertEqual(s.consecutiveSendErrors, 0)
        XCTAssertEqual(s.sendErrors, 3)
        XCTAssertEqual(s.stateDescription, PCLink.SocketState.ready.description)

        let lines = PCLinkDiagnostics.statusLines(.head, s, evidence: .packetSent, declared: false)
        XCTAssertTrue(lines.joined().contains("já resolvido"), lines.joined())
        XCTAssertFalse(lines.joined().contains("EM VIGOR"))

        s.noteError("aguardando rede", at: t2)
        XCTAssertNil(s.recoveredAt)
        XCTAssertTrue(PCLinkDiagnostics.statusLines(.head, s, evidence: .packetSent, declared: false).joined().contains("EM VIGOR"))
    }

    /// Canal real: o PC "some" (porta fechada) e volta. Os envios falham ou se perdem, e depois a resposta do driver
    /// volta a chegar NO MESMO link (a recepção é rearmada) e o erro deixa de estar em vigor.
    func testReceptionAndErrorStateRecoverAfterThePeerComesBack() throws {
        let head = try UDPTestReceiver(), hand = try UDPTestReceiver(), left = try UDPTestReceiver()
        var right = try UDPTestReceiver()
        for r in [head, hand, right, left] { XCTAssertTrue(r.start()) }
        defer { [head, hand, left].forEach { $0.stop() } }
        let port = right.port
        let link = PCLink(config: PCLink.Config(host: "127.0.0.1", headPort: head.port, handPort: hand.port, controllerPort: port,
                                                controllerLeftPort: left.port, deviceId: 7))
        link.start()
        defer { link.stop() }
        XCTAssertTrue(waitUntil(5) { link.status(of: .controllerRight).state.isReady })

        right.stop()                                      // "driver" fora do ar: ICMP porta inalcançável
        for _ in 0..<20 {
            link.sendController(PCLinkDiagnostics.controllerPacket(left: false, uptimeMs: 1), left: false)
            Thread.sleep(forTimeInterval: 0.05)
        }

        right = try UDPTestReceiver(port: port)           // "driver" de volta, respondendo SET_MODE
        right.reply = KbtCommand(cmd: Kbt.Command.setMode, arg0: Kbt.Channel.steamVR).encode()
        XCTAssertTrue(right.start(), "não reabriu a porta \(port)")
        defer { right.stop() }
        XCTAssertTrue(waitUntil(10) {
            link.sendController(PCLinkDiagnostics.controllerPacket(left: false, uptimeMs: 2), left: false)
            Thread.sleep(forTimeInterval: 0.05)
            return link.status(of: .controllerRight).validCommands >= 1
        }, "a resposta do driver não voltou a ser recebida: \(link.status(of: .controllerRight))")
        XCTAssertTrue(waitUntil(3) { link.status(of: .controllerRight).activeError == nil })
    }

    // MARK: item 5 — histórico limitado de sessões

    func testSessionHistoryIsBoundedPersistedAndNewestFirst() {
        let suite = "stormvr.pclink.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let h = PCLinkSessionHistory(defaults: d)
        XCTAssertEqual(PCLinkSessionHistory.reportLines(h.records), ["(nenhuma sessão anterior registrada)"])
        for i in 0..<7 {
            h.add(PCLinkSessionRecord(started: Date(timeIntervalSince1970: Double(i * 100)), ended: Date(timeIntervalSince1970: Double(i * 100 + 50)),
                                      reason: "sessão \(i)", summary: ["cabeça: enviados=\(i)"],
                                      tail: (0..<60).map { "l\($0)" }))
        }
        let again = PCLinkSessionHistory(defaults: d).records       // "abrir o app de novo"
        XCTAssertEqual(again.count, PCLinkSessionHistory.maxSessions)
        XCTAssertEqual(again.map(\.reason), ["sessão 2", "sessão 3", "sessão 4", "sessão 5", "sessão 6"])
        XCTAssertEqual(again.last?.tail.count, PCLinkSessionHistory.maxTailLines)
        XCTAssertEqual(again.last?.tail.last, "l59")
        let report = PCLinkSessionHistory.reportLines(again)
        XCTAssertTrue(report[0].contains("sessão 6"), report[0])
        XCTAssertTrue(report.contains { $0.contains("sessão 2") })
        h.clear()
        XCTAssertTrue(h.records.isEmpty)
    }

    func testLogMessageCarriesNoTimestampAndLogLineDoes() {
        let e = PCLink.Event.sendFailed(.head, "POSIX 49")
        let m = PCLinkDiagnostics.logMessage(.head, e, port: 5556)
        XCTAssertTrue(m.text.hasSuffix("ERRO de envio: POSIX 49"), m.text)
        XCTAssertFalse(m.text.first?.isNumber ?? true)
        let line = PCLinkDiagnostics.logLine(.head, e, port: 5556)
        XCTAssertTrue(line.hasSuffix(m.text))
        XCTAssertTrue(line.first?.isNumber ?? false, line)
    }
}

final class PCDiscoveryTests: XCTestCase {
    func testIPv4IsExtractedFromResolvedEndpoints() {
        XCTAssertEqual(PCDiscovery.ipv4(.hostPort(host: .ipv4(IPv4Address("192.168.25.26")!), port: 47989)), "192.168.25.26")
        XCTAssertEqual(PCDiscovery.ipv4(.hostPort(host: .ipv6(IPv6Address("::ffff:172.20.10.2")!), port: 47989)), "172.20.10.2")
        XCTAssertNil(PCDiscovery.ipv4(.hostPort(host: .ipv6(IPv6Address("fe80::1")!), port: 47989)))
        XCTAssertNil(PCDiscovery.ipv4(.hostPort(host: .name("pc.local", nil), port: 47989)))
        XCTAssertNil(PCDiscovery.ipv4(.service(name: "PC", type: "_nvstream._tcp", domain: "local.", interface: nil)))
        XCTAssertEqual(PCDiscovery.serviceType, "_nvstream._tcp")
    }

    func testDiscoveryErrorsSeenOnDeviceHaveGuidance() {
        let denied = PCDiscovery.describe(.dns(-65570))
        XCTAssertTrue(denied.contains("Rede Local"), denied)
        let defunct = PCDiscovery.describe(.dns(-65569))   // R5c: permissão desligada com o app aberto
        XCTAssertTrue(defunct.contains("Rede Local"), defunct)
        XCTAssertTrue(defunct.contains("cadastro por IP"), defunct)
        XCTAssertFalse(defunct.contains("65569"), defunct)
    }

    func testDefunctBrowserIsRecreatedAFewTimesThenGivesUp() {
        XCTAssertTrue(PCDiscovery.isDefunct(.dns(-65569)))
        XCTAssertFalse(PCDiscovery.isDefunct(.dns(-65570)))
        XCTAssertFalse(PCDiscovery.isDefunct(.posix(.ECONNREFUSED)))
        XCTAssertEqual((1...PCDiscovery.maxRetries).compactMap { PCDiscovery.retryDelay(attempt: $0) }, [1, 2, 4])
        XCTAssertNil(PCDiscovery.retryDelay(attempt: PCDiscovery.maxRetries + 1))
        XCTAssertNil(PCDiscovery.retryDelay(attempt: 0))
    }

    func testFoundListIsSortedByName() {
        let l = PCDiscovery.sorted([.init(serviceName: "zeta", ipv4: nil), .init(serviceName: "Alfa", ipv4: "1.2.3.4")])
        XCTAssertEqual(l.map(\.serviceName), ["Alfa", "zeta"])
    }
}

/// B13 isolado: uma segunda instância do Apollo no mesmo PC, em outra porta, tem pareamento separado.
final class HostAddressTests: XCTestCase {
    func testHostPortParsingLikeMoonlight() {
        XCTAssertEqual(MoonlightStore.splitHostPort("192.168.0.10")?.host, "192.168.0.10")
        XCTAssertEqual(MoonlightStore.splitHostPort("192.168.0.10")?.port, 47989)
        XCTAssertEqual(MoonlightStore.splitHostPort("192.168.0.10:48989")?.port, 48989)
        XCTAssertEqual(MoonlightStore.splitHostPort("[fe80::1]:48989")?.host, "fe80::1")
        XCTAssertEqual(MoonlightStore.splitHostPort("[fe80::1]:48989")?.port, 48989)
        XCTAssertEqual(MoonlightStore.splitHostPort("fe80::1")?.port, 47989)
        XCTAssertNil(MoonlightStore.splitHostPort("192.168.0.10:0"))
        XCTAssertNil(MoonlightStore.splitHostPort("192.168.0.10:70000"))
        XCTAssertNil(MoonlightStore.splitHostPort("192.168.0.10:abc"))
        XCTAssertNil(MoonlightStore.splitHostPort(":48989"))
        XCTAssertNil(MoonlightStore.splitHostPort(""))
    }

    func testEachAddressKeepsItsOwnPinnedCertificate() throws {
        let suite = "stormvr.addr.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = MoonlightStore(defaults: d, secrets: InMemorySecretStore())
        XCTAssertTrue(s.addHost("192.168.0.10"))
        XCTAssertTrue(s.addHost("192.168.0.10:48989"))
        XCTAssertFalse(s.addHost("192.168.0.10:99999"))
        try s.saveCert("192.168.0.10", der: [1]); try s.saveCert("192.168.0.10:48989", der: [2])
        let main = try s.client(for: "192.168.0.10"), test = try s.client(for: "192.168.0.10:48989")
        XCTAssertEqual(main.httpPort, 47989); XCTAssertEqual(main.pinnedServerCertDER, [1])
        XCTAssertEqual(test.httpPort, 48989); XCTAssertEqual(test.pinnedServerCertDER, [2])
        XCTAssertEqual(test.host, "192.168.0.10")
        try s.forgetCert("192.168.0.10:48989")
        XCTAssertTrue(s.paired("192.168.0.10"), "apagar a instância de teste não mexe no Apollo principal")
    }

    func testDiscoveredAddressIncludesNonDefaultPort() {
        XCTAssertEqual(PCDiscovery.Found(serviceName: "PC", ipv4: "192.168.0.10", port: 47989).address, "192.168.0.10")
        XCTAssertEqual(PCDiscovery.Found(serviceName: "B13", ipv4: "192.168.0.10", port: 48989).address, "192.168.0.10:48989")
        XCTAssertNil(PCDiscovery.Found(serviceName: "PC", ipv4: nil, port: 47989).address)
    }
}
