import AVFoundation
import CoreMedia
import Foundation
import simd

/// Câmera traseira pela AVFoundation para as MÃOS no modo 3DoF (sem ARKit). No 6DoF a câmera é do ARKit e as mãos
/// usam os quadros dele (`ARCameraSource.hub`); as duas fontes nunca abrem juntas (`CameraOwnership`).
///
/// O código publicado do Android só tem mãos com o ARCore; o APK v0.4 "SEM ARcore" tem um modo sem ARCore cujo fonte
/// não foi publicado (V04-01). Aqui: imagem YCbCr 4:2:0 nativa (paisagem, sem girar), 1280×720 a até 60 qps,
/// quadros atrasados descartados pela própria saída, intrínsecos entregues pela câmera (ou estimados pelo campo de
/// visão do formato, se o aparelho não os entregar).
public final class AVCameraSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    public static let ownerName = "AVFoundation (mãos em 3DoF)"

    public struct Status: Equatable {
        public var running = false
        public var format = "—"
        public var intrinsicsSource = "—"
        public var frames: UInt64 = 0
        public var interrupted = false
        public var failure: String?
    }

    public let hub = CameraFrameHub()
    public var landscape: HeadsetLandscape = .default
    public var onEvent: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "StormVR-AVCamera", qos: .userInteractive)
    private let lock = NSLock()
    private var st = Status()
    private var estimated: simd_float3x3?
    private var observers: [NSObjectProtocol] = []
    private var configured = false
    private var wanted = false          // stop() antes da permissão/configuração terminar: não abre a câmera

    public override init() { super.init() }

    deinit { stop() }

    public var status: Status { lock.lock(); defer { lock.unlock() }; return st }

    /// Abre a câmera (assíncrono). Devolve uma mensagem se não deu para começar.
    public func start() -> String? {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: return "Sem permissão para a câmera. Ative em Ajustes > StormVR > Câmera."
        default: break
        }
        if let other = CameraOwnership.shared.acquire(Self.ownerName) { return "A câmera já está em uso por: \(other)." }
        lock.lock(); wanted = true; lock.unlock()
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard let self = self else { return }
            guard ok else {
                self.setFailure("sem permissão para a câmera (Ajustes > StormVR > Câmera)")
                CameraOwnership.shared.release(Self.ownerName)
                return
            }
            self.queue.async { self.configureAndRun() }
        }
        return nil
    }

    public func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        let s = session
        lock.lock(); wanted = false; st.running = false; lock.unlock()
        queue.async { if s.isRunning { s.stopRunning() } }
        CameraOwnership.shared.release(Self.ownerName)
    }

    private func setFailure(_ why: String) {
        lock.lock(); st.failure = why; st.running = false; lock.unlock()
        onEvent?("câmera (AVFoundation): \(why)")
    }

    private func configureAndRun() {
        lock.lock(); let go = wanted; lock.unlock()
        guard go else { return }
        if !configured {
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                setFailure("câmera traseira não encontrada"); return
            }
            session.beginConfiguration()
            guard let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
                session.commitConfiguration(); setFailure("não foi possível abrir a câmera traseira"); return
            }
            session.addInput(input)
            let out = AVCaptureVideoDataOutput()
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            out.alwaysDiscardsLateVideoFrames = true         // sem fila: só o quadro mais recente
            out.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(out) else { session.commitConfiguration(); setFailure("saída de vídeo indisponível"); return }
            session.addOutput(out)
            let fmt = Self.configureFormat(dev, session: session)
            if let c = out.connection(with: .video), c.isCameraIntrinsicMatrixDeliverySupported {
                c.isCameraIntrinsicMatrixDeliveryEnabled = true
                lock.lock(); st.intrinsicsSource = "entregues pela câmera"; lock.unlock()
            } else {
                estimated = Self.estimatedIntrinsics(dev)
                lock.lock(); st.intrinsicsSource = "estimados pelo campo de visão (\(String(format: "%.1f°", dev.activeFormat.videoFieldOfView)))"; lock.unlock()
            }
            if (try? dev.lockForConfiguration()) != nil {         // foco automático contínuo, como `applyFocus` com mãos
                if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                dev.unlockForConfiguration()
            }
            session.commitConfiguration()
            lock.lock(); st.format = fmt; lock.unlock()
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] _ in
                self?.lock.lock(); self?.st.interrupted = true; self?.lock.unlock()
                self?.onEvent?("câmera (AVFoundation): interrompida")
            })
            observers.append(nc.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in
                self?.lock.lock(); self?.st.interrupted = false; self?.lock.unlock()
                self?.onEvent?("câmera (AVFoundation): interrupção terminou")
            })
            observers.append(nc.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] n in
                let e = (n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "erro desconhecido"
                self?.setFailure("erro: \(e)")
            })
            configured = true
        }
        session.startRunning()
        lock.lock(); st.running = session.isRunning; let fmt = st.format; lock.unlock()
        onEvent?("câmera (AVFoundation) iniciada (\(fmt))")
    }

    /// 1280×720 YCbCr a 60 qps se houver; senão o preset 1280×720 (30 qps).
    static func configureFormat(_ dev: AVCaptureDevice, session: AVCaptureSession) -> String {
        let candidates = dev.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return d.width == 1280 && d.height == 720 && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 60 }
        }
        if let f = candidates.first, (try? dev.lockForConfiguration()) != nil {
            session.sessionPreset = .inputPriority
            dev.activeFormat = f
            dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
            dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
            dev.unlockForConfiguration()
            return "1280×720 @ 60 qps"
        }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let d = CMVideoFormatDescriptionGetDimensions(dev.activeFormat.formatDescription)
        return "\(d.width)×\(d.height) (preset)"
    }

    /// Intrínsecos aproximados pelo campo de visão horizontal do formato: fx = fy = (w/2) / tan(fov/2), centro no meio.
    static func estimatedIntrinsics(_ dev: AVCaptureDevice) -> simd_float3x3 {
        let d = CMVideoFormatDescriptionGetDimensions(dev.activeFormat.formatDescription)
        let w = Float(d.width), h = Float(d.height)
        let fov = max(dev.activeFormat.videoFieldOfView, 1) * .pi / 180
        let f = (w / 2) / tan(fov / 2)
        return simd_float3x3(columns: (SIMD3(f, 0, 0), SIMD3(0, f, 0), SIMD3(w / 2, h / 2, 1)))
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate (fila `queue`)

    public func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        // O relógio da captura é o mesmo de `systemUptime` (host time), como o `ARFrame.timestamp`.
        let ts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
        var k = estimated
        if let att = CMGetAttachment(sb, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil) as? Data,
           att.count >= MemoryLayout<matrix_float3x3>.size {
            k = att.withUnsafeBytes { $0.load(as: matrix_float3x3.self) }
        }
        lock.lock(); st.frames &+= 1; lock.unlock()
        let land = landscape
        hub.publish {
            CameraFrame(pixelBuffer: pb, timestamp: ts, intrinsics: k, imageWidth: CVPixelBufferGetWidth(pb),
                        imageHeight: CVPixelBufferGetHeight(pb), cameraToWorld: nil, orientation: CameraFrame.orientation(for: land))
        }
    }
}
