import CoreGraphics
import CoreVideo
import Foundation
import MediaPipeTasksVision
import VideoToolbox

/// Rastreamento REAL das mãos com o MediaPipe HandLandmarker (port de HandTracker.kt).
///
/// - Recebe quadros do `CameraFrameHub` (ARKit em 6DoF, AVFoundation em 3DoF): copia e reduz a imagem na hora e devolve
///   o buffer da câmera; uma fila de UM slot guarda só o quadro mais recente ("o último quadro vence").
/// - Thread própria "StormVR-HandTracker" (`.userInteractive`), com teto de quadros/s (`maxFps`, padrão 30).
/// - MediaPipe em `.video` com timestamps crescentes; GPU primeiro e CPU se a GPU falhar (2 erros seguidos);
///   auto-ajuste a cada 40 quadros (GPU × CPU e, se ainda pesado, meia resolução), como `autoTune`.
/// - Publica `latest` (HandsFrame, pontos na cena) para o envio ao driver e o diagnóstico.
public final class HandTracker: CameraFrameConsumer {
    public struct Config: Equatable {
        /// 1 = uma mão (mais leve), 2 = duas mãos (`VrState.twoHands`).
        public var maxHands: Int
        /// Teto de quadros/s do rastreador (`handMaxFps`, 10..60, padrão 30).
        public var maxFps: Int
        /// Calibração do tamanho da mão (`handScale`, 0,3..3, padrão 1).
        public var handScale: Float
        /// Modo leve: meia resolução sempre (`VrState.lite`).
        public var lite: Bool
        /// Só CPU (testes no simulador); no aparelho a GPU é tentada primeiro, como `USE_GPU = true`.
        public var cpuOnly: Bool
        /// Onde está o `hand_landmarker.task` (o app; nos testes, o bundle de testes).
        public var modelBundle: Bundle

        public init(maxHands: Int = 2, maxFps: Int = 30, handScale: Float = 1, lite: Bool = false, cpuOnly: Bool = false,
                    modelBundle: Bundle = .main) {
            self.maxHands = maxHands; self.maxFps = maxFps; self.handScale = handScale; self.lite = lite; self.cpuOnly = cpuOnly
            self.modelBundle = modelBundle
        }
        public var clampedFps: Int { min(max(maxFps, 10), 60) }
        public var clampedScale: Float { min(max(handScale, 0.3), 3) }
        public var clampedHands: Int { maxHands >= 2 ? 2 : 1 }
    }

    /// Largura da imagem de inferência. O Android pede ao ARCore a imagem de CPU mais próxima de 640×480; o ARKit
    /// entrega 1280×720, reduzida aqui para 640×360 (meia resolução: 320×180).
    public static let fullWidth = 640

    public struct Diagnostics {
        public var stage = "parado"
        public var delegate = "?"
        public var halfResolution = false
        public var submitted: UInt64 = 0
        public var processed: UInt64 = 0
        public var dropped: UInt64 = 0
        public var lastMs: Double = 0
        public var avgMs: Double = 0
        public var lastHands = 0
        public var procFps = 0
        public var camFps = 0
        public var cameraLatencyMs: Double = 45
        public var lastError = ""
        public var errors: UInt64 = 0
        public var imageSize = "—"
        public var swapVotes = 3
        /// Pontos 2D (0..1, imagem em pé) das mãos aceitas no último quadro, para a tela.
        public var overlay: [HandOverlay] = []
        public var overlayAspect: Double = 16.0 / 9.0
        /// A imagem que o MediaPipe recebeu (em pé, já reduzida), atualizada ~3 vezes por segundo, para a tela.
        public var preview: CGImage?
    }

    public let config: Config
    /// Pose olho → cena e giro da imagem para cada quadro (vem do `HeadTrackingEngine.handFrame`). Sem ele: pose
    /// identidade e o giro do lado escolhido (`CameraFrame.orientation`).
    public var poseProvider: ((CameraFrame) -> (pose: ScenePose, rotation: Int))?
    public var onEvent: ((String) -> Void)?

    private let lock = NSLock()
    private let cond = NSCondition()
    private let jobs = [HandFrameJob(), HandFrameJob()]
    private var pending = -1
    private var processing = -1
    private var running = false
    private var thread: Thread?
    private var latestFrame: HandsFrame?
    private var diag = Diagnostics()
    private var ready = false
    private var halfAuto = false
    private var subCount = 0, subWindow = 0.0, fpsCount = 0, fpsWindow = 0.0
    private var cameraLatency = 0.045
    private var stateProcessor = HandProcessor()
    private var errorShown = false

    public init(config: Config) { self.config = config }

    // MARK: controle 6DoF com bolinhas (`processDots`)

    /// Fonte "CONTROLE COM BOLINHAS" (`handSource = 1`): em vez das mãos, procura as bolinhas do celular-controle.
    public struct DotsSettings: Equatable {
        public var left: Bool            // a mão que o controle ocupa (`dotsLeft`)
        public var screenWmm: Float      // largura da TELA do celular-controle (`dotsScreenW`)
        public var screenHmm: Float      // altura (`dotsScreenH`)
        public var scale: Float          // calibração (`handScale`)
        public init(left: Bool, screenWmm: Float, screenHmm: Float, scale: Float) {
            self.left = left; self.screenWmm = screenWmm; self.screenHmm = screenHmm; self.scale = scale
        }
    }
    /// nil = mãos (MediaPipe). Pode mudar com o rastreador rodando (o original lê o estado a cada quadro).
    public var dots: DotsSettings? {
        get { lock.lock(); defer { lock.unlock() }; return dotsCfg }
        set { lock.lock(); dotsCfg = newValue; lock.unlock() }
    }
    /// Último quadro das bolinhas: vistas (`dotsSeen`) e a distância medida sem a escala (`dotsDepthRaw`).
    public var dotsStatus: (seen: Bool, depthRaw: Float) { lock.lock(); defer { lock.unlock() }; return (dotsSeen, dotsDepthRaw) }

    private var dotsCfg: DotsSettings?
    private var dotsSeen = false, dotsDepthRaw: Float = 0
    private let dotDetector = DotDetector()
    private var dotPts = [Float](repeating: 0, count: 63)
    private var dotPrev = [Float](repeating: 0, count: 63)
    private var dotVel: [Float] = [0, 0, 0]
    private var dotLast = 0.0, dotLastSeen = 0.0
    private var dotInit = false
    private var dotFilter = OneEuro(n: 63, minCutoff: 2.2, beta: 28, dCutoff: 1.0)

    /// Publica o mesmo `HandsFrame` das mãos, com UMA "mão" = o celular-controle (HandTracker.processDots).
    private func processDots(_ j: HandFrameJob, _ d: DotsSettings, t0: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let r = dotDetector.detect(j, screenWmm: d.screenWmm, screenHmm: d.screenHmm, scale: d.scale, now: now)
        let slot = d.left ? 0 : 1
        if let r = r {
            lock.lock(); dotsDepthRaw = r.depthRaw; lock.unlock()
            dotPts = r.pts
            if !dotInit { dotFilter.reset(); dotInit = true; dotLast = 0; dotVel = [0, 0, 0] }
            dotFilter.apply(&dotPts, t: Float(now - t0))
            if dotLast != 0 {
                let dt = max(Float(now - dotLast), 1e-3)
                for c in 0..<3 { dotVel[c] = min(max(0.5 * dotVel[c] + 0.5 * ((dotPts[c] - dotPrev[c]) / dt), -3), 3) }
            }
            dotPrev = dotPts
            dotLast = now; dotLastSeen = now
        } else if now - dotLastSeen > 0.25 {
            dotInit = false
        }
        let live = dotInit && now - dotLastSeen <= 0.25
        var valid = [false, false]; valid[slot] = live
        let pts = (0..<2).map { $0 == slot ? dotPts : [Float](repeating: 0, count: 63) }
        let vels = (0..<2).map { $0 == slot ? dotVel : [Float](repeating: 0, count: 3) }
        let lat = min(max(now - j.submitted, 0), 0.4)
        let frame = HandsFrame(valid: valid, pts: pts, vel: vels, pinch: [false, false], ratio: [1, 1], closing: [false, false],
                               latency: lat, arrival: now, overlay: [])
        lock.lock()
        dotsSeen = r != nil
        latestFrame = frame
        diag.processed &+= 1
        diag.lastHands = live ? 1 : 0
        diag.overlay = []
        fpsCount += 1
        if now - fpsWindow >= 1 { diag.procFps = fpsCount; fpsCount = 0; fpsWindow = now }
        lock.unlock()
    }

    deinit { stop() }

    public var latest: HandsFrame? { lock.lock(); defer { lock.unlock() }; return latestFrame }
    public var diagnostics: Diagnostics { lock.lock(); defer { lock.unlock() }; return diag }
    /// Atraso da câmera medido (s): EMA 0,8/0,2 de (chegada − captura), aceito entre 3 e 250 ms, inicial 45 ms
    /// (`arLatNs` do VrRenderer). Usado na previsão das mãos.
    public var measuredCameraLatency: Double { lock.lock(); defer { lock.unlock() }; return cameraLatency }

    public func start() {
        cond.lock()
        guard !running else { cond.unlock(); return }
        running = true; pending = -1; processing = -1
        cond.unlock()
        lock.lock(); diag = Diagnostics(); diag.stage = "carregando o modelo…"; ready = false; latestFrame = nil; lock.unlock()
        let t = Thread { [weak self] in self?.run() }
        t.name = "StormVR-HandTracker"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    public func stop() {
        cond.lock(); running = false; cond.broadcast(); cond.unlock()
        thread = nil
        lock.lock(); ready = false; latestFrame = nil; diag.overlay = []; diag.preview = nil; lock.unlock()
    }

    // MARK: CameraFrameConsumer (fila da câmera)

    /// Só recusa enquanto o modelo não carregou: com o rastreador ocupado, o quadro novo SUBSTITUI o pendente.
    public var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return !ready }

    public func consume(_ frame: CameraFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        let lat = now - frame.timestamp
        lock.lock(); let autoHalf = halfAuto; lock.unlock()
        let half = config.lite || autoHalf
        let target = half ? Self.fullWidth / 2 : Self.fullWidth
        let pr: (pose: ScenePose, rotation: Int) = poseProvider?(frame) ?? (pose: ScenePose.identity, rotation: frame.orientation == .down ? 180 : 0)
        cond.lock()
        guard running else { cond.unlock(); return }
        let idx = pending >= 0 ? pending : (processing == 0 ? 1 : 0)
        let j = jobs[idx]
        let ok = j.copy(from: frame.pixelBuffer, targetWidth: target)
        if ok {
            if let k = frame.intrinsics {
                j.camera = HandCameraModel(fx: k.columns.0.x, fy: k.columns.1.y, cx: k.columns.2.x, cy: k.columns.2.y)
            }
            j.rotation = pr.rotation
            j.pose = pr.pose
            j.timestamp = frame.timestamp
            j.submitted = now
            let replaced = pending >= 0
            pending = idx
            cond.signal()
            cond.unlock()
            lock.lock()
            if replaced { diag.dropped &+= 1 }
            diag.submitted &+= 1
            subCount += 1
            if now - subWindow >= 1 { diag.camFps = subCount; subCount = 0; subWindow = now }
            if lat > 0.003 && lat < 0.25 { cameraLatency = 0.8 * cameraLatency + 0.2 * lat }
            diag.cameraLatencyMs = cameraLatency * 1000
            lock.unlock()
        } else {
            cond.unlock()
            lock.lock(); diag.lastError = "formato de imagem da câmera não suportado"; lock.unlock()
        }
    }

    // MARK: thread

    private func setStage(_ s: String) { lock.lock(); diag.stage = s; lock.unlock() }

    private func makeLandmarker(gpu: Bool, hands: Int) throws -> HandLandmarker {
        guard let url = HandModel.url(in: config.modelBundle) else { throw HandLandmarkerProbe.ProbeError.modelMissing }
        let o = HandLandmarkerOptions()
        o.baseOptions.modelAssetPath = url.path
        o.baseOptions.delegate = gpu ? .GPU : .CPU
        o.runningMode = .video
        o.numHands = hands
        o.minHandDetectionConfidence = 0.5
        o.minHandPresenceConfidence = 0.5
        o.minTrackingConfidence = 0.5
        return try HandLandmarker(options: o)
    }

    private func run() {
        let t0 = ProcessInfo.processInfo.systemUptime
        let converter = HandImageConverter()
        let hands = config.clampedHands
        var usingGpu = !config.cpuOnly
        var landmarker: HandLandmarker?
        // Modelo embutido (sem download): confere tamanho, como o Android exige > 1 MB.
        if let url = HandModel.url(in: config.modelBundle), let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
           size == HandModel.expectedSize {
            if usingGpu { landmarker = try? makeLandmarker(gpu: true, hands: hands) }
            if landmarker == nil {
                usingGpu = false
                do { landmarker = try makeLandmarker(gpu: false, hands: hands) } catch {
                    fail("não iniciou: \(error.localizedDescription)"); return
                }
            }
        } else {
            fail("modelo hand_landmarker.task ausente ou com tamanho errado no app"); return
        }
        lock.lock(); diag.delegate = usingGpu ? "GPU" : "CPU"; diag.stage = "pronto"; ready = true; lock.unlock()
        onEvent?("mãos: modelo pronto (\(usingGpu ? "GPU" : "CPU"), até \(hands) mão\(hands > 1 ? "s" : ""))")

        var lastProc = 0.0, lastTsMs = 0, consecutiveErrors = 0, lastPreview = 0.0
        var benchSum = 0.0, benchN = 0, benchPhase = 0, avg0 = 0.0, emaMs = 0.0
        var switchTo: Bool? = nil        // true = GPU, false = CPU
        while true {
            cond.lock(); let alive = running; cond.unlock()
            if !alive { break }
            // teto de quadros/s (padrão 30): menos calor
            let gap = 1.0 / Double(config.clampedFps)
            let wait = gap - (ProcessInfo.processInfo.systemUptime - lastProc)
            if wait > 0.001 { Thread.sleep(forTimeInterval: wait) }
            lastProc = ProcessInfo.processInfo.systemUptime
            if let target = switchTo {
                landmarker = (try? makeLandmarker(gpu: target, hands: hands)) ?? (try? makeLandmarker(gpu: false, hands: hands))
                usingGpu = landmarker != nil && target
                switchTo = nil
                stateProcessor.resetHands()
                benchSum = 0; benchN = 0
                lock.lock(); diag.delegate = usingGpu ? "GPU" : "CPU"; lock.unlock()
                if landmarker == nil { fail("não conseguiu recriar o MediaPipe"); return }
            }
            cond.lock()
            if pending < 0 && running { _ = cond.wait(until: Date().addingTimeInterval(0.2)) }
            let idx = pending
            if !running { cond.unlock(); break }
            pending = -1
            processing = idx
            cond.unlock()
            if idx < 0 { continue }
            let j = jobs[idx]
            let start = ProcessInfo.processInfo.systemUptime
            if let d = dots {                                         // `if (st.handSource == 1) { processDots(j); return }`
                processDots(j, d, t0: t0)
                cond.lock(); processing = -1; cond.unlock()
                continue
            }
            do {
                guard let lm = landmarker else { break }
                guard j.camera.fx > 0, j.camera.fy > 0 else { throw HandTrackerError.noIntrinsics }
                guard let pb = converter.convert(j) else { throw HandTrackerError.conversion }
                let image = try MPImage(pixelBuffer: pb)
                var ts = Int(j.timestamp * 1000)
                if ts <= lastTsMs { ts = lastTsMs + 1 }
                lastTsMs = ts
                let res = try lm.detect(videoFrame: image, timestampInMilliseconds: ts)
                let found = Self.landmarks(from: res)
                let cam = j.inferenceCamera
                let ghost = Float(max(j.width, j.height)) / Float(Self.fullWidth)
                let g = HandFrameGeometry(width: j.outputWidth, height: j.outputHeight, camera: cam, ghostScale: ghost)
                let now = ProcessInfo.processInfo.systemUptime
                if ProcessInfo.processInfo.systemUptime - lastPreview > 0.33 {
                    lastPreview = ProcessInfo.processInfo.systemUptime
                    var img: CGImage?
                    VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &img)
                    lock.lock(); diag.preview = img; lock.unlock()
                }
                let frame = stateProcessor.process(found, geometry: g, pose: j.pose, handScale: config.clampedScale,
                                                   wantHands: hands, now: now, t0: t0, submitted: j.submitted)
                let ms = (now - start) * 1000
                emaMs = emaMs == 0 ? ms : 0.9 * emaMs + 0.1 * ms
                consecutiveErrors = 0
                lock.lock()
                latestFrame = frame
                diag.processed &+= 1
                diag.lastMs = ms; diag.avgMs = emaMs
                diag.lastHands = res.landmarks.count
                diag.overlay = frame.overlay
                diag.overlayAspect = Double(j.outputWidth) / Double(max(j.outputHeight, 1))
                diag.imageSize = "\(j.outputWidth)×\(j.outputHeight)\(j.rotation != 0 ? " (girada \(j.rotation)°)" : "")"
                diag.halfResolution = halfAuto || config.lite
                diag.swapVotes = stateProcessor.swapVotes
                fpsCount += 1
                if now - fpsWindow >= 1 { diag.procFps = fpsCount; fpsCount = 0; fpsWindow = now }
                lock.unlock()
                for e in frame.events { onEvent?("mãos: \(e)") }
                benchSum += ms; benchN += 1
                if benchN >= 40 {
                    let avg = benchSum / Double(benchN)
                    benchSum = 0; benchN = 0
                    switch benchPhase {
                    case 0:
                        avg0 = avg
                        if avg <= 28 || config.cpuOnly { benchPhase = 3 } else { switchTo = !usingGpu; benchPhase = 1 }
                    case 1:
                        benchPhase = 3
                        if avg >= avg0 * 0.85 { switchTo = !usingGpu }      // não ficou 15% mais rápido: volta
                    default:
                        lock.lock()
                        if avg > 26 && !halfAuto && !config.lite {
                            halfAuto = true
                            lock.unlock()
                            onEvent?(String(format: "mãos: média %.0f ms por quadro; passando para meia resolução", avg))
                        } else { lock.unlock() }
                    }
                }
            } catch {
                consecutiveErrors += 1
                lock.lock(); diag.errors &+= 1; diag.lastError = error.localizedDescription; lock.unlock()
                if !errorShown { errorShown = true; onEvent?("mãos: erro no rastreamento: \(error.localizedDescription)") }
                if usingGpu && consecutiveErrors >= 2 {
                    landmarker = try? makeLandmarker(gpu: false, hands: hands)
                    usingGpu = false
                    consecutiveErrors = 0
                    lock.lock(); diag.delegate = "CPU (a GPU falhou)"; lock.unlock()
                    onEvent?("mãos: a GPU falhou; usando a CPU")
                    if landmarker == nil { fail("não conseguiu usar a CPU"); return }
                }
            }
            cond.lock(); processing = -1; cond.unlock()
        }
        lock.lock(); ready = false; if diag.stage == "pronto" { diag.stage = "parado" }; lock.unlock()
    }

    private func fail(_ why: String) {
        lock.lock(); diag.stage = "FALHA"; diag.lastError = why; ready = false; lock.unlock()
        cond.lock(); running = false; cond.unlock()
        onEvent?("mãos: \(why)")
    }

    enum HandTrackerError: LocalizedError {
        case conversion, noIntrinsics
        var errorDescription: String? {
            self == .conversion ? "falha ao converter a imagem da câmera" : "a câmera não informou os intrínsecos"
        }
    }

    /// Resultado do MediaPipe → estruturas Swift puras (o `HandProcessor` não depende do MediaPipe).
    static func landmarks(from r: HandLandmarkerResult) -> [HandLandmarks] {
        var out: [HandLandmarks] = []
        for k in 0..<r.landmarks.count {
            let nl = r.landmarks[k]
            let wl = k < r.worldLandmarks.count ? r.worldLandmarks[k] : []
            guard nl.count >= 21, wl.count >= 21 else { continue }
            let cat = k < r.handedness.count ? r.handedness[k].first : nil
            out.append(HandLandmarks(image: nl.map { SIMD3($0.x, $0.y, $0.z) }, world: wl.map { SIMD3($0.x, $0.y, $0.z) },
                                     label: cat?.categoryName ?? "", score: cat?.score ?? 0))
        }
        return out
    }
}
