import StormTracking
import XCTest

/// Modelo embutido + MediaPipe Tasks Vision funcionando (no simulador do CI).
final class MediaPipeIntegrationTests: XCTestCase {
    private var bundle: Bundle { Bundle(for: Self.self) }

    func testModelIsBundledWithExpectedHash() {
        XCTAssertEqual(HandModel.verify(in: bundle), .ok(size: HandModel.expectedSize))
    }

    func testHandLandmarkerLoadsModelAndRunsInference() throws {
        let result = try HandLandmarkerProbe.run(bundle: bundle)
        XCTAssertEqual(result.handsDetected, 0, "imagem preta não deveria ter mãos")
    }
}
