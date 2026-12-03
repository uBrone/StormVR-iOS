import CryptoKit
import Foundation
import StormCore

/// Modelo `hand_landmarker.task` do MediaPipe embutido no app.
/// É o mesmo arquivo que o Android baixa (HandTracker.kt:84, float16/1); o hash é
/// fixado em ThirdParty/versions.env e conferido no build, no CI e aqui.
public enum HandModel {
    public static let resourceName = "hand_landmarker"
    public static let resourceExtension = "task"
    public static let expectedSHA256 = "fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1"
    public static let expectedSize = 7_819_105

    /// Caminho do modelo dentro do bundle, ou nil se ele não foi embutido.
    public static func url(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: resourceName, withExtension: resourceExtension)
    }

    public enum Status: Equatable {
        case missing
        case wrongSize(Int)
        case wrongHash(String)
        case ok(size: Int)
    }

    /// Confere presença, tamanho e SHA-256 do modelo (lê o arquivo inteiro: ~7,8 MB).
    public static func verify(in bundle: Bundle = .main) -> Status {
        guard let url = url(in: bundle), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .missing
        }
        guard data.count == expectedSize else { return .wrongSize(data.count) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSHA256 else { return .wrongHash(digest) }
        return .ok(size: data.count)
    }
}
