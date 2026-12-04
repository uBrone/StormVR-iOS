import Network
import StormCore
import XCTest

/// Receptor UDP de TESTE (não é o driver): grava os datagramas e, se configurado, responde como o driver faz com
/// controles (`SendCmdTo`: KbtCommand para a porta de origem).
final class UDPTestReceiver {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "udp-test-receiver")
    private let lock = NSLock()
    private var datagrams: [[UInt8]] = []
    private var conns: [NWConnection] = []
    var reply: [UInt8]?
    private(set) var port: UInt16 = 0

    init(port: UInt16 = 0) throws {
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true
        listener = try NWListener(using: params, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
    }

    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { st in if case .ready = st { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self = self else { return }
            self.lock.lock(); self.conns.append(c); self.lock.unlock()
            c.start(queue: self.queue)
            self.receive(c)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let p = listener.port?.rawValue else { return false }
        port = p
        return true
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self = self else { return }
            if let d = data, !d.isEmpty {
                self.lock.lock(); self.datagrams.append([UInt8](d)); let r = self.reply; self.lock.unlock()
                if let r = r { c.send(content: Data(r), completion: .contentProcessed { _ in }) }
            }
            if error == nil { self.receive(c) }
        }
    }

    var received: [[UInt8]] { lock.lock(); defer { lock.unlock() }; return datagrams }

    func stop() { listener.cancel(); lock.lock(); conns.forEach { $0.cancel() }; lock.unlock() }
}

func waitUntil(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end { if cond() { return true }; Thread.sleep(forTimeInterval: 0.02) }
    return cond()
}

final class PCLinkTests: XCTestCase {
    private var head: UDPTestReceiver!, hand: UDPTestReceiver!, right: UDPTestReceiver!, left: UDPTestReceiver!

    override func setUpWithError() throws {
        head = try UDPTestReceiver(); hand = try UDPTestReceiver(); right = try UDPTestReceiver(); left = try UDPTestReceiver()
        for r in [head!, hand!, right!, left!] { XCTAssertTrue(r.start(), "receptor UDP de teste não abriu") }
    }

    override func tearDown() { [head, hand, right, left].forEach { $0?.stop() } }

    private func makeLink() -> PCLink {
        PCLink(config: PCLink.Config(host: "127.0.0.1", headPort: head.port, handPort: hand.port, controllerPort: right.port,
                                     controllerLeftPort: left.port, deviceId: 0xCAFE_0001))
    }

    func testSendsAllPacketKindsToTheRightPortsWithSessionAndSequence() throws {
        let link = makeLink()
        link.start()
        XCTAssertTrue(waitUntil(5) { PCLink.Channel.allCases.allSatisfy { link.status(of: $0).state.isReady } }, "sockets não ficaram prontos")

        let t0 = KbtClock.nowUs()
        for k in 0..<3 { link.sendHead(quat: .identity, pos: KbtVec3(Float(k), 0, 0), timeUs: t0 + UInt64(k)) }
        link.sendHands(flags: Kbt.HandFlag.pos, left: KbtHandSide(flags: Kbt.HandSideFlag.tracked, pos: KbtVec3(-0.2, 0, -0.3)),
                       right: KbtHandSide())
        link.sendController(PCLinkDiagnostics.controllerPacket(left: false, uptimeMs: 7), left: false)
        link.sendController(PCLinkDiagnostics.controllerPacket(left: true, uptimeMs: 8), position: KbtVec3(1, 2, 3), left: true)

        XCTAssertTrue(waitUntil(5) { self.head.received.count == 3 && self.hand.received.count == 1
            && self.right.received.count == 1 && self.left.received.count == 1 })

        let heads = try head.received.map { try KbtHeadPacket.decode($0) }
        XCTAssertEqual(heads.map(\.seq), [0, 1, 2])
        XCTAssertEqual(Set(heads.map(\.session)), [link.session])
        XCTAssertEqual(link.session & 1, 1)
        XCTAssertEqual(heads.map(\.deviceId), [0xCAFE_0001, 0xCAFE_0001, 0xCAFE_0001])
        XCTAssertEqual(heads.map(\.timeUs), [t0, t0 + 1, t0 + 2])
        XCTAssertEqual(heads[2].pos, KbtVec3(2, 0, 0))

        let hp = try KbtHandPacket.decode(hand.received[0])
        XCTAssertEqual(hp.seq, 0); XCTAssertEqual(hp.session, link.session); XCTAssertEqual(hp.left.flags, 1)

        guard case .packet(let rp) = try KbtControllerDatagram.decode(right.received[0]) else { return XCTFail("esperava 42 B") }
        XCTAssertEqual(rp.flags, Kbt.Flag.calibrated); XCTAssertEqual(rp.rssi, 0); XCTAssertEqual(rp.seq, 0)
        guard case .packetP(let lp) = try KbtControllerDatagram.decode(left.received[0]) else { return XCTFail("esperava 54 B") }
        XCTAssertEqual(lp.base.flags, Kbt.Flag.calibrated | Kbt.Flag.handLeft | Kbt.Flag.pos)
        XCTAssertEqual(lp.pos, KbtVec3(1, 2, 3))

        XCTAssertTrue(waitUntil(2) { link.status(of: .head).sent == 3 })
        XCTAssertEqual(link.status(of: .head).bytesSent, 180)
        XCTAssertEqual(PCLinkDiagnostics.evidence(link.status(of: .head)), .packetSent)
        link.stop()
    }

    /// O driver responde a quem manda controle com KbtCommand SET_MODE (driver.cpp:1676-1681). Aqui um receptor de
    /// teste faz o mesmo papel; só assim a evidência sobe para "confirmado pelo driver".
    func testDriverCommandReplyIsReceivedAndCountsAsConfirmation() {
        right.reply = KbtCommand(cmd: Kbt.Command.setMode, arg0: Kbt.Channel.steamVR).encode()
        left.reply = [1, 2, 3]                                       // datagrama inválido: recebido, mas não confirma
        let link = makeLink()
        var lines: [String] = []
        let lock = NSLock()
        link.onEvent = { e in
            if case .received(let c, _) = e { lock.lock(); lines.append(PCLinkDiagnostics.logLine(c, e, port: 0)); lock.unlock() }
        }
        link.start()
        XCTAssertTrue(waitUntil(5) { link.status(of: .controllerRight).state.isReady && link.status(of: .controllerLeft).state.isReady })
        link.sendController(PCLinkDiagnostics.controllerPacket(left: false, uptimeMs: 1), left: false)
        link.sendController(PCLinkDiagnostics.controllerPacket(left: true, uptimeMs: 1), left: true)
        XCTAssertTrue(waitUntil(5) { link.status(of: .controllerRight).validCommands == 1 && link.status(of: .controllerLeft).received == 1 })
        XCTAssertEqual(link.status(of: .controllerRight).lastReceived?.command, KbtCommand(cmd: 2, arg0: 1))
        XCTAssertEqual(PCLinkDiagnostics.evidence(link.status(of: .controllerRight)), .driverConfirmed)
        XCTAssertEqual(PCLinkDiagnostics.evidence(link.status(of: .controllerLeft)), .responseReceived)
        XCTAssertNotNil(link.status(of: .controllerLeft).lastReceived?.invalidReason)
        lock.lock(); let joined = lines.joined(separator: "\n"); lock.unlock()
        XCTAssertTrue(joined.contains("SET_MODE canal=STEAMVR"), joined)
        link.stop()
    }

    func testControllerSequenceWrapsAndIsPerChannel() {
        let link = makeLink()
        link.start()
        XCTAssertTrue(waitUntil(5) { link.status(of: .controllerRight).state.isReady })
        let a = link.sendController(KbtPacket(seq: 999), left: false)
        let b = link.sendController(KbtPacket(seq: 999), left: false)
        XCTAssertEqual(try KbtPacket.decode(a).seq, 0)                 // o seq do chamador é ignorado
        XCTAssertEqual(try KbtPacket.decode(b).seq, 1)
        link.stop()
    }

    func testStoppedLinkReportsErrorsInsteadOfPretendingToSend() {
        let link = makeLink()
        link.start()
        XCTAssertTrue(waitUntil(5) { link.status(of: .head).state.isReady })
        link.stop()
        link.sendHead(quat: .identity)
        let s = link.status(of: .head)
        XCTAssertEqual(s.state, .cancelled)
        XCTAssertEqual(s.sent, 0)
        XCTAssertEqual(s.sendErrors, 1)
        XCTAssertEqual(s.lastError, "link parado")
    }

    func testInvalidConfigurationFailsWithoutOpeningSockets() {
        let link = PCLink(config: PCLink.Config(host: "   ", deviceId: 1))
        link.start()
        XCTAssertTrue(waitUntil(2) { if case .failed = link.status(of: .head).state { return true }; return false })
        XCTAssertEqual(link.status(of: .head).state, .failed("Informe o IP do PC."))
        XCTAssertFalse(link.isRunning)
    }

    func testEvidenceNeverSkipsLevels() {
        var s = PCLink.ChannelStatus()
        XCTAssertEqual(PCLinkDiagnostics.evidence(s), PCLinkDiagnostics.Evidence.none)
        s.state = .ready; XCTAssertEqual(PCLinkDiagnostics.evidence(s), .socketReady)
        s.sent = 1; XCTAssertEqual(PCLinkDiagnostics.evidence(s), .packetSent)
        s.received = 1; XCTAssertEqual(PCLinkDiagnostics.evidence(s), .responseReceived)
        s.validCommands = 1; XCTAssertEqual(PCLinkDiagnostics.evidence(s), .driverConfirmed)
        XCTAssertNotEqual(PCLinkDiagnostics.evidence(s), .physicallyValidated)   // só o usuário atesta
    }

    func testSettingsPersistDeviceIdLikeAndroid() {
        let suite = "stormvr.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = StormSettings(defaults: d)
        XCTAssertEqual(s.rateHz, 120)
        let id = s.deviceId
        XCTAssertNotEqual(id, 0)
        XCTAssertEqual(StormSettings(defaults: d).deviceId, id)               // estável depois de criado
        XCTAssertEqual(UInt32(bitPattern: Int32(truncatingIfNeeded: d.integer(forKey: "deviceId"))), id)
    }
}
