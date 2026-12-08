import CoreVideo
import ImageIO
import StormCore
@testable import StormRender
@testable import StormTracking
import XCTest
import simd

// Testes da Fase 4 (rastreamento da cabeça).
//
// Regra: os valores esperados NÃO são gerados pelas funções testadas. As orientações de entrada são montadas aqui com
// um quaternion de Hamilton escrito no próprio teste (`T`), e o esperado vem do raciocínio físico de cada caso
// (ex.: "virar 90° para a esquerda = +90° em torno do +y do SteamVR"), conferido também com o vetor "frente".

/// Álgebra de quaternions SÓ DO TESTE (independente de `Quat`/`Mat3`).
private enum T {
    typealias Q = (w: Double, x: Double, y: Double, z: Double)
    typealias V = (x: Double, y: Double, z: Double)

    static func q(_ axis: V, _ deg: Double) -> Q {
        let a = deg * .pi / 360, n = (axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        return (cos(a), axis.x / n * sin(a), axis.y / n * sin(a), axis.z / n * sin(a))
    }

    static func mul(_ a: Q, _ b: Q) -> Q {
        (a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
         a.w * b.x + b.w * a.x + (a.y * b.z - a.z * b.y),
         a.w * b.y + b.w * a.y + (a.z * b.x - a.x * b.z),
         a.w * b.z + b.w * a.z + (a.x * b.y - a.y * b.x))
    }

    static func conj(_ a: Q) -> Q { (a.w, -a.x, -a.y, -a.z) }

    /// v' = v + 2w(u×v) + 2u×(u×v)
    static func rot(_ q: Q, _ v: V) -> V {
        func cross(_ a: V, _ b: V) -> V { (a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        let u: V = (q.x, q.y, q.z)
        let t = cross(u, v), tt = cross(u, t)
        return (v.x + 2 * q.w * t.x + 2 * tt.x, v.y + 2 * q.w * t.y + 2 * tt.y, v.z + 2 * q.w * t.z + 2 * tt.z)
    }

    /// Ângulo (graus) entre duas rotações, ignorando o sinal. Usa `2·atan2(|v|, |w|)` do quaternion relativo, preciso
    /// perto de zero (com `acos` do produto escalar, ângulos abaixo de ~1,7e-6° não são representáveis em Double).
    static func angle(_ a: Q, _ b: Quat) -> Double {
        let r = mul(conj(a), (b.w, b.x, b.y, b.z))
        let v = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
        return 2 * atan2(v, abs(r.w)) * 180 / .pi
    }

    static func quat(_ a: Q) -> Quat { Quat(w: a.w, x: a.x, y: a.y, z: a.z) }
    static func vec(_ v: V) -> Vec3 { Vec3(v.x, v.y, v.z) }

    /// Celular no headset, TOPO À DIREITA, olhando para o +y do mundo do sensor (z para cima), sem inclinação.
    /// Aparelho → mundo: +x do aparelho (borda direita em retrato) aponta para BAIXO, +y (topo) para a DIREITA da
    /// cabeça (+x do mundo) e +z (sai da tela, para os olhos) para TRÁS (−y do mundo). = Ry(90°)·Rx(90°).
    static let neutralTopRight: Q = mul(q((0, 1, 0), 90), q((1, 0, 0), 90))
    /// Topo à ESQUERDA: +x do aparelho para CIMA, +y para a ESQUERDA (−x), +z para trás. = Ry(−90°)·Rx(90°).
    static let neutralTopLeft: Q = mul(q((0, 1, 0), -90), q((1, 0, 0), 90))

    static let identity: Q = (1, 0, 0, 0)
}

private func same(_ a: T.V, _ b: T.V, _ eps: Double = 1e-9) -> Bool {
    abs(a.x - b.x) < eps && abs(a.y - b.y) < eps && abs(a.z - b.z) < eps
}

private func sample(_ q: T.Q, t: Double, rate: T.V = (0, 0, 0)) -> MotionSample {
    // gravidade no referencial do aparelho = q* · (0, 0, −1) · q (aparelho → mundo, Hamilton)
    let g = T.rot(T.conj(q), (0, 0, -1))
    return MotionSample(attitude: T.quat(q), gravity: T.vec(g), rotationRate: T.vec(rate), timestamp: t)
}

final class HeadMathTests: XCTestCase {
    /// Confere os próprios vetores de entrada contra a descrição física (protege o teste de um erro no teste).
    func testInputVectorsMatchThePhysicalDescription() {
        let r = T.neutralTopRight
        XCTAssertTrue(same(T.rot(r, (1, 0, 0)), (0, 0, -1)))
        XCTAssertTrue(same(T.rot(r, (0, 1, 0)), (1, 0, 0)))
        XCTAssertTrue(same(T.rot(r, (0, 0, 1)), (0, -1, 0)))
        let l = T.neutralTopLeft
        XCTAssertTrue(same(T.rot(l, (1, 0, 0)), (0, 0, 1)))
        XCTAssertTrue(same(T.rot(l, (0, 1, 0)), (-1, 0, 0)))
        XCTAssertTrue(same(T.rot(l, (0, 0, 1)), (0, -1, 0)))
    }

    private func head(_ device: T.Q, _ l: HeadsetLandscape = .topRight, heading0: Double = 0) -> Quat {
        Quat.from(HeadFrames.headRotation(deviceToWorld: T.quat(device).matrix, landscape: l, heading0: heading0))
    }

    func testNeutralPoseIsIdentityInBothLandscapes() {
        XCTAssertLessThan(T.angle(T.identity, head(T.neutralTopRight, .topRight)), 1e-6)
        XCTAssertLessThan(T.angle(T.identity, head(T.neutralTopLeft, .topLeft)), 1e-6)
    }

    /// Lado errado: com o celular de topo à esquerda e a configuração "topo à direita", a imagem fica de cabeça para
    /// baixo (180° em torno do eixo da frente). Mostra que o lado importa e não é corrigido "no chute".
    func testWrongLandscapeIsUpsideDown() {
        let q = head(T.neutralTopLeft, .topRight)
        XCTAssertLessThan(T.angle(T.q((0, 0, 1), 180), q), 1e-6)
    }

    /// Virar a cabeça 90° para a ESQUERDA (no mundo: girar +90° em torno do z para cima) = +90° em torno do +y do
    /// SteamVR; a frente (−z) passa a apontar para −x.
    func testYawLeft90() {
        for (n, l) in [(T.neutralTopRight, HeadsetLandscape.topRight), (T.neutralTopLeft, .topLeft)] {
            let q = head(T.mul(T.q((0, 0, 1), 90), n), l)
            XCTAssertLessThan(T.angle(T.q((0, 1, 0), 90), q), 1e-6, "\(l)")
            let f = T.rot((q.w, q.x, q.y, q.z), (0, 0, -1))
            XCTAssertTrue(same(f, (-1, 0, 0), 1e-6))
        }
    }

    func testYawRight90And180() {
        XCTAssertLessThan(T.angle(T.q((0, 1, 0), -90), head(T.mul(T.q((0, 0, 1), -90), T.neutralTopRight))), 1e-6)
        XCTAssertLessThan(T.angle(T.q((0, 1, 0), 180), head(T.mul(T.q((0, 0, 1), 180), T.neutralTopRight))), 1e-6)
    }

    /// Olhar 30° para CIMA: no mundo, girar +30° em torno do eixo "direita" (+x); no SteamVR, +30° em torno do +x.
    func testPitchUp30() {
        for (n, l) in [(T.neutralTopRight, HeadsetLandscape.topRight), (T.neutralTopLeft, .topLeft)] {
            let q = head(T.mul(T.q((1, 0, 0), 30), n), l)
            XCTAssertLessThan(T.angle(T.q((1, 0, 0), 30), q), 1e-6, "\(l)")
            let f = T.rot((q.w, q.x, q.y, q.z), (0, 0, -1))
            XCTAssertEqual(f.y, sin(30 * .pi / 180), accuracy: 1e-9)    // frente subiu
        }
    }

    /// Inclinar a cabeça para a DIREITA (orelha direita para baixo) 20°: no mundo, +20° em torno da frente (+y);
    /// no SteamVR, −20° em torno do +z (o eixo "direita" desce).
    func testRollRightEarDown20() {
        for (n, l) in [(T.neutralTopRight, HeadsetLandscape.topRight), (T.neutralTopLeft, .topLeft)] {
            let q = head(T.mul(T.q((0, 1, 0), 20), n), l)
            XCTAssertLessThan(T.angle(T.q((0, 0, 1), -20), q), 1e-6, "\(l)")
            let right = T.rot((q.w, q.x, q.y, q.z), (1, 0, 0))
            XCTAssertLessThan(right.y, 0)
        }
    }

    /// Movimento combinado: virar 40° à esquerda e depois olhar 25° para baixo (ordem do corpo: yaw, depois pitch).
    func testCombinedYawThenPitch() {
        let world = T.mul(T.q((0, 0, 1), 40), T.q((1, 0, 0), -25))
        let q = head(T.mul(world, T.neutralTopRight))
        XCTAssertLessThan(T.angle(T.mul(T.q((0, 1, 0), 40), T.q((1, 0, 0), -25)), q), 1e-6)
    }

    /// O recentro gira o mundo: olhando para o leste (rumo +90°) com heading0 = +90°, a pose vira a identidade.
    func testRecenterHeadingRemovesInitialYaw() {
        let east = T.mul(T.q((0, 0, 1), -90), T.neutralTopRight)   // girar 90° à direita: frente = +x
        let r = T.quat(east).matrix
        XCTAssertEqual(HeadFrames.heading(deviceToWorld: r)!, .pi / 2, accuracy: 1e-9)
        XCTAssertLessThan(T.angle(T.identity, head(east, heading0: .pi / 2)), 1e-6)
        // olhando quase para cima não há rumo definido: não recentra (VrRenderer.kt:918)
        let up = T.mul(T.q((1, 0, 0), 89), T.neutralTopRight)
        XCTAssertNil(HeadFrames.heading(deviceToWorld: T.quat(up).matrix))
    }

    /// Mesma fórmula do painel do driver (driver.cpp L.headYpr): yaw + = esquerda, pitch + = cima, roll + = esquerda.
    func testYawPitchRollMatchesDriverPanelConvention() {
        let y = HeadFrames.yawPitchRollDegrees(T.quat(T.q((0, 1, 0), 90)))
        XCTAssertEqual(y.yaw, 90, accuracy: 1e-6); XCTAssertEqual(y.pitch, 0, accuracy: 1e-6)
        XCTAssertEqual(HeadFrames.yawPitchRollDegrees(T.quat(T.q((1, 0, 0), 30))).pitch, 30, accuracy: 1e-6)
        XCTAssertEqual(HeadFrames.yawPitchRollDegrees(T.quat(T.q((0, 0, 1), -20))).roll, -20, accuracy: 1e-6)
    }

    /// matriz → quaternion nos 4 ramos de Shepperd (traço positivo, e cada eixo dominante), com 180°.
    func testMatrixToQuatAllBranches() {
        for (axis, deg) in [((0.0, 0.0, 1.0), 30.0), ((1.0, 0.0, 0.0), 180.0), ((0.0, 1.0, 0.0), 180.0), ((0.0, 0.0, 1.0), 180.0),
                            ((1.0, 1.0, 0.0), 170.0)] {
            let e = T.q(axis, deg)
            // matriz montada pelas imagens dos eixos (rotação do próprio teste)
            let c0 = T.rot(e, (1, 0, 0)), c1 = T.rot(e, (0, 1, 0)), c2 = T.rot(e, (0, 0, 1))
            let m = Mat3.columns(T.vec(c0), T.vec(c1), T.vec(c2))
            XCTAssertLessThan(T.angle(e, Quat.from(m)), 1e-6, "\(axis) \(deg)")
        }
    }

    func testLandscapeMatricesAreProperRotations() {
        for l in HeadsetLandscape.allCases {
            let c = HeadFrames.headInDevice(l)
            let det = c[0, 0] * (c[1, 1] * c[2, 2] - c[1, 2] * c[2, 1]) - c[0, 1] * (c[1, 0] * c[2, 2] - c[1, 2] * c[2, 0])
                + c[0, 2] * (c[1, 0] * c[2, 1] - c[1, 1] * c[2, 0])
            XCTAssertEqual(det, 1, accuracy: 1e-12)
        }
        XCTAssertEqual(HeadsetLandscape.default, .topRight)          // Prefs.orientation: 0 → 2 (topo à direita)
        XCTAssertEqual(HeadsetLandscape.topLeft.rawValue, 1)
    }

    func testArRawAndSceneConversions() {
        // ARKit: y cima, −z frente → raw: z cima, y frente
        XCTAssertEqual(HeadFrames.arRaw(Vec3(0.1, 0.2, -0.3)), Vec3(0.1, 0.3, 0.2))
        // cena (y frente, z cima) → SteamVR (−z frente, y cima)
        XCTAssertEqual(HeadFrames.sceneToSteamVR(Vec3(0.1, 0.3, 0.2)), Vec3(0.1, 0.2, -0.3))
        XCTAssertEqual(HeadFrames.wrap(3 * .pi / 2), -.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(HeadFrames.wrap(-.pi), .pi, accuracy: 1e-12)
    }
}

final class PoseValidationTests: XCTestCase {
    func testRejectsNaNInfiniteAndDegenerateQuaternions() {
        XCTAssertNil(PoseValidator.normalized(Quat(w: .nan, x: 0, y: 0, z: 0)))
        XCTAssertNil(PoseValidator.normalized(Quat(w: .infinity, x: 0, y: 0, z: 0)))
        XCTAssertNil(PoseValidator.normalized(Quat(w: 0, x: 0, y: 0, z: 0)))
        XCTAssertNil(PoseValidator.normalized(Quat(w: 2, x: 0, y: 0, z: 0)))         // fora de 0,5..1,5 (driver)
        let n = PoseValidator.normalized(Quat(w: 1.2, x: 0, y: 0, z: 0))!
        XCTAssertEqual(n.norm, 1, accuracy: 1e-12)
        XCTAssertNil(PoseValidator.position(Vec3(.nan, 0, 0)))
        XCTAssertEqual(PoseValidator.position(nil), .some(nil))
    }

    func testTimestampsAreStrictlyIncreasing() {
        var c = MonotonicMicros()
        XCTAssertEqual(c.next(fromUptimeSeconds: 10, fallback: 0), 10_000_000)
        XCTAssertEqual(c.next(fromUptimeSeconds: 10, fallback: 0), 10_000_001)          // repetido → +1
        XCTAssertEqual(c.next(fromUptimeSeconds: 9, fallback: 0), 10_000_002)           // voltou → +1
        XCTAssertEqual(c.next(fromUptimeSeconds: .nan, fallback: 20_000_000), 20_000_000)
        XCTAssertEqual(c.corrected, 2)
    }

    func testPacketFlagsFollowTheAndroidRule() {
        let rot = HeadPose(quat: .identity, position: nil, timeUs: 1, recenterCount: 1)
        XCTAssertEqual(rot.flags, 0); XCTAssertEqual(rot.trackingMode, 0); XCTAssertEqual(rot.kbtPos, .zero)
        let six = HeadPose(quat: .identity, position: Vec3(0.1, 0.2, -0.3), timeUs: 1, recenterCount: 1)
        XCTAssertEqual(six.flags, Kbt.HeadFlag.pos); XCTAssertEqual(six.trackingMode, 1)
        XCTAssertEqual(six.kbtPos, KbtVec3(0.1, 0.2, -0.3))
    }
}

final class HeadTrackingEngineTests: XCTestCase {
    func testFirstSampleRecentersAndTurnsAreRelativeToIt() {
        let e = HeadTrackingEngine(mode: .threeDoF)
        XCTAssertTrue(e.snapshot.recenterPending)
        let east = T.mul(T.q((0, 0, 1), -90), T.neutralTopRight)
        let p0 = e.ingest(sample(east, t: 100), now: 100)!
        XCTAssertLessThan(T.angle(T.identity, p0.quat), 1e-5)
        XCTAssertEqual(p0.recenterCount, 1)
        XCTAssertNil(p0.position); XCTAssertEqual(p0.flags, 0)
        XCTAssertEqual(p0.timeUs, 100_000_000)
        // virar 90° à esquerda a partir dali
        let p1 = e.ingest(sample(T.mul(T.q((0, 0, 1), 90), east), t: 100.01), now: 100.01)!
        XCTAssertLessThan(T.angle(T.q((0, 1, 0), 90), p1.quat), 1e-5)
        XCTAssertEqual(p1.recenterCount, 1)
        // recentralizar de novo: a nova frente vira a identidade e a contagem sobe (o driver zera os buffers)
        e.requestRecenter()
        let p2 = e.ingest(sample(T.mul(T.q((0, 0, 1), 90), east), t: 100.02), now: 100.02)!
        XCTAssertLessThan(T.angle(T.identity, p2.quat), 1e-5)
        XCTAssertEqual(p2.recenterCount, 2)
    }

    func testRecenterWaitsWhileLookingStraightUp() {
        let e = HeadTrackingEngine(mode: .threeDoF)
        let up = T.mul(T.q((1, 0, 0), 89.5), T.neutralTopRight)
        let p = e.ingest(sample(up, t: 1), now: 1)!
        XCTAssertEqual(p.recenterCount, 0)
        XCTAssertTrue(e.snapshot.recenterPending)
        _ = e.ingest(sample(T.neutralTopRight, t: 1.01), now: 1.01)
        XCTAssertEqual(e.snapshot.recenterCount, 1)
    }

    func testInvalidSamplesAreCountedAndNotSent() {
        let e = HeadTrackingEngine(mode: .threeDoF)
        XCTAssertNil(e.ingest(MotionSample(attitude: Quat(w: .nan, x: 0, y: 0, z: 0), gravity: Vec3(0, 0, -1), timestamp: 1), now: 1))
        XCTAssertNil(e.ingest(MotionSample(attitude: Quat(w: 0, x: 0, y: 0, z: 0), gravity: Vec3(0, 0, -1), timestamp: 1), now: 1))
        XCTAssertEqual(e.snapshot.rejectedPoses, 2)
        XCTAssertNil(e.snapshot.lastPose)
    }

    /// Convenção do CoreMotion: com a gravidade coerente com aparelho → mundo, o veredito é "esperada"; se o
    /// quaternion vier na convenção inversa (conjugado), a gravidade prova isso e a pose continua certa.
    func testAttitudeConventionIsDecidedByGravity() {
        let tilted = T.mul(T.q((0, 0, 1), 30), T.neutralTopRight)
        let a = HeadTrackingEngine(mode: .threeDoF)
        for i in 0..<25 { _ = a.ingest(sample(tilted, t: 1 + Double(i) * 0.01), now: 1) }
        XCTAssertEqual(a.snapshot.convention.verdict, .hamilton)

        let b = HeadTrackingEngine(mode: .threeDoF)
        var last: HeadPose?
        for i in 0..<25 {
            var s = sample(tilted, t: 1 + Double(i) * 0.01)
            s.attitude = T.quat(T.conj(tilted))          // mesma postura, quaternion na convenção inversa
            last = b.ingest(s, now: 1)
        }
        XCTAssertEqual(b.snapshot.convention.verdict, .transposed)
        XCTAssertLessThan(T.angle(T.identity, last!.quat), 1e-5)   // recentrado de novo, já com a convenção certa
        XCTAssertEqual(b.snapshot.recenterCount, 2)
        // com o aparelho deitado de tela para cima as duas leituras coincidem: a amostra não vota
        var c = AttitudeConventionCheck()
        c.update(attitudeMatrix: .identity, gravity: Vec3(0, 0, -1))
        XCTAssertEqual(c.votesHamilton + c.votesTransposed, 0)
    }

    /// 6DoF sem quadro bom do ARKit: o pacote sai como 3DoF (flags 0), nunca com posição inventada.
    func testSixDoFFallsBackToRotationOnlyWithoutArTracking() {
        let e = HeadTrackingEngine(mode: .sixDoF)
        let p0 = e.ingest(sample(T.neutralTopRight, t: 10), now: 10)!
        XCTAssertNil(p0.position)
        e.ingest(ARSample(position: .zero, zColumn: Vec3(0, 0, 1), tracking: .limited("inicializando"), frameTime: 10, arrivalTime: 10.03))
        XCTAssertNil(e.ingest(sample(T.neutralTopRight, t: 10.04), now: 10.04)!.position)
        e.ingest(ARSample(position: .zero, zColumn: Vec3(0, 0, 1), tracking: .normal, frameTime: 10.05, arrivalTime: 10.08))
        let p = e.ingest(sample(T.neutralTopRight, t: 10.09), now: 10.09)!
        XCTAssertNotNil(p.position)
        XCTAssertEqual(p.flags, Kbt.HeadFlag.pos); XCTAssertEqual(p.trackingMode, 1)
        // ARKit volta a "limitado": fallback imediato
        e.ingest(ARSample(position: .zero, zColumn: Vec3(0, 0, 1), tracking: .limited("pouca luz"), frameTime: 10.1, arrivalTime: 10.12))
        XCTAssertNil(e.ingest(sample(T.neutralTopRight, t: 10.13), now: 10.13)!.position)
        // sem quadros por mais de 150 ms: também não há posição
        e.ingest(ARSample(position: .zero, zColumn: Vec3(0, 0, 1), tracking: .normal, frameTime: 10.14, arrivalTime: 10.15))
        XCTAssertNotNil(e.ingest(sample(T.neutralTopRight, t: 10.16), now: 10.16)!.position)
        XCTAssertNil(e.ingest(sample(T.neutralTopRight, t: 10.5), now: 10.5)!.position)
    }

    func testThreeDoFIgnoresArFrames() {
        let e = HeadTrackingEngine(mode: .threeDoF)
        _ = e.ingest(sample(T.neutralTopRight, t: 1), now: 1)
        e.ingest(ARSample(position: Vec3(1, 0, 0), zColumn: Vec3(0, 0, 1), tracking: .normal, frameTime: 1, arrivalTime: 1.01))
        XCTAssertNil(e.ingest(sample(T.neutralTopRight, t: 1.02), now: 1.02)!.position)
    }
}

final class PositionTrackerTests: XCTestCase {
    private let ahead = Vec3(0, 0, 1)        // câmera olhando para −z do AR
    private let imuAhead = (fx: 0.0, fy: 1.0)

    /// Alimenta quadros parados num ponto até a suavização e a velocidade assentarem.
    private func settle(_ p: inout PositionTracker, at pos: Vec3, from t0: Double, zCol: Vec3? = nil,
                        imu: (fx: Double, fy: Double)? = nil, heading0: Double = 0) -> (Vec3?, Double) {
        var t = t0, out: Vec3?
        for _ in 0..<120 {
            p.ingestFrame(cameraPosition: pos, cameraZColumn: zCol ?? ahead, imuForward: imu ?? imuAhead, angSpeed: 0,
                          tracking: true, frameTime: t - 0.03, arrivalTime: t)
            out = p.sample(now: t + 0.005, heading0: heading0)
            t += 1.0 / 60
        }
        return (out, t)
    }

    /// Modo câmera (`syncPass` do Android): a posição é a do último quadro, sem previsão nem suavização.
    func testCameraSyncUsesTheLastFrameAsIs() {
        var p = PositionTracker(), q = PositionTracker()
        let (_, t) = settle(&p, at: .zero, from: 1)
        _ = settle(&q, at: .zero, from: 1)
        for s in [true, false] {
            var x = s ? p : q
            x.ingestFrame(cameraPosition: Vec3(0.3, 0, 0), cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0,
                          tracking: true, frameTime: t - 0.03, arrivalTime: t)
            let out = x.sample(now: t + 0.005, heading0: 0, cameraSync: s)!
            if s { XCTAssertEqual(out.x, 0.3, accuracy: 1e-6) } else { XCTAssertLessThan(out.x, 0.29) }
        }
    }

    func testNoFrameNoPosition() {
        var p = PositionTracker()
        XCTAssertNil(p.sample(now: 1, heading0: 0))
    }

    /// Andar 0,1 m para a direita e 0,2 m para a frente (ARKit: +x, −z) = SteamVR (+0,1, 0, −0,2).
    func testMovementRightAndForward() {
        var p = PositionTracker()
        var (o, t) = settle(&p, at: .zero, from: 1)
        XCTAssertEqual(o!.x, 0, accuracy: 1e-6)
        (o, t) = settle(&p, at: Vec3(0.1, 0, -0.2), from: t)
        XCTAssertEqual(o!.x, 0.1, accuracy: 1e-3)
        XCTAssertEqual(o!.y, 0, accuracy: 1e-3)
        XCTAssertEqual(o!.z, -0.2, accuracy: 1e-3)
        _ = t
    }

    func testCrouchMovesDown() {
        var p = PositionTracker()
        let (_, t) = settle(&p, at: .zero, from: 1)
        let (o, _) = settle(&p, at: Vec3(0, -0.3, 0), from: t)
        XCTAssertEqual(o!.y, -0.3, accuracy: 1e-3)
    }

    /// Mundo do AR girado em relação ao do giroscópio: o usuário olha para a frente do AR (−z), que no giroscópio é o
    /// leste (rumo +90°), e recentrou olhando para lá (heading0 = 90°). Andar para a frente no AR = −z no SteamVR.
    func testYawAlignmentBetweenArAndGyroWorlds() {
        var p = PositionTracker()
        let east = (fx: 1.0, fy: 0.0)
        let (_, t) = settle(&p, at: .zero, from: 1, imu: east, heading0: .pi / 2)
        XCTAssertEqual(p.yawOff, .pi / 2, accuracy: 1e-6)
        let (o, _) = settle(&p, at: Vec3(0, 0, -0.5), from: t, imu: east, heading0: .pi / 2)
        XCTAssertEqual(o!.x, 0, accuracy: 1e-3)
        XCTAssertEqual(o!.z, -0.5, accuracy: 1e-3)
    }

    /// O rumo só é estimado com a cabeça quase parada (angSpeed < 0,6 rad/s).
    func testYawOffsetNotLearnedWhileTurningFast() {
        var p = PositionTracker()
        p.ingestFrame(cameraPosition: .zero, cameraZColumn: ahead, imuForward: (1, 0), angSpeed: 2, tracking: true, frameTime: 1, arrivalTime: 1.03)
        XCTAssertFalse(p.yawInit)
    }

    /// Perda do rastreamento → sem posição; volta com o mundo do AR "pulado" 1 m → a pose segue o AR, como no Android
    /// (o salto não é absorvido).
    func testRelocalizationJumpIsNotAbsorbed() {
        var p = PositionTracker()
        var (o, t) = settle(&p, at: .zero, from: 1)                  // o primeiro quadro é a origem
        (o, t) = settle(&p, at: Vec3(0.2, 0, 0), from: t)
        XCTAssertEqual(o!.x, 0.2, accuracy: 1e-3)
        p.ingestFrame(cameraPosition: .zero, cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0, tracking: false, frameTime: t, arrivalTime: t)
        XCTAssertNil(p.sample(now: t + 0.01, heading0: 0))
        (o, _) = settle(&p, at: Vec3(1.2, 0, 0), from: t + 0.5)
        XCTAssertEqual(o!.x, 1.2, accuracy: 1e-3)
    }

    /// Volta com deslocamento pequeno (movimento possível) não é tratada como relocalização.
    func testSmallChangeAfterLossIsKept() {
        var p = PositionTracker()
        let (_, t) = settle(&p, at: .zero, from: 1)
        p.ingestFrame(cameraPosition: .zero, cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0, tracking: false, frameTime: t, arrivalTime: t)
        let (o, _) = settle(&p, at: Vec3(0.1, 0, 0), from: t + 0.2)
        XCTAssertEqual(o!.x, 0.1, accuracy: 1e-3)
    }

    func testStaleFramesStopPosition() {
        var p = PositionTracker()
        let (_, t) = settle(&p, at: .zero, from: 1)
        XCTAssertNotNil(p.sample(now: t + 0.1, heading0: 0))
        XCTAssertNil(p.sample(now: t + 0.2, heading0: 0))
    }

    /// Limites da sala (VrRenderer): x ±1,6 m, frente −1,6..1,9 m, altura ±0,9 m.
    func testRoomBoxClamp() {
        var p = PositionTracker()
        let (_, t) = settle(&p, at: .zero, from: 1)
        let (o, _) = settle(&p, at: Vec3(5, 5, -5), from: t)
        XCTAssertEqual(o!.x, 1.6, accuracy: 1e-9)
        XCTAssertEqual(o!.y, 0.9, accuracy: 1e-9)
        XCTAssertEqual(o!.z, -1.9, accuracy: 1e-9)
    }

    /// Previsão limitada: velocidade ≤ 3 m/s e horizonte ≤ 0,11 s ⇒ no máximo 0,33 m além do último quadro.
    func testPredictionIsBounded() {
        var p = PositionTracker()
        p.useAccelerometer = false
        var t = 1.0, x = 0.0
        for _ in 0..<5 {                           // 10 m/s pedidos (absurdo): limitado a 3 m/s
            p.ingestFrame(cameraPosition: Vec3(x, 0, 0), cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0,
                          tracking: true, frameTime: t - 0.2, arrivalTime: t)
            x += 10.0 / 60; t += 1.0 / 60
        }
        XCTAssertEqual(p.vel.x, 3, accuracy: 1e-9)
        let lastRaw = x - 10.0 / 60                 // 0,667 m (dentro da caixa)
        var o: Vec3?
        for k in 0..<140 { o = p.sample(now: t - 1.0 / 60 + Double(k) * 0.001, heading0: 0) }
        // prevê além do último quadro, mas no máximo 3 m/s × 0,11 s
        XCTAssertGreaterThan(o!.x, lastRaw + 0.3)
        XCTAssertLessThanOrEqual(o!.x, lastRaw + 3 * 0.11 + 1e-9)
    }

    func testSmoothingIsTimeBased() {
        var p = PositionTracker()
        p.useAccelerometer = false
        let (_, t) = settle(&p, at: .zero, from: 1)
        p.ingestFrame(cameraPosition: Vec3(0.1, 0, 0), cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0,
                      tracking: true, frameTime: t, arrivalTime: t)
        _ = p.sample(now: t, heading0: 0)
        let before = p.posS.x
        _ = p.sample(now: t + 1.0 / 60, heading0: 0)
        // 1/60 s depois anda metade do que faltava (50% por quadro de 60 Hz, como o Android); alvo inclui a previsão
        let target = 0.1 + p.vel.x * min(1.0 / 60 + p.cameraLatency * 0.8, 0.11)
        XCTAssertEqual(p.posS.x - before, (target - before) * 0.5, accuracy: 1e-9)
    }

    func testAccelerometerBelowNoiseIsIgnoredAndNaNRejected() {
        var p = PositionTracker()
        p.ingestAcceleration(world: Vec3(0.05, 0, 0), dt: 0.01)
        XCTAssertEqual(p.velI, .zero)
        p.ingestAcceleration(world: Vec3(.nan, 0, 0), dt: 0.01)
        XCTAssertEqual(p.velI, .zero)
        p.ingestAcceleration(world: Vec3(1, 0, 0), dt: 0.01)
        XCTAssertEqual(p.velI.x, 0.01 * (1 - 1.5 * 0.01), accuracy: 1e-12)
        p.ingestFrame(cameraPosition: Vec3(.nan, 0, 0), cameraZColumn: ahead, imuForward: imuAhead, angSpeed: 0, tracking: true, frameTime: 1, arrivalTime: 1)
        XCTAssertFalse(p.haveRaw)
    }
}

final class CameraArchitectureTests: XCTestCase {
    private final class Consumer: CameraFrameConsumer {
        var isBusy = false
        var got: [TimeInterval] = []
        func consume(_ frame: CameraFrame) { got.append(frame.timestamp) }
    }

    private func frame(_ t: TimeInterval) -> CameraFrame {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &pb)
        return CameraFrame(pixelBuffer: pb!, timestamp: t, intrinsics: nil, imageWidth: 64, imageHeight: 48, cameraToWorld: nil,
                           orientation: CameraFrame.orientation(for: .topRight))
    }

    /// Sem fila: consumidor ocupado perde o quadro (o próximo livre recebe o mais novo); sem consumidor, o quadro
    /// nem é montado.
    func testLatestOnlyDeliveryWithoutQueue() {
        let hub = CameraFrameHub()
        var built = 0
        hub.publish { built += 1; return self.frame(0) }
        XCTAssertEqual(built, 0)
        let c = Consumer()
        hub.add(c)
        hub.publish { self.frame(1) }
        c.isBusy = true
        hub.publish { self.frame(2) }
        hub.publish { self.frame(3) }
        c.isBusy = false
        hub.publish { self.frame(4) }
        XCTAssertEqual(c.got, [1, 4])
        XCTAssertEqual(hub.droppedBusy, 2)
        XCTAssertEqual(hub.delivered, 2)
    }

    func testHubDoesNotRetainConsumers() {
        let hub = CameraFrameHub()
        var c: Consumer? = Consumer()
        weak var w = c
        hub.add(c!)
        c = nil
        XCTAssertNil(w)
        XCTAssertFalse(hub.hasConsumers)
    }

    func testSingleCameraOwner() {
        let o = CameraOwnership()
        XCTAssertNil(o.acquire("ARKit"))
        XCTAssertNil(o.acquire("ARKit"))                       // o mesmo dono pode repetir
        XCTAssertEqual(o.acquire("AVCapture (mãos 3DoF)"), "ARKit")
        o.release("outro")                                      // só o dono libera
        XCTAssertEqual(o.owner, "ARKit")
        o.release("ARKit")
        XCTAssertNil(o.acquire("AVCapture (mãos 3DoF)"))
    }

    func testImageOrientationForEachLandscape() {
        XCTAssertEqual(CameraFrame.orientation(for: .topLeft), .up)
        XCTAssertEqual(CameraFrame.orientation(for: .topRight), .down)
    }
}

final class TrackingMetricsTests: XCTestCase {
    func testRateMeterMeasuresAndDecays() {
        var r = RateMeter()
        for i in 0...100 { r.tick(at: 10 + Double(i) * 0.01) }
        XCTAssertEqual(r.hz, 100, accuracy: 1.5)
        r.decay(now: 14)
        XCTAssertEqual(r.hz, 0)
    }

    func testLatencyStatIgnoresInvalid() {
        var l = LatencyStat()
        l.add(.nan, at: 1); l.add(-1, at: 1)
        XCTAssertEqual(l.avgMs, 0)
        l.add(5, at: 1); l.add(15, at: 3.5)
        XCTAssertEqual(l.avgMs, 5 * 0.95 + 15 * 0.05, accuracy: 1e-12)
        XCTAssertEqual(l.maxMs, 15)
    }

    func testProcessMetricsAreReadFromTheKernel() {
        XCTAssertGreaterThan(ProcessMetrics.memoryMB() ?? 0, 1)
        XCTAssertNotNil(ProcessMetrics.cpuPercent())
    }

    func testOrientationSettingFollowsAndroidPrefs() {
        let suite = "stormvr.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = StormSettings(defaults: d)
        XCTAssertEqual(s.orientation, 2)
        s.orientation = 1; XCTAssertEqual(s.orientation, 1)
        s.orientation = 7; XCTAssertEqual(s.orientation, 2)
        s.orientation = 0; XCTAssertEqual(s.orientation, 2)
    }
}

final class StereoRendererMathTests: XCTestCase {
    /// Olhando para a frente, o cubo azul (0; 1,6; −2) fica à frente (z negativo na câmera) e centrado.
    func testViewMatrixLooksDownMinusZ() {
        let pose = RenderHeadPose(orientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), position: .zero)
        let v = StereoDiagnosticsRenderer.view(pose: pose, eyeOffset: 0, userHeight: 1.6)
        let p = v * SIMD4<Float>(0, 1.6, -2, 1)
        XCTAssertEqual(p.x, 0, accuracy: 1e-5); XCTAssertEqual(p.y, 0, accuracy: 1e-5); XCTAssertEqual(p.z, -2, accuracy: 1e-5)
    }

    /// Virando 90° à esquerda, o cubo amarelo (esquerda, −2; 1,6; 0) fica à frente.
    func testYawLeftBringsLeftCubeAhead() {
        let q = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0))
        let v = StereoDiagnosticsRenderer.view(pose: RenderHeadPose(orientation: q, position: .zero), eyeOffset: 0, userHeight: 1.6)
        let p = v * SIMD4<Float>(-2, 1.6, 0, 1)
        XCTAssertEqual(p.x, 0, accuracy: 1e-5); XCTAssertEqual(p.z, -2, accuracy: 1e-5)
    }

    /// Olho direito deslocado +IPD/2: um ponto à frente aparece um pouco à ESQUERDA nele.
    func testEyeOffsetAndPositionAndProjectionDepthRange() {
        let pose = RenderHeadPose(orientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), position: SIMD3<Float>(0.5, 0, 0))
        let v = StereoDiagnosticsRenderer.view(pose: pose, eyeOffset: 0.0315, userHeight: 1.6)
        let p = v * SIMD4<Float>(0.5, 1.6, -2, 1)
        XCTAssertEqual(p.x, -0.0315, accuracy: 1e-5)
        let proj = StereoDiagnosticsRenderer.perspective(fovY: .pi / 2, aspect: 1, near: 0.05, far: 50)
        let n = proj * SIMD4<Float>(0, 0, -0.05, 1), f = proj * SIMD4<Float>(0, 0, -50, 1)
        XCTAssertEqual(n.z / n.w, 0, accuracy: 1e-5); XCTAssertEqual(f.z / f.w, 1, accuracy: 1e-4)
    }

    func testSceneHasGridAxesAndFiveCubes() {
        let s = StereoDiagnosticsRenderer.buildScene()
        XCTAssertEqual(s.tris.count, 5 * 36 * 7)
        XCTAssertEqual(s.lines.count % 14, 0)
        XCTAssertEqual(s.lines.count / 14, 21 * 2 + 3)
    }
}

/// O rastreamento só abre o socket da cabeça e o pacote real (pose dos sensores) chega ao receptor com os campos certos.
final class HeadTrackingTransportTests: XCTestCase {
    func testOnlyHeadSocketAndRealPosePacket() throws {
        let rx = try UDPTestReceiver()
        XCTAssertTrue(rx.start())
        defer { rx.stop() }
        let link = PCLink(config: PCLink.Config(host: "127.0.0.1", headPort: rx.port, deviceId: 0xABCD_0002))
        link.start(channels: [.head])
        XCTAssertTrue(waitUntil(5) { link.status(of: .head).state.isReady })
        XCTAssertEqual(link.status(of: .hand).state, .idle)
        XCTAssertEqual(link.status(of: .controllerRight).state, .idle)

        let e = HeadTrackingEngine(mode: .threeDoF)
        let p = e.ingest(sample(T.mul(T.q((0, 0, 1), 90), T.neutralTopRight), t: 50), now: 50)!
        let ident = T.identity                                        // recentrado na primeira amostra
        link.sendHead(quat: p.kbtQuat, pos: p.kbtPos, flags: p.flags, trackingMode: p.trackingMode,
                      recenterCount: p.recenterCount, timeUs: p.timeUs, synthetic: false)
        XCTAssertTrue(waitUntil(5) { rx.received.count == 1 })
        let b = rx.received[0]
        XCTAssertEqual(b.count, 60)
        XCTAssertEqual(Array(b[0..<4]), [0x53, 0x54, 0x48, 0x31])     // "STH1"
        let pk = try KbtHeadPacket.decode(b)
        XCTAssertEqual(pk.flags, 0); XCTAssertEqual(pk.trackingMode, 0); XCTAssertEqual(pk.recenterCount, 1)
        XCTAssertEqual(pk.timeUs, 50_000_000)
        XCTAssertEqual(pk.quat.norm, 1, accuracy: 1e-6)
        XCTAssertLessThan(T.angle(ident, Quat(w: Double(pk.quat.w), x: Double(pk.quat.x), y: Double(pk.quat.y), z: Double(pk.quat.z))), 1e-3)
        XCTAssertTrue(waitUntil(5) { link.status(of: .head).sent == 1 })
        XCTAssertEqual(link.status(of: .head).lastSent?.synthetic, false)
        link.stop()
    }
}

/// Modo câmera da Sala VR: rotação do instante da imagem (`VrRenderer.rotationAt`) e FOV real da câmera.
final class PassthroughSyncTests: XCTestCase {
    func testEyeRotationAtPicksNewestSampleNotAfterTime() {
        let e = HeadTrackingEngine(mode: .threeDoF)
        _ = e.ingest(sample(T.neutralTopRight, t: 1.0), now: 1.0)
        let r1 = e.eyeInScene.rotation
        _ = e.ingest(sample(T.mul(T.q((0, 0, 1), -30), T.neutralTopRight), t: 1.1), now: 1.1)
        let r2 = e.eyeInScene.rotation
        XCTAssertNotEqual(r1, r2)
        XCTAssertEqual(e.eyeRotation(at: 1.05), r1)        // entre as amostras: a anterior
        XCTAssertEqual(e.eyeRotation(at: 1.1), r2)
        XCTAssertEqual(e.eyeRotation(at: 5), r2)           // depois de todas: a mais nova
        XCTAssertEqual(e.eyeRotation(at: 0.5), r1)         // antes de todas: a mais antiga guardada
    }

    /// `VrRenderer.predictRotation`: gira ω·horizonte à frente; parado, ou previsão desligada, não muda nada.
    func testPredictedRotationExtendsByGyroTimesHorizon() {
        func angle(_ a: Mat3, _ b: Mat3) -> Double {
            let m = (a.transposed * b).m
            return acos(min(1, max(-1, (m[0] + m[4] + m[8] - 1) / 2)))
        }
        let e = HeadTrackingEngine(mode: .threeDoF)
        _ = e.ingest(sample(T.neutralTopRight, t: 1, rate: (0, 0, 2)), now: 1)
        let now = e.eyeInScene.rotation
        XCTAssertEqual(angle(now, e.predictedEyeRotation(ms: 30)), 0.06, accuracy: 1e-6)    // 2 rad/s × 30 ms
        XCTAssertEqual(angle(now, e.predictedEyeRotation(ms: 200)), 0.12, accuracy: 1e-6)   // limite 0,12 rad
        XCTAssertEqual(e.predictedEyeRotation(ms: 0), now)
        _ = e.ingest(sample(T.neutralTopRight, t: 1.01, rate: (0, 0, 0.01)), now: 1.01)
        XCTAssertEqual(e.predictedEyeRotation(ms: 30), e.eyeInScene.rotation)               // < 0,03 rad/s: parado
    }

    func testCameraFovUsesTheVisiblePartOfTheImage() {
        // 4:3, 1920×1440, fy = 720: altura inteira visível num olho estreito → 2·atan(720/720) = 90°
        XCTAssertEqual(VRRenderer.cameraFovDeg(imageW: 1920, imageH: 1440, fy: 720, eyeAspect: 0.9)!, 90, accuracy: 1e-3)
        // olho mais largo que a imagem: corta em cima e embaixo (altura visível 1920/2 = 960 → 2·atan(480/720))
        XCTAssertEqual(VRRenderer.cameraFovDeg(imageW: 1920, imageH: 1440, fy: 720, eyeAspect: 2)!,
                       Float(2 * atan(480.0 / 720.0) * 180 / .pi), accuracy: 1e-3)
        XCTAssertNil(VRRenderer.cameraFovDeg(imageW: 1920, imageH: 1440, fy: 0, eyeAspect: 1))
    }

    /// Centro óptico no olho: no meio da imagem = centro do olho; deslocado = desloca na mesma escala do fundo.
    func testCameraCenterNdcFollowsTheBackgroundCrop() {
        let mid = VRRenderer.cameraCenterNdc(imageW: 1920, imageH: 1440, cx: 960, cy: 720, eyeAspect: 0.9, flip: false)
        XCTAssertEqual(mid.x, 0, accuracy: 1e-6); XCTAssertEqual(mid.y, 0, accuracy: 1e-6)
        // 4:3 num olho de proporção 0,9: escala x = (4/3)/0,9; cx 1 % à direita → 0,02 × escala; cy acima → y positivo
        let o = VRRenderer.cameraCenterNdc(imageW: 1920, imageH: 1440, cx: 979.2, cy: 705.6, eyeAspect: 0.9, flip: false)
        XCTAssertEqual(o.x, 0.02 * (4.0 / 3.0) / 0.9, accuracy: 1e-5)
        XCTAssertEqual(o.y, 0.02, accuracy: 1e-5)
        let f = VRRenderer.cameraCenterNdc(imageW: 1920, imageH: 1440, cx: 979.2, cy: 705.6, eyeAspect: 0.9, flip: true)
        XCTAssertEqual(f.x, -o.x, accuracy: 1e-6); XCTAssertEqual(f.y, -o.y, accuracy: 1e-6)
        XCTAssertEqual(VRRenderer.cameraCenterNdc(imageW: 1920, imageH: 1440, cx: -1, cy: -1, eyeAspect: 1, flip: false), .zero)
    }
    /// Passthrough em tamanho real (repo privado): a câmera ocupa no olho só o ângulo que ela vê de verdade.
    func testCameraRealRectKeepsTheTrueAngularSize() {
        // fov da lente 90° (tangente 1) num olho quadrado; câmera 1920×1440 com fy = 1440 → meia largura 960/1440, meia altura 0,5
        let r = VRRenderer.cameraRealRectNdc(imageW: 1920, imageH: 1440, fy: 1440, cx: 960, cy: 720, fovYDeg: 90, eyeAspect: 1, flip: false)!
        XCTAssertEqual(r.x, 0, accuracy: 1e-6); XCTAssertEqual(r.y, 0, accuracy: 1e-6)
        XCTAssertEqual(r.z, 960.0 / 1440.0, accuracy: 1e-5); XCTAssertEqual(r.w, 0.5, accuracy: 1e-5)
        // centro óptico 1 % à direita e acima: a imagem anda para a esquerda e para baixo; girada, o contrário
        let o = VRRenderer.cameraRealRectNdc(imageW: 1920, imageH: 1440, fy: 1440, cx: 979.2, cy: 705.6, fovYDeg: 90, eyeAspect: 1, flip: false)!
        XCTAssertEqual(o.x, -19.2 / 1440, accuracy: 1e-5); XCTAssertEqual(o.y, -14.4 / 1440, accuracy: 1e-5)
        let f = VRRenderer.cameraRealRectNdc(imageW: 1920, imageH: 1440, fy: 1440, cx: 979.2, cy: 705.6, fovYDeg: 90, eyeAspect: 1, flip: true)!
        XCTAssertEqual(f.x, -o.x, accuracy: 1e-6); XCTAssertEqual(f.y, -o.y, accuracy: 1e-6)
        XCTAssertNil(VRRenderer.cameraRealRectNdc(imageW: 1920, imageH: 1440, fy: 0, cx: 0, cy: 0, fovYDeg: 90, eyeAspect: 1, flip: false))
    }
}
