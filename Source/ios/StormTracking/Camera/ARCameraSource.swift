import ARKit
import AVFoundation
import Foundation

/// Sessão do ARKit para o 6DoF (equivale ao ARCore da Sala VR). É a DONA da câmera enquanto roda; os quadros vão
/// para o rastreamento da cabeça (só pose) e para o `CameraFrameHub` (Fase 5), sem cópia e sem reter `ARFrame`.
///
/// Configuração: `ARWorldTrackingConfiguration` com `worldAlignment = .gravity` (y para cima, rumo arbitrário: o
/// mesmo tipo de mundo do CoreMotion), sem detecção de planos (não usada e custa CPU). Funciona sem LiDAR e sem
/// TrueDepth (rastreamento visual-inercial da câmera traseira + IMU), o que o iPhone SE 2020 tem.
public final class ARCameraSource: NSObject, ARSessionDelegate {
    public static let ownerName = "ARKit (rastreamento 6DoF)"

    public struct Status: Equatable {
        public var running = false
        public var tracking: ARTrackingSummary = .notAvailable
        public var interrupted = false
        public var interruptions = 0
        public var failure: String?
        public var ambientLux: Double?
        public var videoFormat: String = "—"
        public var frames: UInt64 = 0
    }

    public let hub = CameraFrameHub()
    public var landscape: HeadsetLandscape = .default
    /// Chamado na fila do delegate a cada quadro (barato: só números).
    public var onFrame: ((ARSample) -> Void)?
    /// Chamado quando a sessão recomeça do zero (a posição perde a referência).
    public var onReset: (() -> Void)?
    public var onEvent: ((String) -> Void)?

    private let arSession = ARSession()
    private let delegateQueue = DispatchQueue(label: "StormVR-ARKit", qos: .userInteractive)
    private let lock = NSLock()
    private var st = Status()

    public override init() {
        super.init()
        arSession.delegate = self
        arSession.delegateQueue = delegateQueue
    }

    public static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    public var status: Status { lock.lock(); defer { lock.unlock() }; return st }

    /// Formato de vídeo mais leve que ainda dá 60 quadros/s (menos CPU/GPU e calor no A13; a Fase 5 usa a mesma imagem).
    static func preferredFormat() -> ARConfiguration.VideoFormat? {
        let f = ARWorldTrackingConfiguration.supportedVideoFormats
        let sixty = f.filter { $0.framesPerSecond >= 60 }
        let pool = sixty.isEmpty ? f : sixty
        return pool.min { $0.imageResolution.width * $0.imageResolution.height < $1.imageResolution.width * $1.imageResolution.height }
    }

    /// Abre a câmera. Devolve uma mensagem se não deu (outro dono, sem suporte, permissão negada).
    public func start() -> String? {
        guard Self.isSupported else { return "Este aparelho não suporta o rastreamento do ARKit (ou é o simulador)." }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            return "Sem permissão para a câmera. Ative em Ajustes > StormVR > Câmera."
        default: break   // .notDetermined: o próprio ARKit pede a permissão ao rodar
        }
        if let other = CameraOwnership.shared.acquire(Self.ownerName) { return "A câmera já está em uso por: \(other)." }
        let cfg = ARWorldTrackingConfiguration()
        cfg.worldAlignment = .gravity
        cfg.planeDetection = []
        cfg.isLightEstimationEnabled = true
        if let f = Self.preferredFormat() { cfg.videoFormat = f }
        let fmt = "\(Int(cfg.videoFormat.imageResolution.width))×\(Int(cfg.videoFormat.imageResolution.height)) @ \(cfg.videoFormat.framesPerSecond) qps"
        lock.lock(); st = Status(); st.running = true; st.videoFormat = fmt; lock.unlock()
        arSession.run(cfg, options: [.resetTracking, .removeExistingAnchors])
        onReset?()
        onEvent?("ARKit iniciado (\(fmt))")
        return nil
    }

    /// Fecha a câmera e libera a posse.
    public func stop() {
        arSession.pause()
        lock.lock(); st.running = false; lock.unlock()
        CameraOwnership.shared.release(Self.ownerName)
    }

    deinit { arSession.pause(); CameraOwnership.shared.release(Self.ownerName) }

    // MARK: ARSessionDelegate (fila `delegateQueue`)

    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let arrival = ProcessInfo.processInfo.systemUptime
        let cam = frame.camera
        let tracking = Self.summary(cam.trackingState)
        let m = cam.transform
        let sample = ARSample(position: Vec3(Double(m.columns.3.x), Double(m.columns.3.y), Double(m.columns.3.z)),
                              zColumn: Vec3(Double(m.columns.2.x), Double(m.columns.2.y), Double(m.columns.2.z)),
                              tracking: tracking, frameTime: frame.timestamp, arrivalTime: arrival)
        lock.lock()
        st.frames &+= 1
        st.tracking = tracking
        if let le = frame.lightEstimate { st.ambientLux = Double(le.ambientIntensity) }
        lock.unlock()
        onFrame?(sample)
        let land = landscape
        hub.publish {
            CameraFrame(pixelBuffer: frame.capturedImage, timestamp: frame.timestamp, intrinsics: cam.intrinsics,
                        imageWidth: CVPixelBufferGetWidth(frame.capturedImage), imageHeight: CVPixelBufferGetHeight(frame.capturedImage),
                        cameraToWorld: tracking.isNormal ? m : nil, orientation: CameraFrame.orientation(for: land))
        }
    }

    public func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let s = Self.summary(camera.trackingState)
        lock.lock(); st.tracking = s; lock.unlock()
        onEvent?("ARKit: rastreamento \(s.label)")
    }

    public func sessionWasInterrupted(_ session: ARSession) {
        lock.lock(); st.interrupted = true; st.interruptions += 1; lock.unlock()
        onEvent?("ARKit: sessão interrompida (câmera indisponível)")
    }

    public func sessionInterruptionEnded(_ session: ARSession) {
        lock.lock(); st.interrupted = false; lock.unlock()
        onEvent?("ARKit: interrupção terminou; tentando relocalizar")
    }

    /// Tenta relocalizar no mesmo mundo depois de uma interrupção (evita perder o referencial).
    public func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    public func session(_ session: ARSession, didFailWithError error: Error) {
        let why = Self.describe(error)
        lock.lock(); st.failure = why; st.running = false; lock.unlock()
        onEvent?("ARKit falhou: \(why)")
    }

    // MARK: textos

    static func summary(_ t: ARCamera.TrackingState) -> ARTrackingSummary {
        switch t {
        case .notAvailable: return .notAvailable
        case .normal: return .normal
        case .limited(let r):
            switch r {
            case .initializing: return .limited("inicializando (mova o celular devagar)")
            case .excessiveMotion: return .limited("movimento rápido demais")
            case .insufficientFeatures: return .limited("pouca textura ou pouca luz na cena")
            case .relocalizing: return .limited("relocalizando depois de uma interrupção")
            @unknown default: return .limited("motivo desconhecido")
            }
        @unknown default: return .notAvailable
        }
    }

    static func describe(_ e: Error) -> String {
        if let ae = e as? ARError {
            switch ae.code {
            case .cameraUnauthorized: return "sem permissão para a câmera (Ajustes > StormVR > Câmera)"
            case .sensorUnavailable, .sensorFailed: return "câmera ou sensores indisponíveis"
            case .unsupportedConfiguration: return "configuração não suportada neste aparelho"
            case .worldTrackingFailed: return "o rastreamento do mundo falhou (reinicie o 6DoF)"
            default: break
            }
        }
        return e.localizedDescription
    }
}
