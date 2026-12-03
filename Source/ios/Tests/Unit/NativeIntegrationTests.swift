import StormNative
import StormStreaming
import XCTest

/// Integração nativa mínima: as bibliotecas compiladas para iOS arm64 estão ligadas e
/// respondem com os valores das versões fixadas em ThirdParty/versions.env.
final class NativeIntegrationTests: XCTestCase {
    /// Valor de Connection.c:540 do moonlight-common-c do StormVR (fork Apollo).
    func testMoonlightCommonCIsLinked() {
        XCTAssertEqual(NativeLibraries.moonlightLaunchQuery, "&corever=1")
    }

    func testOpusVersion() {
        XCTAssertTrue(NativeLibraries.opusVersion.hasPrefix("libopus 1.5.2"), NativeLibraries.opusVersion)
    }

    func testOpenSSLVersion() {
        XCTAssertTrue(NativeLibraries.openSSLVersion.hasPrefix("OpenSSL 3.5.10"), NativeLibraries.openSSLVersion)
    }

    /// Tamanhos e constantes do pc_driver/common/protocol.h ORIGINAL compilado para iOS.
    func testProtocolLayoutMatchesDriver() {
        let p = NativeLibraries.protocolInfo
        XCTAssertEqual(p.controller, 42)
        XCTAssertEqual(p.controllerQ, 46)
        XCTAssertEqual(p.controllerP, 54)
        XCTAssertEqual(p.command, 8)
        XCTAssertEqual(p.head, 60)
        XCTAssertEqual(p.handSide, 32)
        XCTAssertEqual(p.hand, 92)
        XCTAssertEqual(p.ble, 14)
        XCTAssertEqual(p.bleQ, 18)
        XCTAssertEqual(p.headMagic, 0x3148_5453)   // "STH1"
        XCTAssertEqual(p.handMagic, 0x3148_424B)   // "KBH1"
        XCTAssertEqual(p.headPort, 5556)
        XCTAssertEqual(p.handPort, 5557)
    }
}
