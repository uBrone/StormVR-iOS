import CoreVideo
import StormCore
@testable import StormTracking
import XCTest
import simd

// Fase 5: rastreamento das mãos. Os esperados vêm de construções próprias do teste (projeção pinhole feita aqui,
// geometria escrita à mão), não das funções testadas. O MediaPipe real só roda no teste de integração (imagem preta).

private enum Synth {
    /// Mão aberta plana (m), pulso na origem, dedos para −y (formato dos world landmarks do MediaPipe).
    static let openWorld: [SIMD2<Float>] = [
        [0, 0],
        [0.03, -0.02], [0.05, -0.04], [0.06, -0.06], [0.07, -0.08],          // polegar
        [0.03, -0.08], [0.03, -0.11], [0.03, -0.13], [0.03, -0.15],          // indicador
        [0.01, -0.085], [0.01, -0.12], [0.01, -0.14], [0.01, -0.16],         // médio
        [-0.01, -0.08], [-0.01, -0.11], [-0.01, -0.13], [-0.01, -0.15],      // anelar
        [-0.03, -0.07], [-0.03, -0.09], [-0.03, -0.105], [-0.03, -0.12],     // mindinho
    ]

    static let W = 640, H = 360
    static let f: Float = 500, cx: Float = 320, cy: Float = 180
    static var camera: HandCameraModel { HandCameraModel(fx: f, fy: f, cx: cx, cy: cy) }
    static var geometry: HandFrameGeometry { HandFrameGeometry(width: W, height: H, camera: camera, ghostScale: 1) }

    /// Projeta a mão (plano a `depth` m da câmera) com o pulso no pixel (u0, v0). `pinch` = polegar na ponta do indicador.
    static func hand(depth: Float, u0: Float, v0: Float, label: String = "Right", score: Float = 0.9, pinch: Bool = false) -> HandLandmarks {
        var w = openWorld
        if pinch { w[4] = w[8] }
        let img = w.map { p -> SIMD3<Float> in
            SIMD3((u0 + f * p.x / depth) / Float(W), (v0 + f * p.y / depth) / Float(H), 0)
        }
        return HandLandmarks(image: img, world: w.map { SIMD3($0.x, $0.y, 0) }, label: label, score: score)
    }
}

final class HandMathTests: XCTestCase {
    func testOneEuroAlphaAndStationarySignal() {
        // tau = 1/(2π·fc); com fc = 1/(2π) e dt = 1: alpha = 1/(1+1) = 0,5
        XCTAssertEqual(OneEuro.alpha(1 / (2 * .pi), 1), 0.5, accuracy: 1e-6)
        var f = OneEuro(n: 2, minCutoff: 2.2, beta: 28, dCutoff: 1)
        var x: [Float] = [0.3, -0.2]
        f.apply(&x, t: 0)
        XCTAssertEqual(x, [0.3, -0.2])
        for k in 1...20 { x = [0.3, -0.2]; f.apply(&x, t: Float(k) * 0.033) }
        XCTAssertEqual(x[0], 0.3, accuracy: 1e-6)
        x = [1.3, -0.2]
        f.apply(&x, t: 21 * 0.033)
        XCTAssertGreaterThan(x[0], 0.3); XCTAssertLessThan(x[0], 1.3)      // segue o degrau, sem ultrapassar
    }

    func testHandPriorRestoresLearnedBoneLengthAndLimitsBend() {
        var prior = HandPrior()
        var base = [Float](repeating: 0, count: 63)
        for (i, p) in Synth.openWorld.enumerated() { base[i * 3] = p.x; base[i * 3 + 1] = p.y }
        for _ in 0..<8 { var p = base; prior.enforce(&p, reliable: true) }
        XCTAssertEqual(prior.learned, 8)
        // indicador esticado: ponta (8) 5 cm mais longe na mesma direção → volta ao comprimento aprendido (2 cm)
        var p = base
        p[8 * 3 + 1] -= 0.05
        prior.enforce(&p, reliable: false)
        let tip = SIMD2(p[24], p[25]), dip = SIMD2(p[21], p[22])
        XCTAssertEqual(simd_length(tip - dip), 0.02, accuracy: 1e-4)
        // dobra impossível: falange 7→8 virada ~150° para trás → limitada a 105°
        var q = base
        q[8 * 3] = q[7 * 3] + 0.01
        q[8 * 3 + 1] = q[7 * 3 + 1] + 0.017
        prior.enforce(&q, reliable: false)
        let prev = simd_normalize(SIMD3(q[21] - q[18], q[22] - q[19], q[23] - q[20]))
        let last = simd_normalize(SIMD3(q[24] - q[21], q[25] - q[22], q[26] - q[23]))
        XCTAssertEqual(Double(acos(simd_dot(prev, last))) * 180 / .pi, 105, accuracy: 0.1)
    }

    func testDepthFromScaleMatchesTheProjectedDistance() throws {
        for z: Float in [0.25, 0.4, 0.6] {
            let h = Synth.hand(depth: z, u0: 300, v0: 250)
            let d = try XCTUnwrap(HandProcessor.depth(h, width: Synth.W, height: Synth.H, camera: Synth.camera, handScale: 1))
            XCTAssertEqual(d, z, accuracy: 1e-4)
            let scaled = try XCTUnwrap(HandProcessor.depth(h, width: Synth.W, height: Synth.H, camera: Synth.camera, handScale: 1.2))
            XCTAssertEqual(scaled, z * 1.2, accuracy: 1e-4)
        }
        // limites 0,10..1,4 m
        let far = Synth.hand(depth: 3, u0: 300, v0: 250)
        XCTAssertEqual(HandProcessor.depth(far, width: Synth.W, height: Synth.H, camera: Synth.camera, handScale: 1), 1.4)
    }

    func testBackProjectionThroughAHorizontalHeadPose() {
        // olho olhando para a frente da cena: x olho → x cena, y olho (cima) → z cena, −z olho (frente) → +y cena
        let pose = ScenePose(rotation: Mat3.columns(Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(0, -1, 0)), translation: Vec3(0, 0, 1.6))
        let c = Synth.camera
        let center = HandProcessor.backProject(u: c.cx, v: c.cy, z: 0.5, camera: c, pose: pose)
        XCTAssertEqual(center.0, 0, accuracy: 1e-6); XCTAssertEqual(center.1, 0.5, accuracy: 1e-6); XCTAssertEqual(center.2, 1.6, accuracy: 1e-6)
        // 50 px à direita e 100 px abaixo do centro a 0,5 m: 5 cm à direita, 10 cm abaixo
        let p = HandProcessor.backProject(u: c.cx + 50, v: c.cy + 100, z: 0.5, camera: c, pose: pose)
        XCTAssertEqual(p.0, 0.05, accuracy: 1e-6); XCTAssertEqual(p.1, 0.5, accuracy: 1e-6); XCTAssertEqual(p.2, 1.5, accuracy: 1e-6)
    }

    func testImageRotated180RecoversTheSameNativePoint() {
        // ponto no olho nativo (GL), projetado na imagem nativa; a imagem é girada 180° e reprojetada com os intrínsecos
        // girados e a pose "câmera em pé → nativa" do topo à direita.
        let native = HandCameraModel(fx: 500, fy: 510, cx: 330, cy: 170)
        let W: Float = 640, H: Float = 360
        let pn = SIMD3<Float>(0.05, -0.02, -0.4)
        let z = -pn.z
        let u = native.cx + native.fx * pn.x / z, v = native.cy + native.fy * (-pn.y) / z
        let rotated = native.rotated(180, w: W, h: H)
        XCTAssertEqual(rotated, HandCameraModel(fx: 500, fy: 510, cx: 310, cy: 190))
        let pose = ScenePose(rotation: HeadFrames.uprightCameraInNative(.topRight), translation: .zero)
        let p = HandProcessor.backProject(u: W - u, v: H - v, z: z, camera: rotated, pose: pose)
        XCTAssertEqual(p.0, pn.x, accuracy: 1e-6); XCTAssertEqual(p.1, pn.y, accuracy: 1e-6); XCTAssertEqual(p.2, pn.z, accuracy: 1e-6)
        XCTAssertEqual(native.rotated(90, w: W, h: H), HandCameraModel(fx: 510, fy: 500, cx: 190, cy: 330))
        XCTAssertEqual(native.scaled(0.5), HandCameraModel(fx: 250, fy: 255, cx: 165, cy: 85))
    }

    func testImageRotated90And270RecoverTheSameNativePoint() {
        // regra de pixels do Android: 90° → (H − v, u); 270° → (v, W − u)
        let native = HandCameraModel(fx: 500, fy: 510, cx: 330, cy: 170)
        let W: Float = 640, H: Float = 360
        let pn = SIMD3<Float>(0.05, -0.02, -0.4)
        let z = -pn.z
        let u = native.cx + native.fx * pn.x / z, v = native.cy + native.fy * (-pn.y) / z
        for (rot, px) in [(90, (H - v, u)), (270, (v, W - u))] {
            let cam = native.rotated(rot, w: W, h: H)
            let pose = ScenePose(rotation: HeadFrames.uprightCameraInNative(rotation: rot), translation: .zero)
            let p = HandProcessor.backProject(u: px.0, v: px.1, z: z, camera: cam, pose: pose)
            XCTAssertEqual(p.0, pn.x, accuracy: 1e-5, "\(rot)"); XCTAssertEqual(p.1, pn.y, accuracy: 1e-5, "\(rot)")
            XCTAssertEqual(p.2, pn.z, accuracy: 1e-5, "\(rot)")
        }
    }

    func testUprightRotationFollowsGravityWithHysteresis() {
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(-1, 0, 0), current: 180), 0)    // headset, topo à esquerda
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(1, 0, 0), current: 0), 180)     // headset, topo à direita
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(0, -1, 0), current: 0), 90)     // na mão, em pé
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(0, 1, 0), current: 0), 270)     // em pé, de cabeça para baixo
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(0, 0, -1), current: 90), 90)    // deitado na mesa: mantém
        XCTAssertEqual(HeadFrames.uprightRotation(gravity: Vec3(-0.7, -0.7, 0), current: 90), 90) // a 45°: mantém
    }

    func testPinchRatioOpenAndClosedAndTinyGhost() throws {
        let open = try XCTUnwrap(HandProcessor.pinchRatio(Synth.hand(depth: 0.4, u0: 300, v0: 250), width: Synth.W, height: Synth.H, ghostScale: 1))
        // polegar-indicador 8,06 cm ÷ pulso-médio 8,56 cm, em 3D e em 2D (mão paralela à imagem)
        let expected = Float((0.04 * 0.04 + 0.07 * 0.07).squareRoot() / (0.01 * 0.01 + 0.085 * 0.085).squareRoot())
        XCTAssertEqual(open, expected, accuracy: 1e-4)
        let closed = try XCTUnwrap(HandProcessor.pinchRatio(Synth.hand(depth: 0.4, u0: 300, v0: 250, pinch: true), width: Synth.W, height: Synth.H, ghostScale: 1))
        XCTAssertEqual(closed, 0, accuracy: 1e-6)
        // pulso→médio < 12 px: fantasma (a 4 m a mão tem ~11 px)
        XCTAssertNil(HandProcessor.pinchRatio(Synth.hand(depth: 4, u0: 300, v0: 250), width: Synth.W, height: Synth.H, ghostScale: 1))
    }
}

final class HandProcessorTests: XCTestCase {
    private func run(_ p: inout HandProcessor, _ hands: [HandLandmarks], at t: Double, want: Int = 2) -> HandsFrame {
        p.process(hands, geometry: Synth.geometry, pose: .identity, handScale: 1, wantHands: want, now: t, t0: 0, submitted: t - 0.01)
    }

    func testHandBecomesValidAfterTwoDetectionsAtTheProjectedPosition() {
        var p = HandProcessor()
        let h = Synth.hand(depth: 0.4, u0: 200, v0: 250)
        XCTAssertFalse(run(&p, [h], at: 1.0).valid.contains(true))         // 1 detecção: ainda não
        let f = run(&p, [h], at: 1.033)
        XCTAssertEqual(f.valid, [true, false])                             // "Right" invertido (imagem não espelhada) → esquerda
        // pulso: ((u0 − cx)·z/f, −(v0 − cy)·z/f, −z) no olho (pose identidade)
        XCTAssertEqual(f.pts[0][0], (200 - 320) * 0.4 / 500, accuracy: 1e-4)
        XCTAssertEqual(f.pts[0][1], -(250 - 180) * 0.4 / 500, accuracy: 1e-4)
        XCTAssertEqual(f.pts[0][2], -0.4, accuracy: 1e-4)
        XCTAssertEqual(f.latency, 0.01, accuracy: 1e-9)
    }

    func testTwoHandsGetSidesByImagePositionAndCalibrateTheLabel() {
        var p = HandProcessor()
        let a = Synth.hand(depth: 0.4, u0: 120, v0: 250, label: "Right")      // à esquerda na imagem
        let b = Synth.hand(depth: 0.4, u0: 520, v0: 250, label: "Left")
        _ = run(&p, [a, b], at: 1.0)
        let f = run(&p, [b, a], at: 1.033)
        XCTAssertEqual(f.valid, [true, true])
        XCTAssertLessThan(f.pts[0][0], f.pts[1][0])                        // esquerda tem x menor
        XCTAssertEqual(p.swapVotes, 5)                                     // +1 por quadro: o rótulo vem trocado
        XCTAssertEqual(Set(f.overlay.map { $0.slot }), [0, 1])
    }

    func testOnlyOneHandWhenOneIsRequestedAndDuplicatesAreMerged() {
        var p = HandProcessor()
        let a = Synth.hand(depth: 0.4, u0: 120, v0: 250, score: 0.9)
        let b = Synth.hand(depth: 0.4, u0: 520, v0: 250, score: 0.8)
        _ = run(&p, [a, b], at: 1.0, want: 1)
        XCTAssertEqual(run(&p, [a, b], at: 1.033, want: 1).valid.filter { $0 }.count, 1)
        var q = HandProcessor()
        _ = run(&q, [a, a], at: 1.0)
        XCTAssertEqual(run(&q, [a, a], at: 1.033).valid.filter { $0 }.count, 1)
    }

    func testNewHandFartherThan80cmIsAGhost() {
        var p = HandProcessor()
        let far = Synth.hand(depth: 1.0, u0: 300, v0: 250)
        _ = run(&p, [far], at: 1.0)
        XCTAssertEqual(run(&p, [far], at: 1.033).valid, [false, false])
    }

    func testPinchHysteresisAndRelease() {
        var p = HandProcessor()
        let pinch = Synth.hand(depth: 0.4, u0: 300, v0: 250, pinch: true)
        let open = Synth.hand(depth: 0.4, u0: 300, v0: 250)
        _ = run(&p, [pinch], at: 1.0)
        let f = run(&p, [pinch], at: 1.033)
        XCTAssertEqual(f.pinch[0], true)
        XCTAssertEqual(f.ratio[0], 0.09, accuracy: 1e-4)                    // 0,7·0 + 0,3·(0,7·0 + 0,3·1)
        XCTAssertEqual(f.events, ["mão esquerda apareceu", "mão esquerda: pinça LIGOU (razão 0.09)"])
        XCTAssertEqual(f.overlay.first?.depth ?? 0, 0.4, accuracy: 1e-4)
        let g = run(&p, [open], at: 1.066)                                 // abriu rápido: solta no 1º quadro
        XCTAssertEqual(g.pinch[0], false)
        XCTAssertEqual(g.events, ["mão esquerda: pinça soltou (razão 0.69)"])
        XCTAssertEqual(g.valid[0], true)
    }

    func testLostHandIsHeld200msThenDropped() {
        var p = HandProcessor()
        let h = Synth.hand(depth: 0.4, u0: 300, v0: 250)
        _ = run(&p, [h], at: 1.0)
        _ = run(&p, [h], at: 1.033)
        XCTAssertEqual(run(&p, [], at: 1.2).valid[0], true)
        XCTAssertEqual(run(&p, [], at: 1.25).valid[0], false)
    }
}

final class HandOutputTests: XCTestCase {
    private func frame(vel: Float, latency: Double, arrival: Double) -> HandsFrame {
        HandsFrame(valid: [true, false], pts: [[Float](repeating: 0, count: 63), [Float](repeating: 0, count: 63)],
                   vel: [[vel, 0, 0], [0, 0, 0]], pinch: [true, false], ratio: [0.2, 1], closing: [false, false],
                   latency: latency, arrival: arrival, overlay: [])
    }

    func testPredictionUsesLatencyAndCameraDelayAndExpires() {
        var r = HandRenderPredictor()
        // idade = (0 + 0,02 + 0,03)·0,8 = 0,04 s → x = 1 m/s · 0,04 s
        let o = r.update(frame(vel: 1, latency: 0.02, arrival: 5.0), now: 5.0, cameraLatency: 0.03)
        XCTAssertEqual(o.valid, [true, false]); XCTAssertEqual(o.pinch, [true, false])
        XCTAssertEqual(o.pts[0][0], 0.04, accuracy: 1e-6); XCTAssertEqual(o.pts[0][3], 0.04, accuracy: 1e-6)
        var r2 = HandRenderPredictor()
        XCTAssertEqual(r2.update(frame(vel: 1, latency: 0.4, arrival: 5.0), now: 5.0, cameraLatency: 0.2).pts[0][0], 0.14, accuracy: 1e-6)
        XCTAssertEqual(r.update(frame(vel: 1, latency: 0.02, arrival: 5.0), now: 5.31, cameraLatency: 0.03).valid, [false, false])
    }

    private func output(_ pts: [(Int, SIMD3<Float>)], fill: SIMD3<Float>) -> HandsOutput {
        var o = HandsOutput()
        o.valid = [false, true]; o.pinch = [false, true]; o.ratio = [1, 0.3]
        var p = [Float](repeating: 0, count: 63)
        for i in 0..<21 { p[i * 3] = fill.x; p[i * 3 + 1] = fill.y; p[i * 3 + 2] = fill.z }
        for (i, v) in pts { p[i * 3] = v.x; p[i * 3 + 1] = v.y; p[i * 3 + 2] = v.z }
        o.pts[1] = p
        return o
    }

    func testPacketIsRelativeToTheHeadAndAlignedToItsYaw() {
        var b = HandPacketBuilder()
        // olhando para +y da cena; palma 10 cm à direita, 40 cm à frente, 20 cm abaixo da cabeça; pinça (4 e 8) bem na
        // frente do olho → direção para a frente, mesmo com a palma ao lado e abaixo
        let o = output([(9, SIMD3(0.1, 0.5, 1.4)), (4, SIMD3(-0.01, 0.4, 1.6)), (8, SIMD3(0.01, 0.4, 1.6))], fill: SIMD3(0.1, 0.4, 1.4))
        let r = b.build(o, gaze: Vec3(0, 1, 0), head: Vec3(0, 0, 1.6))
        XCTAssertEqual(r.flags, Kbt.HandFlag.pos | Kbt.HandFlag.pinch)
        XCTAssertEqual(r.left, KbtHandSide(ratio: 1))
        XCTAssertEqual(r.right.flags, Kbt.HandSideFlag.tracked | Kbt.HandSideFlag.pinch)
        XCTAssertEqual(r.right.pos.x, 0.1, accuracy: 1e-5); XCTAssertEqual(r.right.pos.y, -0.2, accuracy: 1e-5)
        XCTAssertEqual(r.right.pos.z, -0.42, accuracy: 1e-5)               // palma = média de 0,5,9,13,17
        XCTAssertEqual(r.right.aim.z, -1, accuracy: 1e-5)                  // para a frente = −z
        XCTAssertEqual(r.right.aim.x, 0, accuracy: 1e-5); XCTAssertEqual(r.right.aim.y, 0, accuracy: 1e-5)
        // pinça 40 cm à frente e 40 cm à direita do olho: aponta 45° para a direita, seja qual for o giro do pulso
        let oR = output([(4, SIMD3(0.4, 0.4, 1.6)), (8, SIMD3(0.4, 0.4, 1.6))], fill: SIMD3(0, 0.3, 1.2))
        let rR = b.build(oR, gaze: Vec3(0, 1, 0), head: Vec3(0, 0, 1.6))
        XCTAssertEqual(rR.right.aim.x, Float(0.5).squareRoot(), accuracy: 1e-5); XCTAssertEqual(rR.right.aim.z, -(Float(0.5).squareRoot()), accuracy: 1e-5)
        XCTAssertEqual(r.right.ratio, 0.3)
        // olhando para +x da cena: um ponto em −y da cena fica à DIREITA
        var b2 = HandPacketBuilder()
        let o2 = output([], fill: SIMD3(0, -0.3, 1.6))
        let r2 = b2.build(o2, gaze: Vec3(1, 0, 0), head: Vec3(0, 0, 1.6), sendPos: true, sendPinch: false)
        XCTAssertEqual(r2.flags, Kbt.HandFlag.pos)
        XCTAssertEqual(r2.right.pos.x, 0.3, accuracy: 1e-5); XCTAssertEqual(r2.right.pos.z, 0, accuracy: 1e-5)
        // olhando quase na vertical (|g_xy| ≤ 0,25): mantém a última frente
        let r3 = b2.build(o2, gaze: Vec3(0.1, 0, -0.99), head: Vec3(0, 0, 1.6))
        XCTAssertEqual(r3.right.pos.x, 0.3, accuracy: 1e-5)
        XCTAssertEqual(KbtHandPacket(deviceId: 1, session: 2, seq: 3, timeUs: 4, flags: r.flags, left: r.left, right: r.right).encode().count, 92)
    }

    /// Clique firme (só iOS): a mira para enquanto os dedos fecham e logo depois da pinça; falha curta não solta.
    func testFirmClickFreezesTheAimAndBridgesShortPinchDropouts() {
        func hand(pinchX: Float, pinch: Bool, closing: Bool) -> HandsOutput {
            var o = output([(4, SIMD3(pinchX, 0.4, 1.6)), (8, SIMD3(pinchX, 0.4, 1.6))], fill: SIMD3(0, 0.3, 1.4))
            o.pinch[1] = pinch; o.closing[1] = closing
            return o
        }
        var b = HandPacketBuilder()
        let g = Vec3(0, 1, 0), h = Vec3(0, 0, 1.6)
        let a0 = b.build(hand(pinchX: 0, pinch: false, closing: false), gaze: g, head: h, now: 1.0, clickFreeze: 0.12).right
        XCTAssertEqual(a0.aim.x, 0, accuracy: 1e-5)
        // dedos fechando e a mão escorrega 40 cm para a direita: a mira fica onde estava
        let a1 = b.build(hand(pinchX: 0.4, pinch: false, closing: true), gaze: g, head: h, now: 1.02, clickFreeze: 0.12).right
        XCTAssertEqual(a1.aim.x, 0, accuracy: 1e-5)
        // pinça fechou: continua parada por 120 ms, com o gatilho apertado
        let a2 = b.build(hand(pinchX: 0.4, pinch: true, closing: false), gaze: g, head: h, now: 1.04, clickFreeze: 0.12).right
        XCTAssertEqual(a2.aim.x, 0, accuracy: 1e-5); XCTAssertEqual(a2.flags & Kbt.HandSideFlag.pinch, Kbt.HandSideFlag.pinch)
        // uma falha de 30 ms na pinça não solta o gatilho
        let a3 = b.build(hand(pinchX: 0.4, pinch: false, closing: false), gaze: g, head: h, now: 1.10, clickFreeze: 0.12).right
        XCTAssertEqual(a3.flags & Kbt.HandSideFlag.pinch, Kbt.HandSideFlag.pinch)
        // pinça segurada depois do congelamento: a mira volta a seguir a mão (arrastar)
        let a4 = b.build(hand(pinchX: 0.4, pinch: true, closing: false), gaze: g, head: h, now: 1.20, clickFreeze: 0.12).right
        XCTAssertEqual(a4.aim.x, Float(0.5).squareRoot(), accuracy: 1e-5)
        // solta de verdade (mais de 50 ms sem pinça): gatilho solto
        _ = b.build(hand(pinchX: 0.4, pinch: false, closing: false), gaze: g, head: h, now: 1.30, clickFreeze: 0.12)
        let a5 = b.build(hand(pinchX: 0.4, pinch: false, closing: false), gaze: g, head: h, now: 1.36, clickFreeze: 0.12).right
        XCTAssertEqual(a5.flags & Kbt.HandSideFlag.pinch, 0)
        // dedos meio fechados por muito tempo ("fechando" preso): depois de 0,3 s a mira volta a seguir a mão
        var bc = HandPacketBuilder()
        _ = bc.build(hand(pinchX: 0, pinch: false, closing: false), gaze: g, head: h, now: 2.0, clickFreeze: 0.12)
        XCTAssertEqual(bc.build(hand(pinchX: 0.4, pinch: false, closing: true), gaze: g, head: h, now: 2.1, clickFreeze: 0.12).right.aim.x, 0, accuracy: 1e-5)
        XCTAssertEqual(bc.build(hand(pinchX: 0.4, pinch: false, closing: true), gaze: g, head: h, now: 2.5, clickFreeze: 0.12).right.aim.x,
                       Float(0.5).squareRoot(), accuracy: 1e-5)
        // clickFreeze 0 = sem congelar (como antes)
        var b0 = HandPacketBuilder()
        _ = b0.build(hand(pinchX: 0, pinch: false, closing: false), gaze: g, head: h, now: 1.0)
        XCTAssertEqual(b0.build(hand(pinchX: 0.4, pinch: false, closing: true), gaze: g, head: h, now: 1.02).right.aim.x,
                       Float(0.5).squareRoot(), accuracy: 1e-5)
    }
}

final class HandPoseIntegrationTests: XCTestCase {
    // Aparelho deitado com o topo à ESQUERDA, olhando para +y do mundo: cabeça x → mundo x, y → mundo z, z → mundo −y.
    // R (aparelho → mundo) escrita à mão: colunas (0,0,1), (−1,0,0), (0,−1,0); quaternion (0,5; 0,5; −0,5; 0,5).
    private let forward = MotionSample(attitude: Quat(w: 0.5, x: 0.5, y: -0.5, z: 0.5), gravity: Vec3(-1, 0, 0), timestamp: 10)

    private func close(_ a: Vec3, _ b: Vec3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: 1e-9, file: file, line: line)
    }

    func testThreeDoFHandPoseAndGazeFollowTheHead() {
        let e = HeadTrackingEngine(mode: .threeDoF, landscape: .topLeft)
        XCTAssertNotNil(e.ingest(forward, now: 10))
        close(e.headInScene.gaze, Vec3(0, 1, 0))
        let p = e.handPose(cameraToWorld: nil)
        close(p.rotation * Vec3(1, 0, 0), Vec3(1, 0, 0))       // direita do olho → direita da cena
        close(p.rotation * Vec3(0, 1, 0), Vec3(0, 0, 1))       // cima → cima
        close(p.rotation * Vec3(0, 0, -1), Vec3(0, 1, 0))      // frente → frente
        close(p.translation, .zero)
    }

    func testSixDoFHandPoseUsesTheARKitCameraLikeEyeToSceneFromAr() {
        let e = HeadTrackingEngine(mode: .sixDoF, landscape: .topLeft)
        _ = e.ingest(forward, now: 10)
        e.ingest(ARSample(position: .zero, zColumn: Vec3(0, 0, 1), tracking: .normal, frameTime: 10, arrivalTime: 10.01))
        // câmera do ARKit (eixos nativos = em pé com o topo à esquerda) 10 cm à direita e 20 cm à frente da origem
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(0.1, 0, -0.2, 1)
        let p = e.handPose(cameraToWorld: m)
        close(p.rotation * Vec3(0, 0, -1), Vec3(0, 1, 0))
        close(p.rotation * Vec3(0, 1, 0), Vec3(0, 0, 1))
        XCTAssertEqual(p.translation.x, 0.1, accuracy: 1e-6); XCTAssertEqual(p.translation.y, 0.2, accuracy: 1e-6)
        // sem quadro do AR rastreando: cai na pose do giroscópio
        close(e.handPose(cameraToWorld: nil).rotation * Vec3(0, 0, -1), Vec3(0, 1, 0))
    }

    func testLandscapeMismatchIsReportedFromGravity() {
        let right = HeadTrackingEngine(mode: .threeDoF, landscape: .topRight)       // escolhido errado
        let left = HeadTrackingEngine(mode: .threeDoF, landscape: .topLeft)
        for k in 0..<HeadTrackingEngine.mismatchAfter {
            var s = forward; s.timestamp = 10 + Double(k) * 0.01
            _ = right.ingest(s, now: s.timestamp); _ = left.ingest(s, now: s.timestamp)
        }
        XCTAssertTrue(right.snapshot.landscapeMismatch)
        XCTAssertFalse(left.snapshot.landscapeMismatch)
    }
}

/// Quadro YCbCr 4:2:0 "full range" preenchido (luma pela função, croma neutra).
private func makeYCbCr(width: Int, height: Int, y: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attrs, &pb), kCVReturnSuccess)
        let b = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(b, [])
        let yp = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let yr = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for r in 0..<height { for c in 0..<width { yp[r * yr + c] = y(c, r) } }
        let cp = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
        let cr = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        for r in 0..<(height / 2) { for c in 0..<width { cp[r * cr + c] = 128 } }      // sem cor
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
}

final class HandImageTests: XCTestCase {
    private func ycbcr(width: Int, height: Int, y: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        try makeYCbCr(width: width, height: height, y: y)
    }

    private func bgra(_ pb: CVPixelBuffer, x: Int, y: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let o = y * CVPixelBufferGetBytesPerRow(pb) + x * 4
        return [p[o], p[o + 1], p[o + 2], p[o + 3]]
    }

    func testGrayFrameIsReducedAndConvertedToBGRA() throws {
        let src = try ycbcr(width: 128, height: 72) { _, _ in 200 }
        let job = HandFrameJob()
        XCTAssertTrue(job.copy(from: src, targetWidth: 64))
        XCTAssertEqual(job.width, 64); XCTAssertEqual(job.height, 36)
        let out = try XCTUnwrap(HandImageConverter().convert(job))
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(out), kCVPixelFormatType_32BGRA)
        let px = bgra(out, x: 10, y: 10)
        for c in 0..<3 { XCTAssertEqual(Int(px[c]), 200, accuracy: 1) }
        XCTAssertEqual(px[3], 255)
    }

    func testRotation180PutsTheLastNativePixelFirst() throws {
        let src = try ycbcr(width: 64, height: 32) { c, r in UInt8(c * 2 + (r == 31 ? 100 : 0) > 255 ? 255 : c * 2 + (r == 31 ? 100 : 0)) }
        let job = HandFrameJob()
        XCTAssertTrue(job.copy(from: src, targetWidth: 64))                 // sem redução: cópia exata
        job.rotation = 180
        let out = try XCTUnwrap(HandImageConverter().convert(job))
        // (0,0) girado = nativo (63, 31): 63·2 + 100 = 226
        XCTAssertEqual(Int(bgra(out, x: 0, y: 0)[0]), 226, accuracy: 1)
        XCTAssertEqual(Int(bgra(out, x: 63, y: 31)[0]), 0, accuracy: 1)
    }

    func testRotation90SwapsSizeAndFollowsThePixelRule() throws {
        // 90° horário: nativo (u, v) → (H − 1 − v, u)
        let src = try ycbcr(width: 64, height: 32) { c, r in UInt8(c * 2 + (r == 31 ? 100 : 0)) }
        let job = HandFrameJob()
        XCTAssertTrue(job.copy(from: src, targetWidth: 64))
        job.rotation = 90
        XCTAssertEqual(job.outputWidth, 32); XCTAssertEqual(job.outputHeight, 64)
        let out = try XCTUnwrap(HandImageConverter().convert(job))
        XCTAssertEqual(CVPixelBufferGetWidth(out), 32); XCTAssertEqual(CVPixelBufferGetHeight(out), 64)
        XCTAssertEqual(Int(bgra(out, x: 0, y: 0)[0]), 100, accuracy: 1)        // nativo (0, 31)
        XCTAssertEqual(Int(bgra(out, x: 31, y: 63)[0]), 126, accuracy: 1)      // nativo (63, 0)
        job.rotation = 270                                                       // (v, W − 1 − u)
        let out2 = try XCTUnwrap(HandImageConverter().convert(job))
        XCTAssertEqual(Int(bgra(out2, x: 31, y: 0)[0]), 226, accuracy: 1)      // nativo (63, 31)
        XCTAssertEqual(Int(bgra(out2, x: 0, y: 63)[0]), 0, accuracy: 1)        // nativo (0, 0)
    }

    func testOnlyBiplanarYCbCrIsAccepted() {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &pb)
        XCTAssertFalse(HandFrameJob().copy(from: pb!, targetWidth: 16))
    }
}

/// MediaPipe REAL (CPU, simulador) pelo caminho completo do rastreador: quadro YCbCr → cópia → BGRA → `.video` →
/// processamento. Imagem preta: nenhuma mão (não prova detecção de mãos de verdade, que exige o aparelho).
final class HandTrackerPipelineTests: XCTestCase {
    func testBlackFrameGoesThroughTheWholePipelineWithNoHands() throws {
        let t = HandTracker(config: .init(maxHands: 2, maxFps: 60, cpuOnly: true, modelBundle: Bundle(for: Self.self)))
        XCTAssertTrue(t.isBusy)                                             // sem modelo carregado, recusa quadros
        t.start()
        defer { t.stop() }
        let ready = expectation(description: "modelo carregado")
        DispatchQueue.global().async {
            while t.isBusy && t.diagnostics.stage != "FALHA" { usleep(20_000) }
            ready.fulfill()
        }
        wait(for: [ready], timeout: 60)
        XCTAssertEqual(t.diagnostics.stage, "pronto", t.diagnostics.lastError)
        let pb: CVPixelBuffer? = try makeYCbCr(width: 1280, height: 720) { _, _ in 0 }
        let k = simd_float3x3(columns: (SIMD3(1000, 0, 0), SIMD3(0, 1000, 0), SIMD3(640, 360, 1)))
        for i in 0..<3 {
            t.consume(CameraFrame(pixelBuffer: pb!, timestamp: 100 + Double(i) * 0.033, intrinsics: k, imageWidth: 1280,
                                  imageHeight: 720, cameraToWorld: nil, orientation: .up))
            let done = expectation(description: "quadro \(i)")
            DispatchQueue.global().async {
                let deadline = Date().addingTimeInterval(20)
                while t.diagnostics.processed + t.diagnostics.errors <= UInt64(i) && Date() < deadline { usleep(10_000) }
                done.fulfill()
            }
            wait(for: [done], timeout: 25)
        }
        let d = t.diagnostics
        XCTAssertEqual(d.errors, 0, d.lastError)
        XCTAssertEqual(d.processed, 3)
        XCTAssertEqual(d.lastHands, 0)
        XCTAssertEqual(d.imageSize, "640×360")
        XCTAssertEqual(t.latest?.valid, [false, false])
    }
}
