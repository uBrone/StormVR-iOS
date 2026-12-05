import CoreVideo
import Foundation
import ImageIO
import simd

// Arquitetura de câmera compartilhada (Fase 4, preparação da Fase 5). Ver docs/ios/tecnico/HEAD_TRACKING.md §8.
//
// No Android, a MESMA sessão do ARCore alimenta a posição 6DoF e o rastreador de mãos: o quadro só é entregue às
// mãos "quando ele está livre (menor latência)" e, sem 6DoF, as mãos usam o giroscópio (VrRenderer.updateAr,
// submitHandFrame). No iOS, a câmera só pode ter UM dono por vez (ARSession ou AVCaptureSession). Daqui:
// - `CameraOwnership` garante um único dono, com motivo legível quando outro tenta abrir;
// - `CameraFrame` leva o `CVPixelBuffer` do próprio ARKit (sem cópia), o instante de captura, os intrínsecos e a
//   orientação da imagem para o MediaPipe;
// - `CameraFrameHub` entrega só o quadro mais recente a quem está livre (sem fila) e nunca guarda quadros.

/// Um quadro da câmera traseira, pronto para um consumidor (Fase 5: MediaPipe).
public struct CameraFrame {
    /// Buffer do próprio ARKit (`ARFrame.capturedImage`, YCbCr 420 biplanar). NÃO copiado: o consumidor deve
    /// terminar rápido e não guardar a referência (o ARKit avisa e degrada se quadros ficam retidos).
    public let pixelBuffer: CVPixelBuffer
    /// Instante da captura (s, mesma base de `ProcessInfo.systemUptime`, do CoreMotion e do `timeUs` do protocolo).
    public let timestamp: TimeInterval
    /// Intrínsecos da câmera em pixels da imagem (fx, fy, cx, cy), quando o ARKit os fornece.
    public let intrinsics: simd_float3x3?
    /// Resolução da imagem (pixels, orientação nativa do sensor: paisagem).
    public let imageWidth: Int
    public let imageHeight: Int
    /// Câmera → mundo do AR no instante do quadro (nil se o AR não está em rastreamento normal).
    public let cameraToWorld: simd_float4x4?
    /// Orientação para mostrar a imagem "de pé" com o celular deitado no headset (entrada do MediaPipe).
    public let orientation: CGImagePropertyOrientation

    public init(pixelBuffer: CVPixelBuffer, timestamp: TimeInterval, intrinsics: simd_float3x3?, imageWidth: Int,
                imageHeight: Int, cameraToWorld: simd_float4x4?, orientation: CGImagePropertyOrientation) {
        self.pixelBuffer = pixelBuffer; self.timestamp = timestamp; self.intrinsics = intrinsics
        self.imageWidth = imageWidth; self.imageHeight = imageHeight; self.cameraToWorld = cameraToWorld
        self.orientation = orientation
    }

    /// Orientação EXIF da imagem do sensor traseiro (nativa em paisagem, com o topo do celular à esquerda) para cada
    /// lado em que o celular fica no headset.
    public static func orientation(for landscape: HeadsetLandscape) -> CGImagePropertyOrientation {
        switch landscape {
        case .topLeft: return .up
        case .topRight: return .down
        }
    }
}

/// Quem consome quadros. `isBusy` true = o quadro é descartado (sem fila: sempre o mais recente).
public protocol CameraFrameConsumer: AnyObject {
    var isBusy: Bool { get }
    func consume(_ frame: CameraFrame)
}

/// Distribui quadros aos consumidores livres. Não guarda quadros e não cria fila.
public final class CameraFrameHub {
    private let lock = NSLock()
    private var consumers: [ObjectIdentifier: WeakConsumer] = [:]
    public private(set) var delivered: UInt64 = 0
    public private(set) var droppedBusy: UInt64 = 0

    private struct WeakConsumer { weak var c: CameraFrameConsumer? }

    public init() {}

    public var hasConsumers: Bool {
        lock.lock(); defer { lock.unlock() }
        return consumers.values.contains { $0.c != nil }
    }

    public func add(_ c: CameraFrameConsumer) {
        lock.lock(); consumers[ObjectIdentifier(c)] = WeakConsumer(c: c); lock.unlock()
    }

    public func remove(_ c: CameraFrameConsumer) {
        lock.lock(); consumers[ObjectIdentifier(c)] = nil; lock.unlock()
    }

    /// Chamado pela fonte a cada quadro. `make` só é avaliado se houver consumidor livre (evita trabalho à toa).
    public func publish(_ make: () -> CameraFrame?) {
        lock.lock()
        let live = consumers.values.compactMap { $0.c }
        lock.unlock()
        guard !live.isEmpty else { return }
        let free = live.filter { !$0.isBusy }
        lock.lock(); droppedBusy &+= UInt64(live.count - free.count); lock.unlock()
        guard !free.isEmpty, let f = make() else { return }
        for c in free { c.consume(f) }
        lock.lock(); delivered &+= UInt64(free.count); lock.unlock()
    }
}

/// Dono único da câmera traseira. ARKit (6DoF) e, na Fase 5, uma `AVCaptureSession` para as mãos em 3DoF não podem
/// abrir a câmera ao mesmo tempo.
public final class CameraOwnership {
    public static let shared = CameraOwnership()
    private let lock = NSLock()
    public private(set) var owner: String?

    public init() {}

    /// Tenta virar dono. Devolve nil em caso de sucesso, ou o nome do dono atual.
    public func acquire(_ who: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let o = owner, o != who { return o }
        owner = who
        return nil
    }

    public func release(_ who: String) {
        lock.lock(); if owner == who { owner = nil }; lock.unlock()
    }
}
