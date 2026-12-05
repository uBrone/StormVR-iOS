import Foundation
import MediaPipeTasksVision
import UIKit

/// Verificação real de integração com o MediaPipe Tasks Vision: cria um HandLandmarker
/// com o modelo embutido e executa uma inferência numa imagem preta (resultado esperado:
/// nenhuma mão). NÃO é o rastreamento de mãos — esse é portado na Fase 5
/// (docs/ios/tecnico/HAND_TRACKING.md). Usado pela tela de diagnóstico e pelos testes.
public enum HandLandmarkerProbe {
    public struct Result: Equatable {
        public let handsDetected: Int
        public let milliseconds: Double
    }

    public enum ProbeError: Error, Equatable {
        case modelMissing
        case imageCreationFailed
    }

    /// Executa a verificação. Bloqueia a thread chamadora; chame fora da main thread.
    public static func run(bundle: Bundle = .main) throws -> Result {
        guard let modelURL = HandModel.url(in: bundle) else { throw ProbeError.modelMissing }

        // Mesmos parâmetros do Android (HandTracker.kt): até 2 mãos, confianças 0,5.
        let options = HandLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelURL.path
        options.baseOptions.delegate = .CPU          // CPU: funciona também no simulador
        options.runningMode = .image
        options.numHands = 2
        options.minHandDetectionConfidence = 0.5
        options.minHandPresenceConfidence = 0.5
        options.minTrackingConfidence = 0.5

        let start = Date()
        let landmarker = try HandLandmarker(options: options)

        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let blank = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        guard let image = try? MPImage(uiImage: blank) else { throw ProbeError.imageCreationFailed }
        let result = try landmarker.detect(image: image)
        let ms = Date().timeIntervalSince(start) * 1000
        return Result(handsDetected: result.landmarks.count, milliseconds: ms)
    }
}
