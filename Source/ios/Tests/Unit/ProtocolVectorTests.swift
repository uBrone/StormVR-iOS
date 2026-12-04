import StormCore
import XCTest

/// Compatibilidade binária com o driver: os vetores de Tests/Golden/protocol_vectors.json são conferidos no CI contra
/// o `protocol.h` ORIGINAL (protocol_harness.cpp). Aqui o código Swift precisa produzir e ler os MESMOS bytes.
final class ProtocolVectorTests: XCTestCase {
    private var doc: [String: Any]!
    override func setUpWithError() throws { doc = try TestResources.json("protocol_vectors") }

    // MARK: helpers de leitura dos campos

    /// Inteiro sem sinal; campos u64 vêm como texto decimal no JSON (sem perda de precisão).
    private func n(_ f: [String: Any], _ k: String) -> UInt64 {
        if let s = f[k] as? String { return UInt64(s)! }
        let v = f[k] as! NSNumber
        return v.int64Value < 0 ? UInt64(bitPattern: v.int64Value) : v.uint64Value
    }
    private func i(_ f: [String: Any], _ k: String) -> Int64 { (f[k] as! NSNumber).int64Value }
    private func fl(_ s: String) -> Float { Float(bitPattern: UInt32(s.dropFirst(2), radix: 16)!) }
    private func v3(_ f: [String: Any], _ k: String) -> KbtVec3 { let a = f[k] as! [String]; return KbtVec3(fl(a[0]), fl(a[1]), fl(a[2])) }
    private func q4(_ f: [String: Any], _ k: String) -> KbtQuat { let a = f[k] as! [String]; return KbtQuat(w: fl(a[0]), x: fl(a[1]), y: fl(a[2]), z: fl(a[3])) }

    private func side(_ s: [String: Any]) -> KbtHandSide {
        let r = s["reserved"] as! [NSNumber]
        return KbtHandSide(flags: UInt8(n(s, "flags")), pos: v3(s, "pos"), aim: v3(s, "aim"), ratio: fl(s["ratio"] as! String),
                           reserved: (r[0].uint8Value, r[1].uint8Value, r[2].uint8Value))
    }

    private func basePacket(_ f: [String: Any], prefix p: String = "") -> KbtPacket {
        KbtPacket(seq: UInt16(n(f, p + "seq")), buttons: UInt16(n(f, p + "buttons")), joyX: UInt16(n(f, p + "joyX")),
                  joyY: UInt16(n(f, p + "joyY")), rpy: v3(f, p + "rpy"), gyro: v3(f, p + "gyro"),
                  uptimeMs: UInt32(n(f, p + "uptimeMs")), rssi: Int8(i(f, p + "rssi")), flags: UInt8(n(f, p + "flags")))
    }

    /// Monta o pacote Swift a partir dos campos, codifica, e também decodifica os bytes de referência e recodifica.
    private func encodeAndRoundTrip(_ type: String, _ f: [String: Any], _ ref: [UInt8]) throws -> [UInt8] {
        switch type {
        case "KbtPacket":
            XCTAssertEqual(n(f, "magic"), UInt64(Kbt.magic))
            XCTAssertEqual(try KbtPacket.decode(ref).encode(), ref)
            return basePacket(f).encode()
        case "KbtPacketQ":
            XCTAssertEqual(n(f, "magic"), UInt64(Kbt.magicQ))
            XCTAssertEqual(try KbtPacketQ.decode(ref).encode(), ref)
            return KbtPacketQ(seq: UInt16(n(f, "seq")), buttons: UInt16(n(f, "buttons")), joyX: UInt16(n(f, "joyX")), joyY: UInt16(n(f, "joyY")),
                              quat: q4(f, "quat"), gyro: v3(f, "gyro"), uptimeMs: UInt32(n(f, "uptimeMs")), rssi: Int8(i(f, "rssi")),
                              flags: UInt8(n(f, "flags"))).encode()
        case "KbtPacketP":
            XCTAssertEqual(try KbtPacketP.decode(ref).encode(), ref)
            return KbtPacketP(base: basePacket(f, prefix: "base."), pos: v3(f, "pos")).encode()
        case "KbtCommand":
            let a = f["arg"] as! [NSNumber]
            let decoded = try KbtCommand.decode(ref)
            XCTAssertEqual(decoded.encode(), ref)
            return KbtCommand(cmd: UInt8(n(f, "cmd")), arg0: a[0].uint8Value, arg1: a[1].uint8Value, arg2: a[2].uint8Value).encode()
        case "KbtHeadPacket":
            XCTAssertEqual(try KbtHeadPacket.decode(ref).encode(), ref)
            return KbtHeadPacket(deviceId: UInt32(n(f, "deviceId")), session: UInt32(n(f, "session")), seq: UInt32(n(f, "seq")),
                                 timeUs: n(f, "timeUs"), flags: UInt16(n(f, "flags")), trackingMode: UInt8(n(f, "trackingMode")),
                                 reserved: UInt8(n(f, "reserved")), quat: q4(f, "quat"), recenterCount: UInt32(n(f, "recenterCount")),
                                 pos: v3(f, "pos")).encode()
        case "KbtHandPacket":
            XCTAssertEqual(try KbtHandPacket.decode(ref).encode(), ref)
            let s = f["side"] as! [[String: Any]]
            return KbtHandPacket(deviceId: UInt32(n(f, "deviceId")), session: UInt32(n(f, "session")), seq: UInt32(n(f, "seq")),
                                 timeUs: n(f, "timeUs"), flags: UInt16(n(f, "flags")), reserved: UInt16(n(f, "reserved")),
                                 left: side(s[0]), right: side(s[1])).encode()
        case "KbtBlePacket":
            XCTAssertEqual(try KbtBlePacket.decode(ref).encode(), ref)
            return KbtBlePacket(buttons: UInt16(n(f, "buttons")), joyX: UInt16(n(f, "joyX")), joyY: UInt16(n(f, "joyY")),
                                roll100: Int16(i(f, "roll100")), pitch100: Int16(i(f, "pitch100")), yaw100: Int16(i(f, "yaw100")),
                                flags: UInt8(n(f, "flags")), seq: UInt8(n(f, "seq"))).encode()
        case "KbtBlePacketQ":
            XCTAssertEqual(try KbtBlePacketQ.decode(ref).encode(), ref)
            return KbtBlePacketQ(buttons: UInt16(n(f, "buttons")), joyX: UInt16(n(f, "joyX")), joyY: UInt16(n(f, "joyY")),
                                 qw: Int16(i(f, "qw")), qx: Int16(i(f, "qx")), qy: Int16(i(f, "qy")), qz: Int16(i(f, "qz")),
                                 flags: UInt8(n(f, "flags")), seq: UInt8(n(f, "seq")), t16: UInt16(n(f, "t16"))).encode()
        default:
            XCTFail("tipo desconhecido \(type)"); return []
        }
    }

    // MARK: testes

    func testEveryGoldenVectorEncodesAndDecodesBitExactly() throws {
        let vectors = try XCTUnwrap(doc["vectors"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(vectors.count, 18)
        var types = Set<String>()
        for v in vectors {
            let type = v["type"] as! String, name = v["name"] as! String
            types.insert(type)
            let ref = [UInt8](hex: v["hex"] as! String)
            let mine = try encodeAndRoundTrip(type, v["fields"] as! [String: Any], ref)
            XCTAssertEqual(mine.hex, ref.hex, "\(type)/\(name)")
        }
        XCTAssertEqual(types, ["KbtPacket", "KbtPacketQ", "KbtPacketP", "KbtCommand", "KbtHeadPacket", "KbtHandPacket",
                               "KbtBlePacket", "KbtBlePacketQ"])
    }

    func testSizesMatchProtocolHeader() throws {
        let s = try XCTUnwrap(doc["sizes"] as? [String: Int])
        XCTAssertEqual(s["KbtPacket"], Kbt.Size.packet)
        XCTAssertEqual(s["KbtPacketQ"], Kbt.Size.packetQ)
        XCTAssertEqual(s["KbtPacketP"], Kbt.Size.packetP)
        XCTAssertEqual(s["KbtCommand"], Kbt.Size.command)
        XCTAssertEqual(s["KbtHeadPacket"], Kbt.Size.head)
        XCTAssertEqual(s["KbtHandSide"], Kbt.Size.handSide)
        XCTAssertEqual(s["KbtHandPacket"], Kbt.Size.hand)
        XCTAssertEqual(s["KbtBlePacket"], Kbt.Size.ble)
        XCTAssertEqual(s["KbtBlePacketQ"], Kbt.Size.bleQ)
        XCTAssertEqual(KbtPacket().encode().count, 42)
        XCTAssertEqual(KbtPacketQ().encode().count, 46)
        XCTAssertEqual(KbtPacketP(base: KbtPacket(), pos: .zero).encode().count, 54)
        XCTAssertEqual(KbtCommand(cmd: 1).encode().count, 8)
        XCTAssertEqual(KbtHeadPacket(deviceId: 1, session: 1, seq: 0, timeUs: 0).encode().count, 60)
        XCTAssertEqual(KbtHandPacket(deviceId: 1, session: 1, seq: 0, timeUs: 0).encode().count, 92)
        XCTAssertEqual(KbtBlePacket().encode().count, 14)
        XCTAssertEqual(KbtBlePacketQ().encode().count, 18)
    }

    func testConstantsMatchProtocolHeader() throws {
        let c = try XCTUnwrap(doc["constants"] as? [String: Int])
        XCTAssertEqual(c["KBT_MAGIC"], Int(Kbt.magic))
        XCTAssertEqual(c["KBT_MAGIC_Q"], Int(Kbt.magicQ))
        XCTAssertEqual(c["KBT_HEAD_MAGIC"], Int(Kbt.headMagic))
        XCTAssertEqual(c["KBT_HAND_MAGIC"], Int(Kbt.handMagic))
        XCTAssertEqual(c["KBT_PORT_PC"], Int(Kbt.portPC))
        XCTAssertEqual(c["KBT_PORT_PC_LEFT"], Int(Kbt.portPCLeft))
        XCTAssertEqual(c["KBT_PORT_ESP"], Int(Kbt.portESP))
        XCTAssertEqual(c["KBT_PORT_HEAD"], Int(Kbt.portHead))
        XCTAssertEqual(c["KBT_PORT_HAND"], Int(Kbt.portHand))
        XCTAssertEqual(c["KBT_BTN_GRIP"], Int(Kbt.Button.grip)); XCTAssertEqual(c["KBT_BTN_TRIGGER"], Int(Kbt.Button.trigger))
        XCTAssertEqual(c["KBT_BTN_A"], Int(Kbt.Button.a)); XCTAssertEqual(c["KBT_BTN_B"], Int(Kbt.Button.b))
        XCTAssertEqual(c["KBT_BTN_X"], Int(Kbt.Button.x)); XCTAssertEqual(c["KBT_BTN_Y"], Int(Kbt.Button.y))
        XCTAssertEqual(c["KBT_BTN_START"], Int(Kbt.Button.start)); XCTAssertEqual(c["KBT_BTN_L3"], Int(Kbt.Button.l3))
        XCTAssertEqual(c["KBT_BTN_R2"], Int(Kbt.Button.r2))
        XCTAssertEqual(c["KBT_FLAG_CALIBRATING"], Int(Kbt.Flag.calibrating)); XCTAssertEqual(c["KBT_FLAG_MPU_ERROR"], Int(Kbt.Flag.mpuError))
        XCTAssertEqual(c["KBT_FLAG_CALIBRATED"], Int(Kbt.Flag.calibrated)); XCTAssertEqual(c["KBT_FLAG_HAND_LEFT"], Int(Kbt.Flag.handLeft))
        XCTAssertEqual(c["KBT_FLAG_GAMEPAD"], Int(Kbt.Flag.gamepad)); XCTAssertEqual(c["KBT_FLAG_QUAT"], Int(Kbt.Flag.quat))
        XCTAssertEqual(c["KBT_FLAG_POS"], Int(Kbt.Flag.pos))
        XCTAssertEqual(c["KBT_CMD_CALIBRATE_GYRO"], Int(Kbt.Command.calibrateGyro)); XCTAssertEqual(c["KBT_CMD_SET_MODE"], Int(Kbt.Command.setMode))
        XCTAssertEqual(c["KBT_CMD_SET_HAND"], Int(Kbt.Command.setHand))
        XCTAssertEqual(c["KBT_CH_AUTO"], Int(Kbt.Channel.auto)); XCTAssertEqual(c["KBT_CH_STEAMVR"], Int(Kbt.Channel.steamVR))
        XCTAssertEqual(c["KBT_CH_ANDROID"], Int(Kbt.Channel.android))
        XCTAssertEqual(c["KBT_HEAD_F_POS"], Int(Kbt.HeadFlag.pos)); XCTAssertEqual(c["KBT_HEAD_F_EXTRA"], Int(Kbt.HeadFlag.extra))
        XCTAssertEqual(c["KBT_HAND_F_POS"], Int(Kbt.HandFlag.pos)); XCTAssertEqual(c["KBT_HAND_F_PINCH"], Int(Kbt.HandFlag.pinch))
        XCTAssertEqual(c["KBT_HS_TRACKED"], Int(Kbt.HandSideFlag.tracked)); XCTAssertEqual(c["KBT_HS_PINCH"], Int(Kbt.HandSideFlag.pinch))
    }

    /// Cada campo começa no offset do protocol.h: muda um campo e confere que só os bytes daquele offset mudaram.
    func testFieldOffsetsByMutation() throws {
        let off = try XCTUnwrap(doc["offsets"] as? [String: [String: Int]])
        let base = KbtHeadPacket(deviceId: 0, session: 0, seq: 0, timeUs: 0, quat: KbtQuat(w: 0, x: 0, y: 0, z: 0)).encode()
        func changed(_ p: KbtHeadPacket) -> Int? { zip(base, p.encode()).enumerated().first { $0.element.0 != $0.element.1 }?.offset }
        let h = off["KbtHeadPacket"]!
        var p = KbtHeadPacket(deviceId: 0, session: 0, seq: 0, timeUs: 0, quat: KbtQuat(w: 0, x: 0, y: 0, z: 0))
        p.deviceId = 1; XCTAssertEqual(changed(p), h["deviceId"]); p.deviceId = 0
        p.session = 1; XCTAssertEqual(changed(p), h["session"]); p.session = 0
        p.seq = 1; XCTAssertEqual(changed(p), h["seq"]); p.seq = 0
        p.timeUs = 1; XCTAssertEqual(changed(p), h["timeUs"]); p.timeUs = 0
        p.flags = 1; XCTAssertEqual(changed(p), h["flags"]); p.flags = 0
        p.trackingMode = 1; XCTAssertEqual(changed(p), h["trackingMode"]); p.trackingMode = 0
        p.reserved = 1; XCTAssertEqual(changed(p), h["reserved"]); p.reserved = 0
        p.quat.w = 1; XCTAssertEqual(changed(p), h["quat"]! + 2); p.quat.w = 0                                // 1.0f = 00 00 80 3F
        p.recenterCount = 1; XCTAssertEqual(changed(p), h["recenterCount"]); p.recenterCount = 0
        p.pos.x = -2; XCTAssertEqual(changed(p), h["pos"]! + 3); p.pos.x = 0                                     // -2.0f = 00 00 00 C0

        let hp = off["KbtHandPacket"]!, hs = off["KbtHandSide"]!
        let zero = KbtHandPacket(deviceId: 0, session: 0, seq: 0, timeUs: 0).encode()
        var q = KbtHandPacket(deviceId: 0, session: 0, seq: 0, timeUs: 0)
        q.right.flags = 1
        XCTAssertEqual(zip(zero, q.encode()).enumerated().first { $0.element.0 != $0.element.1 }?.offset,
                       hp["side"]! + Kbt.Size.handSide + hs["flags"]!)
        q.right.flags = 0; q.left.ratio = -2
        XCTAssertEqual(zip(zero, q.encode()).enumerated().first { $0.element.0 != $0.element.1 }?.offset, hp["side"]! + hs["ratio"]! + 3)
    }

    func testLittleEndianOnTheWire() {
        // "STH1": 53 54 48 31 nos 4 primeiros bytes; seq=0x01020304 em 12..15 como 04 03 02 01.
        let p = KbtHeadPacket(deviceId: 0xA1B2C3D4, session: 5, seq: 0x0102_0304, timeUs: 0x1122_3344_5566_7788).encode()
        XCTAssertEqual(Array(p[0..<4]), [0x53, 0x54, 0x48, 0x31])
        XCTAssertEqual(Array(p[4..<8]), [0xD4, 0xC3, 0xB2, 0xA1])
        XCTAssertEqual(Array(p[12..<16]), [0x04, 0x03, 0x02, 0x01])
        XCTAssertEqual(Array(p[16..<24]), [0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11])
        XCTAssertEqual(Array(KbtPacket().encode()[0..<4]), [0x4B, 0x42, 0x54, 0x31])        // "KBT1"
        XCTAssertEqual(Array(KbtPacketQ().encode()[0..<4]), [0x4B, 0x42, 0x51, 0x31])       // "KBQ1"
        XCTAssertEqual(Array(KbtHandPacket(deviceId: 0, session: 0, seq: 0, timeUs: 0).encode()[0..<4]), [0x4B, 0x42, 0x48, 0x31]) // "KBH1"
    }

    func testTruncatedAndOversizedPacketsAreRejected() {
        let head = KbtHeadPacket(deviceId: 1, session: 1, seq: 1, timeUs: 1).encode()
        XCTAssertThrowsError(try KbtHeadPacket.decode(Array(head.dropLast()))) { XCTAssertEqual($0 as? KbtDecodeError, .wrongSize(expected: 60, actual: 59)) }
        XCTAssertThrowsError(try KbtHeadPacket.decode(head + [0])) { XCTAssertEqual($0 as? KbtDecodeError, .wrongSize(expected: 60, actual: 61)) }
        XCTAssertThrowsError(try KbtHeadPacket.decode([]))
        XCTAssertThrowsError(try KbtHandPacket.decode(Array(repeating: 0, count: 91)))
        XCTAssertThrowsError(try KbtCommand.decode([0x4B, 0x42, 0x54]))
        XCTAssertThrowsError(try KbtBlePacketQ.decode(Array(repeating: 0, count: 16)))
        XCTAssertThrowsError(try KbtControllerDatagram.decode(Array(repeating: 0, count: 43)))
    }

    func testWrongMagicIsRejected() {
        var head = KbtHeadPacket(deviceId: 1, session: 1, seq: 1, timeUs: 1).encode()
        head[3] = 0x32                                                                     // "STH2"
        XCTAssertThrowsError(try KbtHeadPacket.decode(head)) {
            XCTAssertEqual($0 as? KbtDecodeError, .wrongMagic(expected: Kbt.headMagic, actual: 0x3248_5453))
        }
        // Um KbtPacket (KBT1) não passa como mãos, nem um KbtCommand com magic de cabeça.
        XCTAssertThrowsError(try KbtHandPacket.decode(KbtHeadPacket(deviceId: 1, session: 1, seq: 1, timeUs: 1).encode() + Array(repeating: 0, count: 32)))
        var cmd = KbtCommand(cmd: 2, arg0: 1).encode(); cmd[0] = 0x53
        XCTAssertThrowsError(try KbtCommand.decode(cmd))
        // KbtPacketQ com magic KBT1 (formato antigo) no tamanho de 46 B: descartado, como no driver.
        var q = KbtPacketQ().encode(); q[2] = 0x54
        XCTAssertThrowsError(try KbtPacketQ.decode(q))
    }

    func testControllerDatagramClassificationBySize() throws {
        XCTAssertEqual(try KbtControllerDatagram.decode(KbtPacket(seq: 3).encode()), .packet(KbtPacket(seq: 3)))
        XCTAssertEqual(try KbtControllerDatagram.decode(KbtPacketQ(seq: 4).encode()), .packetQ(KbtPacketQ(seq: 4)))
        let p = KbtPacketP(base: KbtPacket(seq: 5, flags: Kbt.Flag.pos), pos: KbtVec3(1, 2, 3))
        XCTAssertEqual(try KbtControllerDatagram.decode(p.encode()), .packetP(p))
    }

    func testCommandSummaries() throws {
        XCTAssertEqual(try KbtCommand.decode(KbtCommand(cmd: 2, arg0: 1).encode()).summary, "SET_MODE canal=STEAMVR")
        XCTAssertEqual(KbtCommand(cmd: 1).summary, "CALIBRATE_GYRO")
        XCTAssertEqual(KbtCommand(cmd: 3, arg0: 1).summary, "SET_HAND ESQUERDA")
    }
}

/// Regras de aceitação do driver (driver.cpp) aplicadas pelo app antes de enviar.
final class DriverRulesTests: XCTestCase {
    func testQuaternionNormWindow() {
        XCTAssertTrue(KbtDriverRules.quaternionAccepted(.identity))
        XCTAssertTrue(KbtDriverRules.quaternionAccepted(KbtQuat(w: 1.4, x: 0, y: 0, z: 0)))
        XCTAssertFalse(KbtDriverRules.quaternionAccepted(KbtQuat(w: 1.5, x: 0, y: 0, z: 0)))
        XCTAssertFalse(KbtDriverRules.quaternionAccepted(KbtQuat(w: 0.5, x: 0, y: 0, z: 0)))
        XCTAssertFalse(KbtDriverRules.quaternionAccepted(KbtQuat(w: 0, x: 0, y: 0, z: 0)))
        XCTAssertFalse(KbtDriverRules.quaternionAccepted(KbtQuat(w: .nan, x: 0, y: 0, z: 0)))
        XCTAssertFalse(KbtDriverRules.quaternionAccepted(KbtQuat(w: .infinity, x: 0, y: 0, z: 0)))
    }

    func testControllerSequenceWrapsAt16Bits() {
        XCTAssertTrue(KbtDriverRules.controllerIsNewer(seq: 0, uptimeMs: 10, thanSeq: 65535, uptimeMs: 9))
        XCTAssertFalse(KbtDriverRules.controllerIsNewer(seq: 65535, uptimeMs: 10, thanSeq: 0, uptimeMs: 9))
        XCTAssertFalse(KbtDriverRules.controllerIsNewer(seq: 5, uptimeMs: 10, thanSeq: 5, uptimeMs: 10))
        XCTAssertTrue(KbtDriverRules.controllerIsNewer(seq: 1, uptimeMs: 3, thanSeq: 900, uptimeMs: 99999))   // reiniciou
    }

    func testSessionSequenceRules() {
        XCTAssertTrue(KbtDriverRules.sessionIsNewer(session: 2, seq: 0, thanSession: 1, seq: 500))
        XCTAssertTrue(KbtDriverRules.sessionIsNewer(session: 1, seq: 0, thanSession: 1, seq: 0xFFFF_FFFF))
        XCTAssertFalse(KbtDriverRules.sessionIsNewer(session: 1, seq: 10, thanSession: 1, seq: 10))
        XCTAssertFalse(KbtDriverRules.sessionIsNewer(session: 1, seq: 9, thanSession: 1, seq: 10))
        XCTAssertEqual(KbtDriverRules.sessionSeqGap(session: 1, seq: 15, previousSession: 1, previousSeq: 10), 4)
        XCTAssertEqual(KbtDriverRules.sessionSeqGap(session: 2, seq: 15, previousSession: 1, previousSeq: 10), 0)
    }

    func testPhoneControllerIsNotMistakenForESP32() {
        XCTAssertFalse(KbtDriverRules.looksLikeESP32(PCLinkDiagnostics.controllerPacket(left: false, uptimeMs: 5)))
        XCTAssertTrue(KbtDriverRules.looksLikeESP32(KbtPacket(rssi: -40)))
        XCTAssertTrue(KbtDriverRules.looksLikeESP32(KbtPacket(gyro: KbtVec3(0, 0.1, 0))))
    }

    func testIdentityHelpersMatchAndroid() {
        XCTAssertEqual(PcIdentity.makeSession(nanos: 0x1_2345_6788) & 1, 1)
        XCTAssertEqual(PcIdentity.makeSession(nanos: 0xFFFF_FFFF_8000_0000), 1)
        XCTAssertEqual(PcIdentity.makeSession(nanos: 0x7FFF_FFFE), 0x7FFF_FFFF)
        XCTAssertEqual(PcIdentity.makeDeviceId(nanos: 0x5354_524D), 1)                 // xor = 0 vira 1
        XCTAssertEqual(PcIdentity.makeDeviceId(nanos: 0), 0x5354_524D)
        let a = KbtClock.nowUs(); let b = KbtClock.nowUs()
        XCTAssertGreaterThanOrEqual(b, a)
    }
}
