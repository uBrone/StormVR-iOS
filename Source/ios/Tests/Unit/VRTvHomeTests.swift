@testable import StormRender
@testable import StormStreaming
import CoreVideo
import XCTest

/// Fase 8: Home da telona (`TvHome` do TvApps.kt). Esperados pelas medidas do original: display de 1600 × 900,
/// `unit` = 900, peça de 0,30 · unit = 270 px com margem de 1/8 da peça de cada lado.
final class VRTvHomeTests: XCTestCase {
    func testTilesInTheOriginalOrderAndSize() {
        XCTAssertEqual(VRTvHome.tiles.map { $0.app }, [.browser, .moonlight, .saber, .apps])
        XCTAssertEqual(VRTvHome.tiles.map { $0.name }, ["Navegador", "Moonlight", "StormSaber", "Apps"])
        let r = (0..<4).map(VRTvHome.tileRect)
        for x in r { XCTAssertEqual(x.width, 270); XCTAssertEqual(x.height, 270) }
        // fileira centrada: 4 × (270 + 2 · 33) = 1344 px → começa em 128 + 33
        XCTAssertEqual(r[0].minX, 161)
        XCTAssertEqual(r[1].minX - r[0].maxX, 66)
        XCTAssertEqual(r[3].maxX + 33, 1600 - 128)
        // a fileira fica abaixo do centro (título e subtítulo acima dela) e dentro da tela
        XCTAssertGreaterThan(r[0].midY, 450)
        XCTAssertLessThan(r[0].maxY, 900)
    }

    func testTileAtPoint() {
        for (i, t) in VRTvHome.tiles.enumerated() {
            let c = VRTvHome.tileRect(i)
            XCTAssertEqual(VRTvHome.tileAt(u: Float(c.midX / 1600), v: Float(c.midY / 900)), t.app)
        }
        XCTAssertNil(VRTvHome.tileAt(u: 0.5, v: 0.05))                          // título
        XCTAssertNil(VRTvHome.tileAt(u: 0.02, v: 0.7))                          // fora das peças
    }

    func testRendersAFullTelonaFrame() throws {
        let pb = try XCTUnwrap(VRTvHome.render(NV12Converter(width: VRTvHome.w, height: VRTvHome.h)))
        XCTAssertEqual(CVPixelBufferGetWidth(pb), 1600)
        XCTAssertEqual(CVPixelBufferGetHeight(pb), 900)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(pb), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        // fundo escuro (degradê roxo): luma perto do preto de vídeo no canto de cima à esquerda
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        XCTAssertLessThan(y[0], 40)
    }

    func testNV12ConverterKeepsTheImageUpright() throws {
        let conv = NV12Converter(width: 64, height: 32)
        // metade de cima branca, de baixo preta, no sistema "y para baixo" do render
        let pb = try XCTUnwrap(conv.render { c in
            c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 16, width: 64, height: 16))
        })
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        XCTAssertGreaterThan(y[2 * row + 5], 200)                               // em cima: branco (235)
        XCTAssertLessThan(y[30 * row + 5], 30)                                  // embaixo: preto (16)
    }

    /// Opções da TV da Sala (`MoonlightStore.java`): app "Desktop" e perguntar = sim por padrão; primeiro PC pareado.
    func testTvOptionsDefaultsAndFirstPairedHost() throws {
        let suite = "tvhome.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let s = MoonlightStore(defaults: d, secrets: InMemorySecretStore())
        XCTAssertEqual(s.tvApp, "Desktop")
        XCTAssertTrue(s.askApp)
        s.tvApp = "Steam Big Picture"; s.askApp = false
        XCTAssertEqual(s.tvApp, "Steam Big Picture")
        XCTAssertFalse(s.askApp)
        XCTAssertNil(s.firstPairedHost())
        XCTAssertTrue(s.addHost("192.168.0.10"))
        XCTAssertTrue(s.addHost("192.168.0.20"))
        try s.saveCert("192.168.0.20", der: [1, 2, 3])
        XCTAssertEqual(s.firstPairedHost(), "192.168.0.20")
        XCTAssertEqual(s.pairedHosts(), ["192.168.0.20"])
        try s.saveCert("192.168.0.10", der: [4, 5, 6])
        XCTAssertEqual(s.pairedHosts(), ["192.168.0.10", "192.168.0.20"])   // ordem da lista
    }
}
