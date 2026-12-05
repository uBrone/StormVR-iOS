import Foundation
import StormCore
import simd

/// Modo de rastreamento da cabeça (MainActivity: 3DoF e 6DoF são exclusivos).
public enum HeadTrackingMode: String, CaseIterable, Equatable {
    case threeDoF = "3DoF"
    case sixDoF = "6DoF"
}

/// Uma amostra do CoreMotion (`CMDeviceMotion`), já em tipos sem dependência do framework.
public struct MotionSample: Equatable {
    /// `attitude.quaternion` (referencial `.xArbitraryZVertical`), na ordem w, x, y, z.
    public var attitude: Quat
    /// `gravity`, em g, no referencial do aparelho (aparelho deitado de tela para cima: (0, 0, −1)).
    public var gravity: Vec3
    /// `userAcceleration`, em g, no referencial do aparelho (sem a gravidade).
    public var userAcceleration: Vec3
    /// `rotationRate` sem viés, rad/s, no referencial do aparelho.
    public var rotationRate: Vec3
    /// `timestamp` (s, mesma base de `ProcessInfo.systemUptime`).
    public var timestamp: Double

    public init(attitude: Quat, gravity: Vec3, userAcceleration: Vec3 = .zero, rotationRate: Vec3 = .zero, timestamp: Double) {
        self.attitude = attitude; self.gravity = gravity; self.userAcceleration = userAcceleration
        self.rotationRate = rotationRate; self.timestamp = timestamp
    }
}

/// Estado do rastreamento do ARKit, resumido (ARCamera.TrackingState).
public enum ARTrackingSummary: Equatable {
    case notAvailable
    case normal
    case limited(String)

    public var isNormal: Bool { self == .normal }
    public var label: String {
        switch self {
        case .notAvailable: return "indisponível"
        case .normal: return "normal"
        case .limited(let why): return "limitado: \(why)"
        }
    }
}

/// Um quadro do ARKit, só com o que o rastreamento da cabeça usa.
public struct ARSample: Equatable {
    /// Translação da câmera no mundo do AR (m).
    public var position: Vec3
    /// 3ª coluna (eixo z da câmera) da matriz câmera → mundo.
    public var zColumn: Vec3
    public var tracking: ARTrackingSummary
    /// `ARFrame.timestamp` (s, uptime).
    public var frameTime: Double
    /// Quando o quadro chegou ao app (s, uptime).
    public var arrivalTime: Double

    public init(position: Vec3, zColumn: Vec3, tracking: ARTrackingSummary, frameTime: Double, arrivalTime: Double) {
        self.position = position; self.zColumn = zColumn; self.tracking = tracking
        self.frameTime = frameTime; self.arrivalTime = arrivalTime
    }
}

/// Pose pronta para o `KbtHeadPacket`: orientação e (só em 6DoF medido) posição nos eixos do SteamVR.
public struct HeadPose: Equatable {
    public var quat: Quat
    /// Posição medida (m, relativa ao recentro). nil = não há posição real: o pacote sai como 3DoF (flags 0).
    public var position: Vec3?
    public var timeUs: UInt64
    public var recenterCount: UInt32
    /// `position` são os extras do 3DoF (lado, altura, 0), não uma posição medida (PcLink.kt: KBT_HEAD_F_EXTRA).
    public var extra = false

    /// Campos do pacote, como PcLink.kt: `flags = posOk ? F_POS : (exOn ? F_EXTRA : 0)`, `trackingMode = posOk ? 1 : 0`.
    public var flags: UInt16 { position == nil ? 0 : (extra ? Kbt.HeadFlag.extra : Kbt.HeadFlag.pos) }
    public var trackingMode: UInt8 { position == nil || extra ? 0 : 1 }

    public var kbtQuat: KbtQuat { KbtQuat(w: Float(quat.w), x: Float(quat.x), y: Float(quat.y), z: Float(quat.z)) }
    public var kbtPos: KbtVec3 {
        guard let p = position else { return .zero }
        return KbtVec3(Float(p.x), Float(p.y), Float(p.z))
    }
}

/// Validação do que vai para o fio (nada de NaN, infinito ou quaternion degenerado).
public enum PoseValidator {
    /// Mesma janela que o driver aceita antes de normalizar (driver.cpp: `n > 0.5 && n < 1.5`).
    public static let normRange = 0.5...1.5

    /// Quaternion normalizado, ou nil se não serve.
    public static func normalized(_ q: Quat) -> Quat? {
        guard q.isFinite else { return nil }
        let n = q.norm
        guard normRange.contains(n) else { return nil }
        let r = q.normalized
        return r.isFinite ? r : nil
    }

    public static func position(_ p: Vec3?) -> Vec3?? {
        guard let p = p else { return .some(nil) }
        return p.isFinite ? .some(p) : nil
    }
}

/// `timeUs` estritamente crescente dentro da sessão (o driver usa para o buffer de jitter e a velocidade angular).
public struct MonotonicMicros {
    public private(set) var last: UInt64 = 0
    public private(set) var corrected: UInt64 = 0
    public init() {}

    public mutating func next(fromUptimeSeconds s: Double, fallback: UInt64) -> UInt64 {
        var t = (s.isFinite && s > 0) ? KbtClock.us(fromUptimeSeconds: s) : fallback
        if t <= last { t = last &+ 1; corrected &+= 1 }
        last = t
        return t
    }
}

/// Confere, com a gravidade medida, a convenção do quaternion do CoreMotion (aparelho → mundo, Hamilton).
/// Se a medição mostrar a convenção inversa, a matriz é transposta. Isto não é um ajuste de sinal escolhido à mão:
/// a gravidade no referencial do aparelho é documentada pela Apple e decide entre as DUAS únicas leituras possíveis.
public struct AttitudeConventionCheck: Equatable {
    public enum Verdict: String { case pending = "a conferir", hamilton = "aparelho → mundo (esperada)", transposed = "inversa (corrigida)" }
    public private(set) var verdict: Verdict = .pending
    public private(set) var votesHamilton = 0
    public private(set) var votesTransposed = 0
    /// Erro (graus) entre a gravidade medida e a prevista pela convenção em uso, na última amostra.
    public private(set) var lastErrorDegrees: Double = .nan
    public static let votesNeeded = 20

    public init() {}

    public var useTransposed: Bool { verdict == .transposed }

    public mutating func update(attitudeMatrix r: Mat3, gravity g: Vec3) {
        guard g.isFinite, g.length > 0.5, r.isFinite else { return }
        let down = Vec3(0, 0, -1)
        let predHam = r.transposed * down        // mundo → aparelho, se r é aparelho → mundo
        let predTr = r * down                    // se a convenção for a inversa
        let eH = Self.angleDegrees(predHam, g), eT = Self.angleDegrees(predTr, g)
        lastErrorDegrees = useTransposed ? eT : eH
        guard verdict == .pending else { return }
        guard Self.angleDegrees(predHam, predTr) > 20 else { return }   // amostra não distingue as duas
        if eH + 15 < eT { votesHamilton += 1 } else if eT + 15 < eH { votesTransposed += 1 }
        if votesHamilton >= Self.votesNeeded { verdict = .hamilton } else if votesTransposed >= Self.votesNeeded { verdict = .transposed }
    }

    static func angleDegrees(_ a: Vec3, _ b: Vec3) -> Double {
        let d = a.dot(b) / max(a.length * b.length, 1e-12)
        return acos(min(1, max(-1, d))) * 180 / .pi
    }
}

/// Junta a orientação (CoreMotion) e a posição (ARKit) numa pose para o driver. Thread-safe: o CoreMotion e o ARKit
/// entregam em filas diferentes.
///
/// Orientação: sempre pelo giroscópio, nos dois modos, como a Sala VR ("a rotação sai da thread HeadSampler", a
/// headHz, SEM previsão: o driver já tem buffer de jitter, One Euro e previsão de 20 ms, driver.cpp:1839-1858).
/// Posição: ARKit, só em 6DoF e só quando medida; senão o pacote sai como 3DoF (flags 0), igual ao Android.
public final class HeadTrackingEngine {
    public struct Snapshot: Equatable {
        public var mode: HeadTrackingMode = .threeDoF
        public var landscape: HeadsetLandscape = .default
        public var lastPose: HeadPose?
        public var yawPitchRoll: (yaw: Double, pitch: Double, roll: Double)? = nil
        public var heading0Degrees: Double = 0
        public var recenterCount: UInt32 = 0
        public var recenterPending = true
        public var motionSamples: UInt64 = 0
        public var arFrames: UInt64 = 0
        public var rejectedPoses: UInt64 = 0
        public var timestampCorrections: UInt64 = 0
        public var arTracking: ARTrackingSummary = .notAvailable
        public var positionFresh = false
        public var relocalizations = 0
        public var yawOffsetDegrees: Double = 0
        public var cameraLatencyMs: Double = 0
        public var convention: AttitudeConventionCheck = AttitudeConventionCheck()
        /// A gravidade indica que o celular está com o topo do OUTRO lado do escolhido (cena de cabeça para baixo).
        public var landscapeMismatch = false

        public static func == (a: Snapshot, b: Snapshot) -> Bool {
            a.lastPose == b.lastPose && a.recenterCount == b.recenterCount && a.motionSamples == b.motionSamples
                && a.arFrames == b.arFrames && a.mode == b.mode
        }
    }

    private let lock = NSLock()
    private var mode: HeadTrackingMode
    private var landscape: HeadsetLandscape
    private var heading0 = 0.0
    private var recenterCount: UInt32 = 0
    private var recenterRequested = true          // VrState.recenter começa true: a primeira amostra define a frente
    private var position = PositionTracker()
    private var clock = MonotonicMicros()
    private var convention = AttitudeConventionCheck()
    private var lastImuForward: (fx: Double, fy: Double) = (0, 1)
    private var angSpeed = 0.0
    private var lastAccelTime = 0.0
    private var snap = Snapshot()
    private var sceneEye = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])
    private var sceneCamera = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])      // câmera NATIVA → cena (giroscópio)
    private var imageRotation: Int
    private var headScene = Vec3.zero
    private var extras = HeadExtras()
    private var extrasSend = true
    private var mismatchSamples = 0
    private var cameraSync = false
    private var lastDeviceToWorld = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])
    private var lastRate = Vec3.zero
    /// Histórico da rotação olho → cena (instante da amostra do giroscópio): `VrRenderer.hT/hR` do Android, para o
    /// modo câmera usar a rotação do instante da imagem (`rotationAt`).
    private static let historySize = 64
    private var histT = [Double](repeating: 0, count: HeadTrackingEngine.historySize)
    private var histR = [Mat3](repeating: Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1]), count: HeadTrackingEngine.historySize)
    private var histHead = 0, histCount = 0
    /// Amostras seguidas (100 Hz) com a gravidade do lado oposto ao escolhido para avisar (~1,5 s).
    public static let mismatchAfter = 150

    public init(mode: HeadTrackingMode, landscape: HeadsetLandscape = .default, useAccelerometer: Bool = true) {
        self.mode = mode
        self.landscape = landscape
        imageRotation = landscape == .topLeft ? 0 : 180
        position.useAccelerometer = useAccelerometer
        snap.mode = mode; snap.landscape = landscape
    }

    public var snapshot: Snapshot { lock.lock(); defer { lock.unlock() }; return snap }

    /// Extras do 3DoF (inclinar/barômetro). `send` = enviar também ao SteamVR (`extrassteam`).
    public func setExtras(leanOn: Bool, leanCm: Int, baroOn: Bool, baroGain: Float, send: Bool) {
        lock.lock(); defer { lock.unlock() }
        extras.leanOn = leanOn; extras.leanMaxM = Float(min(max(leanCm, 2), 60)) / 100
        extras.baroOn = baroOn; extras.baroGain = min(max(baroGain, 0.3), 3)
        extrasSend = send
        if !leanOn { extras.updateLean(w: 1, x: 0, y: 0, z: 0) }
        if !baroOn { extras.ingestAltitude(0) }
    }

    /// Altitude relativa do barômetro (m).
    public func ingestAltitude(_ a: Double) { lock.lock(); extras.ingestAltitude(Float(a)); lock.unlock() }

    public var extrasValue: (lean: Float, drop: Float) { lock.lock(); defer { lock.unlock() }; return (extras.lean, extras.drop) }

    /// Pedido de recentralizar (botão). Vale na próxima amostra em que a cabeça não aponta para cima/baixo.
    public func requestRecenter() {
        lock.lock(); recenterRequested = true; snap.recenterPending = true; lock.unlock()
    }

    /// Troca 3DoF ↔ 6DoF sem reiniciar a sessão do link: a posição recomeça do zero e a frente é redefinida.
    public func setMode(_ m: HeadTrackingMode) {
        lock.lock(); defer { lock.unlock() }
        guard m != mode else { return }
        mode = m; snap.mode = m
        position.reset()
        recenterRequested = true; snap.recenterPending = true
    }

    /// O AR reiniciou do zero (nova sessão): a posição perde a referência.
    public func arSessionReset() {
        lock.lock(); position.reset(); lock.unlock()
    }

    /// Amostra do CoreMotion. Devolve a pose a enviar, ou nil se a amostra é inválida.
    /// `now` = instante do processamento (s, uptime), usado para a idade da posição.
    public func ingest(_ s: MotionSample, now: Double) -> HeadPose? {
        lock.lock(); defer { lock.unlock() }
        snap.motionSamples &+= 1
        guard let q = PoseValidator.normalized(s.attitude) else { snap.rejectedPoses &+= 1; return nil }
        let qm = q.matrix
        let wasTransposed = convention.useTransposed
        convention.update(attitudeMatrix: qm, gravity: s.gravity)
        snap.convention = convention
        // A frente do recentro foi calculada com a convenção errada: recentra de novo com a certa.
        if convention.useTransposed && !wasTransposed { recenterRequested = true }
        let r = convention.useTransposed ? qm.transposed : qm

        if recenterRequested, let h = HeadFrames.heading(deviceToWorld: r) {
            heading0 = h
            recenterCount &+= 1
            position.recenter()
            extras.recenter()
            recenterRequested = false
        }
        lastImuForward = HeadFrames.imuForward(deviceToWorld: r)
        angSpeed = s.rotationRate.isFinite ? s.rotationRate.length : 0

        if mode == .sixDoF {
            let dt = lastAccelTime > 0 ? s.timestamp - lastAccelTime : 0.01
            lastAccelTime = s.timestamp
            position.ingestAcceleration(world: r * s.userAcceleration * 9.80665, dt: dt)
        }

        updateLandscapeCheck(gravity: s.gravity)
        let head = Quat.from(HeadFrames.headRotation(deviceToWorld: r, landscape: landscape, heading0: heading0))
        guard let hq = PoseValidator.normalized(head) else { snap.rejectedPoses &+= 1; return nil }
        var pos: Vec3? = nil
        if mode == .sixDoF { pos = position.sample(now: now, heading0: heading0, cameraSync: cameraSync) }
        guard let checkedPos = PoseValidator.position(pos) else { snap.rejectedPoses &+= 1; return nil }

        sceneEye = Mat3.rotZ(heading0) * r * HeadFrames.headInDevice(landscape)
        sceneCamera = Mat3.rotZ(heading0) * r * HeadFrames.headInDevice(.topLeft)   // eixos nativos da câmera traseira
        lastDeviceToWorld = r
        lastRate = s.rotationRate.isFinite ? s.rotationRate : .zero
        histT[histHead] = s.timestamp; histR[histHead] = sceneEye
        histHead = (histHead + 1) % Self.historySize; histCount = min(histCount + 1, Self.historySize)
        imageRotation = HeadFrames.uprightRotation(gravity: s.gravity, current: imageRotation)
        headScene = checkedPos.map { Vec3($0.x, -$0.z, $0.y) } ?? .zero      // SteamVR → cena (inverso de (x, z, −y))
        var sendPos = checkedPos
        var isExtra = false
        if mode == .threeDoF && extras.active {
            // VrRenderer.updateHead: inclinou = vai para o lado (perpendicular ao olhar); barômetro = agachou
            extras.updateLean(w: Float(hq.w), x: Float(hq.x), y: Float(hq.y), z: Float(hq.z))
            let g = sceneEye * Vec3(0, 0, -1)
            let o = extras.sceneOffset(gazeX: Float(g.x), gazeY: Float(g.y))
            headScene = Vec3(Double(o.x), Double(o.y), Double(o.z))
            if extrasSend { sendPos = Vec3(Double(extras.lean), Double(extras.drop), 0); isExtra = true }
        }
        let t = clock.next(fromUptimeSeconds: s.timestamp, fallback: KbtClock.nowUs())
        var pose = HeadPose(quat: hq, position: sendPos, timeUs: t, recenterCount: recenterCount)
        pose.extra = isExtra
        snap.lastPose = pose
        snap.yawPitchRoll = HeadFrames.yawPitchRollDegrees(hq)
        snap.heading0Degrees = heading0 * 180 / .pi
        snap.recenterCount = recenterCount
        snap.recenterPending = recenterRequested
        snap.timestampCorrections = clock.corrected
        snap.positionFresh = checkedPos != nil
        return pose
    }

    /// Quadro do ARKit (só tem efeito em 6DoF).
    public func ingest(_ a: ARSample) {
        lock.lock(); defer { lock.unlock() }
        snap.arFrames &+= 1
        snap.arTracking = a.tracking
        guard mode == .sixDoF else { return }
        position.ingestFrame(cameraPosition: a.position, cameraZColumn: a.zColumn, imuForward: lastImuForward,
                             angSpeed: angSpeed, tracking: a.tracking.isNormal, frameTime: a.frameTime, arrivalTime: a.arrivalTime)
        snap.relocalizations = position.relocalizations
        snap.yawOffsetDegrees = position.yawOff * 180 / .pi
        snap.cameraLatencyMs = position.cameraLatency * 1000
    }

    /// Referência atual (recentro), para a Fase 5 alinhar as mãos ao mesmo referencial.
    /// Com o celular deitado no headset e a cabeça de pé, a gravidade aponta para −x do aparelho com o topo à
    /// esquerda (cima da cabeça = +x) e para +x com o topo à direita (`HeadFrames.headInDevice`). Avisa quando ela fica
    /// do lado oposto por ~1,5 s (escolha de lado errada: a cena fica de cabeça para baixo). Só aviso; nada muda.
    private func updateLandscapeCheck(gravity g: Vec3) {
        guard g.isFinite, abs(g.x) > 0.7 else { return }
        let expectedSign: Double = landscape == .topLeft ? -1 : 1
        if g.x * expectedSign < 0 { mismatchSamples = min(mismatchSamples + 1, Self.mismatchAfter) } else { mismatchSamples = 0 }
        snap.landscapeMismatch = mismatchSamples >= Self.mismatchAfter
    }

    /// Frente da cabeça (para onde ela aponta) e posição da cabeça na CENA (x direita, y frente, z cima), da última
    /// amostra: `st.gaze` e `st.headX/Y/Z` do Android, usados para montar o pacote das mãos.
    /// Rotação olho (GL: x direita, y cima, −z frente) → cena e posição da cabeça na cena, da última amostra: a MESMA
    /// matriz de view do `VrRenderer.updateHead` (a Sala VR desenha com ela; o SteamVR recebe a mesma pose).
    public var eyeInScene: (rotation: Mat3, position: Vec3) {
        lock.lock(); defer { lock.unlock() }
        return (sceneEye, headScene)
    }

    /// Rotação olho → cena estendida `ms` para a frente com o giroscópio, para DESENHAR a Sala VR (compensa a latência
    /// até o pixel). Porte de `VrRenderer.predictRotation`: parado (< 0,03 rad/s) ou `ms` ≤ 0 não prevê; horizonte
    /// limitado a 80 ms e o giro a 0,12 rad; o giro é aplicado no referencial do aparelho (R · Rδ). O envio ao PC
    /// continua sem previsão (o driver prevê).
    public func predictedEyeRotation(ms: Double) -> Mat3 {
        lock.lock(); defer { lock.unlock() }
        let w = lastRate, mag = w.length
        let horizon = min(max(ms / 1000, 0), 0.08)
        guard mag >= 0.03, horizon > 0 else { return sceneEye }
        let th = min(mag * horizon, 0.12)
        let ax = w.x / mag, ay = w.y / mag, az = w.z / mag
        let c = cos(th), sn = sin(th), t = 1 - c
        let d = Mat3([t * ax * ax + c, t * ax * ay - sn * az, t * ax * az + sn * ay,
                      t * ax * ay + sn * az, t * ay * ay + c, t * ay * az - sn * ax,
                      t * ax * az - sn * ay, t * ay * az + sn * ax, t * az * az + c])
        return Mat3.rotZ(heading0) * (lastDeviceToWorld * d) * HeadFrames.headInDevice(landscape)
    }

    /// Modo câmera da Sala VR com imagem chegando: posição sem previsão nem suavização (`syncPass` do Android).
    public func setCameraSync(_ on: Bool) { lock.lock(); cameraSync = on; lock.unlock() }

    /// Rotação olho → cena do instante `t` (s, base `systemUptime`): a amostra mais nova com carimbo ≤ `t`, ou a mais
    /// antiga guardada. Porte de `VrRenderer.rotationAt` (sem interpolar, como lá). Sem histórico: a atual.
    public func eyeRotation(at t: Double) -> Mat3 {
        lock.lock(); defer { lock.unlock() }
        guard histCount > 0 else { return sceneEye }
        let n = Self.historySize
        var found = (histHead - 1 + n) % n
        for k in 0..<histCount {
            let i = (histHead - 1 - k + 2 * n) % n
            found = i
            if histT[i] <= t { break }
        }
        return histR[found]
    }

    public var headInScene: (gaze: Vec3, position: Vec3) {
        lock.lock(); defer { lock.unlock() }
        return (sceneEye * Vec3(0, 0, -1), headScene)
    }

    /// Pose olho → cena para um quadro de câmera, com o "olho" = câmera da imagem girada em pé para `landscape`.
    /// - 6DoF com o ARKit rastreando e origem definida: pela pose do ARKit no instante do quadro, como
    ///   `VrRenderer.eyeToSceneFromAr` (eixos do AR → cena, giro `heading0 − yawOff`, origem `raw0`), com o mesmo
    ///   deslocamento de relocalização absorvido da posição da cabeça (`rebase`), para mãos e cabeça não se separarem.
    /// - Senão (3DoF, ou AR perdido): pela rotação do giroscópio e a posição atual da cabeça, como `invert(view)`.
    public func handPose(cameraToWorld m: simd_float4x4?) -> ScenePose { handFrame(cameraToWorld: m).pose }

    /// Pose olho → cena e o giro da imagem (0/90/180/270) para um quadro: a imagem vai ao MediaPipe em pé pela
    /// GRAVIDADE (no headset = o lado escolhido; na mão, em pé), e o "olho" é a câmera dessa imagem em pé.
    public func handFrame(cameraToWorld m: simd_float4x4?) -> (pose: ScenePose, rotation: Int) {
        lock.lock(); defer { lock.unlock() }
        let rot = imageRotation
        let upright = HeadFrames.uprightCameraInNative(rotation: rot)
        if mode == .sixDoF, let m = m, position.haveRaw0 {
            let a = Mat3.rotZ(heading0 - position.yawOff)
            let arToRaw = Mat3([1, 0, 0, 0, 0, -1, 0, 1, 0])          // (x, y, z) → (x, −z, y): HeadFrames.arRaw
            let cam = Mat3.columns(Vec3(Double(m.columns.0.x), Double(m.columns.0.y), Double(m.columns.0.z)),
                                   Vec3(Double(m.columns.1.x), Double(m.columns.1.y), Double(m.columns.1.z)),
                                   Vec3(Double(m.columns.2.x), Double(m.columns.2.y), Double(m.columns.2.z)))
            let t = HeadFrames.arRaw(Vec3(Double(m.columns.3.x), Double(m.columns.3.y), Double(m.columns.3.z))) + position.rebase - position.raw0
            return (ScenePose(rotation: a * arToRaw * cam * upright, translation: a * t), rot)
        }
        return (ScenePose(rotation: sceneCamera * upright, translation: headScene), rot)
    }

    public var reference: (heading0: Double, recenterCount: UInt32) {
        lock.lock(); defer { lock.unlock() }
        return (heading0, recenterCount)
    }
}
