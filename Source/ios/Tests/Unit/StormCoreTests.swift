import StormCore
import XCTest

final class AppInfoTests: XCTestCase {
    func testReadsValuesAndTreatsUnexpandedVariablesAsUnknown() {
        let info = AppInfo(dictionary: [
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "42",
            "StormVRGitCommit": "0123456789abcdef0123",
            "StormVRBuildDate": "$(STORMVR_BUILD_DATE)",
            "StormVRBuildKind": "   ",
        ])
        XCTAssertEqual(info.version, "0.1.0")
        XCTAssertEqual(info.build, "42")
        XCTAssertEqual(info.shortCommit, "0123456789ab")
        XCTAssertEqual(info.buildDate, AppInfo.unknown)
        XCTAssertEqual(info.buildKind, AppInfo.unknown)
        XCTAssertEqual(info.sourceURL, AppInfo.unknown)
    }
}

final class StormSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "stormvr.tests.\(UUID().uuidString)"

    override func setUp() { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    /// Mesmos padrões do Android (Prefs.kt): host "", port 5556, sixdof false.
    func testDefaultsMatchAndroid() {
        let s = StormSettings(defaults: defaults)
        XCTAssertEqual(s.host, "")
        XCTAssertEqual(s.port, 5556)
        XCTAssertFalse(s.sixDof)
        XCTAssertEqual(StormSettings.suiteName, "stormvr")
    }

    func testPersistsWithAndroidKeys() {
        let s = StormSettings(defaults: defaults)
        s.host = "  192.168.0.10 "
        s.port = 6000
        s.sixDof = true
        XCTAssertEqual(defaults.string(forKey: "host"), "192.168.0.10")
        XCTAssertEqual(defaults.integer(forKey: "port"), 6000)
        XCTAssertTrue(defaults.bool(forKey: "sixdof"))
    }
}

final class FeatureCatalogTests: XCTestCase {
    func testIdsAreUnique() {
        let ids = FeatureCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    /// Fase 4: rastreamento 3DoF, diagnóstico do PCLink e apoio completos; Moonlight (sem streaming) e 6DoF (cabeça e mãos, sem o Moonlight na tela)
    /// são PARCIAIS. Sala VR, saber, controles etc. continuam indisponíveis (regra: não simular funcionamento).
    func testOnlyPortedFeaturesAreAvailable() {
        let available = FeatureCatalog.all.filter { $0.availability.isAvailable }.map(\.id)
        XCTAssertEqual(available, ["F-PC-01", "F-PC-DIAG", "F-UI-05"])
        let partial = FeatureCatalog.all.filter { $0.availability.isUsable && !$0.availability.isAvailable }
        XCTAssertEqual(partial.map(\.id), ["F-ML-01", "F-PC-03"])
        XCTAssertEqual(partial.first?.availability, .partial(ready: "PCs, pareamento por PIN e lista de apps", remainingPhase: 6))
        XCTAssertEqual(FeatureCatalog.headTracking6DoF.availability, .partial(ready: "cabeça e mãos (ARKit + MediaPipe); falta o Moonlight na tela", remainingPhase: 6))
    }

    /// Mesmos atalhos e na mesma ordem da tela inicial do Android (MainActivity.kt:96-104).
    func testHomeTilesMatchAndroid() {
        XCTAssertEqual(FeatureCatalog.homeTiles.map(\.title),
                       ["Sala VR", "StormSaber", "Modo controle", "Moonlight", "Aplicativos", "Gamepad"])
    }

    func testSupportLinksMatchAndroid() {
        XCTAssertEqual(SupportLinks.livePix.absoluteString, "https://livepix.gg/oluke")
        XCTAssertEqual(SupportLinks.youtube.absoluteString, "https://www.youtube.com/@OLUKE.F")
    }
}
