import CoreMotion
import Foundation
import StormCore

/// Sessão de rastreamento REAL da cabeça: CoreMotion (+ ARKit em 6DoF) → `HeadTrackingEngine` → `PCLink` (UDP 5556).
/// Equivale ao `PoseService`/`PoseSender` (3DoF) e ao `PcLink` da Sala VR em "só rastreamento" (6DoF) do Android.
///
/// Regras:
/// - só envia pose produzida pelos sensores (nunca sintética; o teste sintético da Fase 3 é outra tela);
/// - a cada amostra nova do CoreMotion (100 Hz), envia a pose válida mais recente; amostras atrasadas são descartadas
///   (não há fila de poses);
/// - nada roda na thread principal; o envio usa o `PCLink` da Fase 3 (mesmo socket, sessão, seq e diagnóstico);
/// - `stop()` encerra sensores, câmera e sockets.
public final class HeadTrackingSession {
    public struct Config: Equatable {
        public var host: String
        public var headPort: UInt16
        public var deviceId: UInt32
        public var mode: HeadTrackingMode
        public var landscape: HeadsetLandscape
        /// Taxa máxima de envio (Hz). Android: `Prefs.rate`, padrão 120, limitado a 20..500 (PoseSender.kt:53).
        public var rateHz: Int
        /// Velocidade da previsão de posição reforçada pelo acelerômetro (VrState.imuPos, padrão ligado).
        public var useAccelerometer: Bool
        /// Mãos pela câmera (Fase 5). nil = só a cabeça.
        public var hands: Hands?
        /// Liga a câmera mesmo sem mãos (passthrough da Sala VR): os quadros saem pelo `cameraHub`.
        public var cameraAlways = false
        /// Envia ao PC. Na Sala VR só com "MODO PC" ligado (`startPcLink`: `if (!state.pcMode) return`); sem isso, a
        /// cabeça e as mãos rodam só para a sala, sem socket e sem exigir o IP.
        public var sendToPC = true

        public struct Hands: Equatable {
            public var tracker: HandTracker.Config
            /// Envia a posição / a pinça das mãos ao driver (`pcpos`/`pcpinch`, padrão ligados).
            public var sendPos: Bool
            public var sendPinch: Bool
            /// Só iOS (divergência aprovada em 2026-12-08): "Estabilizar o clique" da Sala (`clickfreeze`, s) também na
            /// direção enviada ao SteamVR.
            public var clickFreeze: Double
            public init(tracker: HandTracker.Config = .init(), sendPos: Bool = true, sendPinch: Bool = true, clickFreeze: Double = 0.12) {
                self.tracker = tracker; self.sendPos = sendPos; self.sendPinch = sendPinch; self.clickFreeze = clickFreeze
            }
        }

        public init(host: String, headPort: UInt16 = Kbt.portHead, deviceId: UInt32, mode: HeadTrackingMode,
                    landscape: HeadsetLandscape = .default, rateHz: Int = StormSettings.defaultRateHz, useAccelerometer: Bool = true,
                    hands: Hands? = nil) {
            self.host = host; self.headPort = headPort; self.deviceId = deviceId; self.mode = mode
            self.landscape = landscape; self.rateHz = rateHz; self.useAccelerometer = useAccelerometer; self.hands = hands
        }

        public var clampedRateHz: Int { min(max(rateHz, 20), 500) }
    }

    /// Frequência pedida ao CoreMotion. 100 Hz é o máximo prático do `CMDeviceMotion` nos iPhones; valores maiores
    /// não aumentam a taxa real (medida e mostrada na tela).
    public static let motionHz = 100.0
    /// Amostra mais velha que isto ao ser processada é descartada (a fila do CoreMotion atrasou): prioriza a mais nova.
    public static let staleSample = 0.05

    public struct Snapshot {
        public var engine: HeadTrackingEngine.Snapshot
        public var link: PCLink.ChannelStatus
        public var ar: ARCameraSource.Status?
        public var motionHz: Double
        public var sendHz: Double
        public var arHz: Double
        public var localLatency: LatencyStat
        public var staleDropped: UInt64
        /// Poses não enviadas porque o socket ainda não estava pronto (início ou rede caiu).
        public var notReadySkipped: UInt64
        public var sent: UInt64
        public var motionAvailable: Bool
        public var running: Bool
        public var stopReason: String?
        // mãos (nil sem mãos)
        public var hands: HandTracker.Diagnostics?
        public var handsOutput: HandsOutput
        public var handLink: PCLink.ChannelStatus?
        public var handSent: UInt64
        public var handSendHz: Double
        public var avCamera: AVCameraSource.Status?
    }

    /// Intervalo mínimo entre pacotes de mãos: "no máximo ~60 pacotes/s" (PcLink.kt:114-117, 16 ms).
    public static let handGap = 0.016

    public let config: Config
    public let link: PCLink
    public let engine: HeadTrackingEngine
    public var onEvent: ((String) -> Void)?

    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let motionQueue: OperationQueue
    private var ar: ARCameraSource?
    private var av: AVCameraSource?
    public private(set) var handTracker: HandTracker?
    private var predictor = HandRenderPredictor()
    private var packetBuilder = HandPacketBuilder()
    private var lastHandSend = 0.0
    private var handSent: UInt64 = 0
    private var handRate = RateMeter()
    private var lastHandsOutput = HandsOutput()
    private let lock = NSLock()
    private var motionRate = RateMeter()
    private var sendRate = RateMeter()
    private var arRate = RateMeter()
    private var latency = LatencyStat()
    private var staleDropped: UInt64 = 0
    private var notReadySkipped: UInt64 = 0
    private var sentCount: UInt64 = 0
    private var lastSendTime = 0.0
    private var running = false
    private var stopReason: String?

    public init(config: Config) {
        self.config = config
        link = PCLink(config: PCLink.Config(host: config.host, headPort: config.headPort, deviceId: config.deviceId))
        engine = HeadTrackingEngine(mode: config.mode, landscape: config.landscape, useAccelerometer: config.useAccelerometer)
        motionQueue = OperationQueue()
        motionQueue.name = "StormVR-HeadMotion"
        motionQueue.maxConcurrentOperationCount = 1
        motionQueue.qualityOfService = .userInteractive
    }

    deinit { stop(reason: "sessão descartada") }

    public static var motionAvailable: Bool { CMMotionManager().isDeviceMotionAvailable }

    /// Liga tudo. Devolve um problema que impede o início (sem sensor, IP inválido, câmera indisponível).
    public func start() -> String? {
        lock.lock(); let already = running; lock.unlock()
        if already { return nil }
        guard motion.isDeviceMotionAvailable else { return "Este aparelho não tem o sensor de movimento combinado (ou é o simulador)." }
        if config.sendToPC, let p = link.config.hostProblem { return p }
        if config.mode == .sixDoF {
            let src = ARCameraSource()
            src.landscape = config.landscape
            src.onFrame = { [weak self] s in self?.handleAR(s) }
            src.onReset = { [weak self] in self?.engine.arSessionReset() }
            src.onEvent = { [weak self] e in self?.onEvent?(e) }
            if let why = src.start() { return why }
            lock.lock(); ar = src; lock.unlock()
        }
        if config.hands == nil && config.cameraAlways && config.mode == .threeDoF {
            let cam = AVCameraSource()             // passthrough em 3DoF sem mãos: a mesma fonte das mãos, sem consumidor de IA
            cam.landscape = config.landscape
            cam.onEvent = { [weak self] e in self?.onEvent?(e) }
            if let why = cam.start() { stopSources(); return why }
            lock.lock(); av = cam; lock.unlock()
        }
        if let hc = config.hands {
            let t = HandTracker(config: hc.tracker)
            let eng = engine
            t.poseProvider = { f in eng.handFrame(cameraToWorld: f.cameraToWorld) }
            t.onEvent = { [weak self] e in self?.onEvent?(e) }
            if config.mode == .sixDoF, let src = ar {
                src.hub.add(t)                     // 6DoF: os MESMOS quadros do ARKit (sem segunda captura)
            } else {
                let cam = AVCameraSource()         // 3DoF: câmera pela AVFoundation
                cam.landscape = config.landscape
                cam.onEvent = { [weak self] e in self?.onEvent?(e) }
                if let why = cam.start() { stopSources(); return why }
                cam.hub.add(t)
                lock.lock(); av = cam; lock.unlock()
            }
            t.start()
            lock.lock(); handTracker = t; lock.unlock()
        }
        // só a porta da cabeça, como o PoseService do Android; com mãos, também a 5557 (PcLink da Sala VR)
        if config.sendToPC { link.start(channels: config.hands == nil ? [.head] : [.head, .hand]) }
        // .xArbitraryZVertical: z vertical, rumo arbitrário, SEM magnetômetro — o equivalente ao GAME_ROTATION_VECTOR
        // que o Android usa (HeadTracker.kt). O magnetômetro corrigiria a deriva de rumo, mas puxa o rumo perto de
        // metais/ímãs (o headset tem ímãs); o driver e o botão Recentrar já tratam o rumo arbitrário.
        motion.deviceMotionUpdateInterval = 1 / Self.motionHz
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] dm, err in
            guard let self = self else { return }
            if let dm = dm { self.handleMotion(dm) } else if let e = err { self.onEvent?("CoreMotion: \(e.localizedDescription)") }
        }
        lock.lock(); running = true; stopReason = nil; lock.unlock()
        onEvent?("início: \(config.mode.rawValue), \(config.landscape.label.lowercased()), PC \(config.host):\(config.headPort), sessão \(String(format: "%08X", link.session))")
        return nil
    }

    /// Encerramento seguro: para os sensores, libera a câmera e fecha os sockets.
    public func stop(reason: String) {
        lock.lock()
        let was = running
        running = false
        if was { stopReason = reason }
        lock.unlock()
        motion.stopDeviceMotionUpdates()
        motionQueue.cancelAllOperations()
        altimeter.stopRelativeAltitudeUpdates()
        stopSources()
        link.stop()
        if was { onEvent?("fim: \(reason)") }
    }

    private func stopSources() {
        lock.lock(); let src = ar, cam = av, t = handTracker; ar = nil; av = nil; lock.unlock()
        t?.stop()
        cam?.stop()
        src?.stop()
    }

    public func recenter() {
        engine.requestRecenter()
        onEvent?("recentralizar pedido")
    }

    /// Mãos previstas mais recentes (mesmo referencial da cena da cabeça), barato para ler a cada quadro de desenho.
    public var latestHands: HandsOutput { lock.lock(); defer { lock.unlock() }; return lastHandsOutput }

    public var cameraHub: CameraFrameHub? { lock.lock(); defer { lock.unlock() }; return ar?.hub ?? av?.hub }

    /// Extras do 3DoF (HeadExtras.kt): inclinar e barômetro. O barômetro só roda com a opção ligada.
    public func setExtras(leanOn: Bool, leanCm: Int, baroOn: Bool, baroGain: Float, send: Bool) {
        engine.setExtras(leanOn: leanOn, leanCm: leanCm, baroOn: baroOn, baroGain: baroGain, send: send)
        altimeter.stopRelativeAltitudeUpdates()
        guard baroOn, CMAltimeter.isRelativeAltitudeAvailable() else { return }
        let eng = engine
        altimeter.startRelativeAltitudeUpdates(to: motionQueue) { d, _ in
            if let d = d { eng.ingestAltitude(d.relativeAltitude.doubleValue) }
        }
    }

    public var snapshot: Snapshot {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        motionRate.decay(now: now); sendRate.decay(now: now); arRate.decay(now: now); handRate.decay(now: now)
        let s = (motionRate.hz, sendRate.hz, arRate.hz, latency, staleDropped, sentCount, running, stopReason, notReadySkipped)
        let src = ar, cam = av, t = handTracker, ho = lastHandsOutput, hs = handSent, hz = handRate.hz
        lock.unlock()
        let hasHands = config.hands != nil
        return Snapshot(engine: engine.snapshot, link: link.status(of: .head), ar: src?.status, motionHz: s.0, sendHz: s.1,
                        arHz: s.2, localLatency: s.3, staleDropped: s.4, notReadySkipped: s.8, sent: s.5, motionAvailable: motion.isDeviceMotionAvailable,
                        running: s.6, stopReason: s.7, hands: t?.diagnostics, handsOutput: ho,
                        handLink: hasHands ? link.status(of: .hand) : nil, handSent: hs, handSendHz: hz, avCamera: cam?.status)
    }

    // MARK: fila do CoreMotion

    private func handleMotion(_ dm: CMDeviceMotion) {
        let now = ProcessInfo.processInfo.systemUptime
        let q = dm.attitude.quaternion
        let sample = MotionSample(attitude: Quat(w: q.w, x: q.x, y: q.y, z: q.z),
                                  gravity: Vec3(dm.gravity.x, dm.gravity.y, dm.gravity.z),
                                  userAcceleration: Vec3(dm.userAcceleration.x, dm.userAcceleration.y, dm.userAcceleration.z),
                                  rotationRate: Vec3(dm.rotationRate.x, dm.rotationRate.y, dm.rotationRate.z),
                                  timestamp: dm.timestamp)
        lock.lock(); motionRate.tick(at: now); lock.unlock()
        guard let pose = engine.ingest(sample, now: now) else { return }
        if now - dm.timestamp > Self.staleSample {          // a fila atrasou: esta já não é a mais recente útil
            lock.lock(); staleDropped &+= 1; lock.unlock()
            return
        }
        lock.lock()
        let minGap = 1.0 / Double(config.clampedRateHz) * 0.9
        let due = now - lastSendTime >= minGap
        if due { lastSendTime = now }
        let isRunning = running
        lock.unlock()
        guard due, isRunning else { return }
        guard link.status(of: .head).state.isReady else {
            lock.lock(); notReadySkipped &+= 1; lock.unlock()
            sendHandsIfDue(now: now)         // sem PC: as mãos continuam atualizando para a Sala VR
            return
        }
        link.sendHead(quat: pose.kbtQuat, pos: pose.kbtPos, flags: pose.flags, trackingMode: pose.trackingMode,
                      recenterCount: pose.recenterCount, timeUs: pose.timeUs, synthetic: false)
        let after = ProcessInfo.processInfo.systemUptime
        lock.lock()
        sentCount &+= 1
        sendRate.tick(at: after)
        latency.add((after - dm.timestamp) * 1000, at: after)
        lock.unlock()
        sendHandsIfDue(now: after)
    }

    /// Mãos: previsão + suavização (`VrRenderer.updateHands`) e pacote KBH1 relativo à cabeça (`PcLink.handLoop`), no
    /// máximo a cada 16 ms. Com mãos ligadas, o pacote sai mesmo sem mão visível (lados sem `TRACKED`), como no Android.
    private func sendHandsIfDue(now: Double) {
        guard let hc = config.hands, let t = handTracker, now - lastHandSend >= Self.handGap else { return }
        lastHandSend = now
        // modo câmera da Sala (cameraAlways): sem o atraso da câmera, como `camLat = 0` no VrRenderer.updateHands
        let out = predictor.update(t.latest, now: now, cameraLatency: config.cameraAlways ? 0 : t.measuredCameraLatency)
        let head = engine.headInScene
        let pkt = packetBuilder.build(out, gaze: head.gaze, head: head.position, sendPos: hc.sendPos, sendPinch: hc.sendPinch,
                                       now: now, clickFreeze: hc.clickFreeze)
        lock.lock(); lastHandsOutput = out; lock.unlock()
        guard link.status(of: .hand).state.isReady else { return }
        link.sendHands(flags: pkt.flags, left: pkt.left, right: pkt.right, synthetic: false)
        lock.lock(); handSent &+= 1; handRate.tick(at: now); lock.unlock()
    }

    // MARK: fila do ARKit

    private func handleAR(_ s: ARSample) {
        lock.lock(); arRate.tick(at: s.arrivalTime); lock.unlock()
        engine.ingest(s)
    }
}
