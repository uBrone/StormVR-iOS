import StormCore
@testable import StormInput
import XCTest

/// Fase 8: controles (porte de ControllerHub.kt, ControllerUdp.kt, BleController.kt, PhoneOrientation.kt e
/// ControllerSender.kt). Esperados pelas regras do original; pacotes de entrada montados byte a byte no BLE.
final class ControllerHubTests: XCTestCase {
    func testHandAssignmentAndFallbackToTheFreeHand() {
        let h = ControllerHub()
        XCTAssertEqual(h.submit(key: "a", wantLeft: false, buttons: 1, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "A", now: 0), false)
        // a segunda fonte também pede a direita: vai para a esquerda, que está livre
        XCTAssertEqual(h.submit(key: "b", wantLeft: false, buttons: 2, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "B", now: 0.1), true)
        // uma terceira não tem lugar
        XCTAssertNil(h.submit(key: "c", wantLeft: true, buttons: 0, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "C", now: 0.2))
        XCTAssertEqual(h.right.buttons, 1); XCTAssertEqual(h.left.buttons, 2)
        // "a" some por mais de 600 ms: "b" volta para a mão que pediu (ControllerHub.kt: `slot != want && free(want)`)
        // e "c" fica com a esquerda, que ficou livre
        XCTAssertEqual(h.submit(key: "b", wantLeft: false, buttons: 2, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "B", now: 0.9), false)
        XCTAssertEqual(h.submit(key: "c", wantLeft: false, buttons: 3, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "C", now: 0.9), true)
        XCTAssertEqual(h.summary(now: 0.95), "direita: B  |  esquerda: C")
    }

    func testSwapHands() {
        let h = ControllerHub(); h.swapHands = true
        XCTAssertEqual(h.submit(key: "a", wantLeft: false, buttons: 0, jx: 0, jy: 0, roll: 0, pitch: 0, yaw: 0, source: "A", now: 0), true)
    }

    func testQuatToEuler() {
        let s = Float(sin(Double.pi / 4)), c = Float(cos(Double.pi / 4))
        let yaw = ControllerHub.quatToEuler(w: c, x: 0, y: 0, z: s)                 // 90° em z
        XCTAssertEqual(yaw.yaw, 90, accuracy: 1e-3); XCTAssertEqual(yaw.roll, 0, accuracy: 1e-3)
        // 60° em y (longe do ponto singular de 90°, onde o asin em Float perde precisão)
        let pitch = ControllerHub.quatToEuler(w: Float(cos(Double.pi / 6)), x: 0, y: Float(sin(Double.pi / 6)), z: 0)
        XCTAssertEqual(pitch.pitch, 60, accuracy: 1e-3)
    }

    func testUdpPacketFromPhoneAndFromLeftPort() {
        let h = ControllerHub()
        let p = KbtPacket(buttons: Kbt.Button.trigger, joyX: 4095, joyY: 0, rpy: KbtVec3(1, 2, 3), flags: Kbt.Flag.calibrated)
        XCTAssertEqual(h.ingestUdp(p.encode(), ip: "10.0.0.2", port: Kbt.portPC, now: 0), false)
        XCTAssertEqual(h.right.source, "celular Wi-Fi")                             // giroscópio e RSSI zerados
        XCTAssertEqual(h.right.joyX, 2047.0 / 2048, accuracy: 1e-5); XCTAssertEqual(h.right.joyY, 1, accuracy: 1e-5)
        XCTAssertEqual(h.right.yaw, 3)
        // mesma fonte na porta 5558: é outra chave e é sempre a mão esquerda
        var esp = p; esp.rssi = -60
        XCTAssertEqual(h.ingestUdp(esp.encode(), ip: "10.0.0.2", port: Kbt.portPCLeft, now: 0), true)
        XCTAssertEqual(h.left.source, "ESP32 Wi-Fi")
        XCTAssertNil(h.ingestUdp([1, 2, 3], ip: "10.0.0.3", port: Kbt.portPC, now: 0))
    }

    func testBlePacketsAngleAndQuaternionForms() {
        let h = ControllerHub()
        // 14 B: botões, jx, jy, roll×100, pitch×100, yaw×100, flags, seq (little-endian)
        var a: [UInt8] = [0x02, 0x00, 0x00, 0x08, 0x00, 0x08]
        for v in [Int16(1050), -2000, 9000] { a += [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
        a += [Kbt.Flag.handLeft, 7]
        XCTAssertEqual(h.ingestBle(a, id: "X", now: 0), true)
        XCTAssertEqual(h.left.roll, 10.5, accuracy: 1e-4); XCTAssertEqual(h.left.pitch, -20, accuracy: 1e-4); XCTAssertEqual(h.left.yaw, 90, accuracy: 1e-4)
        XCTAssertEqual(h.left.joyX, 0, accuracy: 1e-6); XCTAssertEqual(h.left.buttons, 2)
        // 16 B: quatérnio identidade × 32767 → ângulos zero; mão direita
        var q: [UInt8] = [0, 0, 0, 0x08, 0, 0x08, 0xFF, 0x7F, 0, 0, 0, 0, 0, 0, 0, 1]
        XCTAssertEqual(h.ingestBle(q, id: "Y", now: 0), false)
        XCTAssertEqual(h.right.yaw, 0, accuracy: 1e-3)
        q = Array(q.prefix(10))
        XCTAssertNil(h.ingestBle(q, id: "Z", now: 0))                               // curto demais
    }
}

/// BtForward.kt: o pacote reenviado ao PC é o do protocolo (montado aqui pelo layout de protocol.h, byte a byte).
final class BtForwardTests: XCTestCase {
    private func le16(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    private func f32(_ b: [UInt8], _ o: Int) -> Float { Float(bitPattern: UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24) }

    func testAnglePacketLayout() {
        let b = BtForward.packet(left: true, buttons: 0x0102, jx: 0.5, jy: -0.25, roll: 1, pitch: -2, yaw: 3, seq: 7, uptimeMs: 99)
        XCTAssertEqual(b.count, 42)
        XCTAssertEqual(Array(b[0..<4]), Array("KBT1".utf8))                            // KBT_MAGIC (0x3154424B) em little-endian
        XCTAssertEqual(le16(b, 4), 7); XCTAssertEqual(le16(b, 6), 0x0102)
        XCTAssertEqual(le16(b, 8), 2048 + 1023)                                     // 2048 + int(0,5 × 2047)
        XCTAssertEqual(le16(b, 10), 2048 + 511)                                     // 2048 − int(−0,25 × 2047)
        XCTAssertEqual(f32(b, 12), 1); XCTAssertEqual(f32(b, 16), -2); XCTAssertEqual(f32(b, 20), 3)
        XCTAssertEqual(b[41], Kbt.Flag.calibrated | Kbt.Flag.handLeft)
    }

    func testQuaternionPacketKeepsOnlyTheGamepadFlag() {
        let b = BtForward.packetQ(left: false, buttons: 1, jx: 0, jy: 0, quat: KbtQuat(w: 1, x: 0, y: 0, z: 0),
                                  srcFlags: Kbt.Flag.gamepad | Kbt.Flag.handLeft, seq: 1, uptimeMs: 70000)
        XCTAssertEqual(b.count, 46)
        XCTAssertEqual(b[45], Kbt.Flag.gamepad | Kbt.Flag.calibrated)               // a mão vem do hub, não da origem
        XCTAssertEqual(f32(b, 12), 1)                                               // w
    }

    func testT16Unwrap() {
        let h = ControllerHub()
        XCTAssertEqual(h.unwrapT16("a", 65000), 65000)
        XCTAssertEqual(h.unwrapT16("a", 100), 65536 + 100)                          // deu a volta
        XCTAssertEqual(h.unwrapT16("a", 90), 65536 + 90)                            // pequeno recuo não é volta
    }
}

final class PhoneControllerTests: XCTestCase {
    /// Celular deitado em cima da mesa com a ponta para o norte (identidade): yaw 0 no recentro, pitch 0, roll 0.
    func testAnglesFromRotation() {
        let id: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let (a, psi) = PhoneAngles.from(r: id, psi0: 90)
        XCTAssertEqual(psi, 90, accuracy: 1e-9)                                     // ponta (eixo y) aponta para +y do mundo
        XCTAssertEqual(a.yaw, 0, accuracy: 1e-5); XCTAssertEqual(a.pitch, 0, accuracy: 1e-5); XCTAssertEqual(a.roll, 0, accuracy: 1e-5)
        // girado 90° em z (ponta para −x = oeste): yaw +90 (esquerda)
        let rz: [Double] = [0, -1, 0, 1, 0, 0, 0, 0, 1]
        XCTAssertEqual(PhoneAngles.from(r: rz, psi0: 90).0.yaw, 90, accuracy: 1e-4)
        // ponta para cima (giro de 90° em x): pitch +90
        let rx: [Double] = [1, 0, 0, 0, 0, -1, 0, 1, 0]
        XCTAssertEqual(PhoneAngles.from(r: rx, psi0: 90).0.pitch, 90, accuracy: 1e-4)
    }

    func testConventionFollowsGravity() {
        // giro de 90° em x: o eixo z do mundo aparece no aparelho como +y; deitado assim, a gravidade no aparelho é −y
        let s = sin(Double.pi / 4), c = cos(Double.pi / 4)
        let m = PhoneAngles.deviceToWorld(qw: c, qx: s, qy: 0, qz: 0, gravity: (0, -1, 0))
        XCTAssertEqual(m[7], 1, accuracy: 1e-9)                                     // linha 2 = −gravidade
        let t = PhoneAngles.deviceToWorld(qw: c, qx: s, qy: 0, qz: 0, gravity: (0, 1, 0))
        XCTAssertEqual(t[7], -1, accuracy: 1e-9)                                    // a outra convenção (transposta)
    }

    func testPacketMatchesControllerSender() {
        var c = PhoneControllerSender.Config(destinations: ["10.0.0.1"], leftHand: true)
        c.axSrc = [2, 1, 0]; c.axInv = [false, true, false]
        let p = PhoneControllerSender.packet(bits: Int(Kbt.Button.a | Kbt.Button.trigger), x: 1, y: 1, angles: PhoneAngles(roll: 10, pitch: 20, yaw: 30),
                                             config: c, uptimeMs: 1234)
        XCTAssertEqual(p.buttons, Kbt.Button.a | Kbt.Button.trigger)
        XCTAssertEqual(p.joyX, 4095); XCTAssertEqual(p.joyY, 1)                     // direita = ADC maior; cima = ADC menor
        XCTAssertEqual(p.rpy, KbtVec3(30, -20, 10))
        XCTAssertEqual(p.flags, Kbt.Flag.calibrated | Kbt.Flag.handLeft)
        XCTAssertEqual(p.encode().count, Kbt.Size.packet)
    }

    func testStateMergesPadAndGamepad() {
        let s = PhoneControllerState()
        s.setPad(bits: 1, x: 0.2, y: 0); s.setGamepad(bits: 4, x: -0.5, y: 0.1)
        XCTAssertEqual(s.bits, 5); XCTAssertEqual(s.x, -0.5); XCTAssertEqual(s.y, 0.1)
    }
    // MARK: 6DoF do celular-controle (ArPose6.process e ControllerSender com posição)

    func testPose6WaitsForTheTipPointingForward() {
        var p = PhonePose6()
        XCTAssertNil(p.process(t: (0, 0, 0), tip: (0, 1, 0)))                    // topo para cima: hl < 0,35
        XCTAssertNotNil(p.process(t: (0, 0, 0), tip: (0, 0, -1)))
    }

    func testPose6MeasuresForwardLeftUpFromTheRecenter() {
        var p = PhonePose6()
        _ = p.process(t: (1, 0, 1), tip: (0, 0, -1))                             // referência: ponta para −z do ARKit
        let f = p.process(t: (1, 0, 0.5), tip: (0, 0, -1))!                      // 0,5 m para a frente (movimento grande: sem atraso)
        XCTAssertEqual(f.x, 0.5, accuracy: 1e-5); XCTAssertEqual(f.y, 0, accuracy: 1e-5); XCTAssertEqual(f.z, 0, accuracy: 1e-5)
        var q = PhonePose6()
        _ = q.process(t: (0, 0, 0), tip: (0, 0, -1))
        let l = q.process(t: (-0.3, 0.2, 0), tip: (0, 0, -1))!                    // −x = esquerda, +y = cima
        XCTAssertEqual(l.x, 0, accuracy: 1e-5); XCTAssertEqual(l.y, 0.3, accuracy: 1e-5); XCTAssertEqual(l.z, 0.2, accuracy: 1e-5)
    }

    func testPose6SmoothingAndRecenter() {
        var p = PhonePose6()
        _ = p.process(t: (0, 0, 0), tip: (1, 0, 0))
        let s = p.process(t: (0, 0.01, 0), tip: (1, 0, 0))!                       // parado: a = 0,25 + 0,01 × 18
        XCTAssertEqual(s.z, 0.01 * 0.43, accuracy: 1e-5)
        p.recenter()
        let r = p.process(t: (0, 0.01, 0), tip: (1, 0, 0))!                       // o recentrar zera no ponto atual
        XCTAssertEqual(r, KbtVec3(0, 0, 0))
    }

    func testPose6AxisMapping() {
        var p = PhonePose6()
        p.pSrc = [2, 0, 1]; p.pInv = [true, false, false]; p.pScale = 2
        _ = p.process(t: (0, 0, 0), tip: (0, 0, -1))
        let o = p.process(t: (-0.3, 0.2, -0.5), tip: (0, 0, -1))!                  // frente 0,5, esquerda 0,3, cima 0,2
        XCTAssertEqual(o.x, -0.4, accuracy: 1e-5); XCTAssertEqual(o.y, 1.0, accuracy: 1e-5); XCTAssertEqual(o.z, 0.6, accuracy: 1e-5)
    }

    func testPositionGoesOnlyToThePcAsThe54BytePacket() {
        let c = PhoneControllerSender.Config(destinations: ["10.0.0.1", "10.0.0.2"], leftHand: false)
        let p = PhoneControllerSender.packet(bits: 0, x: 0, y: 0, angles: PhoneAngles(), config: c, uptimeMs: 1, hasPos: true)
        XCTAssertEqual(p.flags, Kbt.Flag.calibrated | Kbt.Flag.pos)
        let d = PhoneControllerSender.datagrams(p, pos: KbtVec3(0.1, 0.2, 0.3), targets: 2)
        XCTAssertEqual(d[0].count, Kbt.Size.packetP); XCTAssertEqual(d[1].count, Kbt.Size.packet)
        XCTAssertEqual(Array(d[0].prefix(Kbt.Size.packet)), d[1])               // o headset recebe os 42 B iniciais, com a bandeira
        XCTAssertEqual(try KbtPacketP.decode(d[0]).pos, KbtVec3(0.1, 0.2, 0.3))
        let n = PhoneControllerSender.datagrams(p, pos: nil, targets: 2)
        XCTAssertEqual(n.map(\.count), [Kbt.Size.packet, Kbt.Size.packet])
        let s = PhoneControllerState(); XCTAssertFalse(s.hasPos); s.position = KbtVec3(1, 0, 0); XCTAssertTrue(s.hasPos)
    }
}
