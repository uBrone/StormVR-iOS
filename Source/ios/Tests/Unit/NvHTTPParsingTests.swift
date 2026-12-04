import StormStreaming
import XCTest

/// Formato real das respostas do Sunshine/Apollo (nvhttp.cpp) e semântica do NvHTTP.java.
enum SampleXML {
    static let serverInfoApollo = """
    <?xml version="1.0" encoding="utf-8"?>
    <root status_code="200"><hostname>PC-SALA</hostname><appversion>7.1.431.-1</appversion><GfeVersion>3.23.0.74</GfeVersion>\
    <uniqueid>0123456789ABCDEF</uniqueid><HttpsPort>47984</HttpsPort><ExternalPort>47989</ExternalPort><mac>00:11:22:33:44:55</mac>\
    <Permission>1835263</Permission><VirtualDisplayCapable>true</VirtualDisplayCapable><VirtualDisplayDriverReady>true</VirtualDisplayDriverReady>\
    <LocalIP>192.168.0.10</LocalIP><ServerCodecModeSupport>3843</ServerCodecModeSupport><ServerCommand>Desligar</ServerCommand>\
    <ServerCommand>Reiniciar &amp; voltar</ServerCommand><PairStatus>1</PairStatus><currentgame>881448767</currentgame>\
    <currentgameuuid>D0C0B0A0</currentgameuuid><state>SUNSHINE_SERVER_BUSY</state></root>
    """

    static let appList = """
    <?xml version="1.0" encoding="utf-8"?>
    <root status_code="200"><App><IsHdrSupported>0</IsHdrSupported><AppTitle>Desktop</AppTitle><UUID>A1</UUID><ID>881448767</ID></App>\
    <App><IsHdrSupported>1</IsHdrSupported><AppTitle>Steam Big Picture</AppTitle><UUID>B2</UUID><ID>1093255277</ID></App>\
    <App><AppTitle>Sem ID</AppTitle></App><App><AppTitle>ID inválido</AppTitle><ID>abc</ID></App></root>
    """
}

final class NvXMLTests: XCTestCase {
    func testServerInfoFieldsLikeNvHTTP() throws {
        let s = try ServerInfo(xml: SampleXML.serverInfoApollo)
        XCTAssertEqual(s.hostname, "PC-SALA")
        XCTAssertEqual(s.uniqueId, "0123456789ABCDEF")
        XCTAssertEqual(s.httpsPort, 47984)
        XCTAssertEqual(try s.versionQuad(), [7, 1, 431, -1])
        XCTAssertEqual(try s.majorVersion(), 7)
        XCTAssertTrue(s.pairStatus)
        XCTAssertEqual(s.currentGame, 881448767)                 // só conta com state *_SERVER_BUSY
        XCTAssertEqual(s.permission, 1835263)
        XCTAssertTrue(s.virtualDisplayCapable); XCTAssertTrue(s.virtualDisplayDriverReady)
        XCTAssertTrue(s.looksLikeApollo); XCTAssertFalse(s.isNvidiaServer)
        XCTAssertEqual(s.serverCommands, ["Desligar", "Reiniciar & voltar"])
        XCTAssertEqual(s.serverCodecModeSupport, 3843)
    }

    func testCurrentGameIgnoredWhenServerFree() throws {
        let x = SampleXML.serverInfoApollo.replacingOccurrences(of: "SUNSHINE_SERVER_BUSY", with: "SUNSHINE_SERVER_FREE")
        XCTAssertEqual(try ServerInfo(xml: x).currentGame, 0)
    }

    func testEmptyHostnameBecomesUnknownAndMissingHttpsPortUsesDefault() throws {
        let x = "<root status_code=\"200\"><hostname></hostname><appversion>7.1.1.0</appversion><uniqueid>U</uniqueid><PairStatus>0</PairStatus><state>X</state></root>"
        let s = try ServerInfo(xml: x)
        XCTAssertEqual(s.hostname, "UNKNOWN")
        XCTAssertEqual(s.httpsPort, 47984)
        XCTAssertFalse(s.pairStatus)
    }

    func testStatusCodeErrors() {
        XCTAssertThrowsError(try NvXML("<root status_code=\"401\" status_message=\"The client is not authorized. Certificate verification failed.\"/>")) {
            XCTAssertEqual($0 as? NvHTTPError, .hostResponse(code: 401, message: "The client is not authorized. Certificate verification failed."))
        }
        // 0xFFFFFFFF do GFE: Long.parseLong + cast para int = -1; com "Invalid" vira 418.
        XCTAssertThrowsError(try NvXML("<root status_code=\"4294967295\" status_message=\"Invalid\"/>")) {
            XCTAssertEqual($0 as? NvHTTPError, .hostResponse(code: 418, message: "Missing audio capture device. Reinstall GeForce Experience."))
        }
        XCTAssertThrowsError(try NvXML("<root><x>1</x></root>"))                        // sem status_code
        XCTAssertThrowsError(try NvXML("<root status_code=\"200\"><x>1</x>"))           // XML quebrado
    }

    func testMissingMandatoryFields() {
        XCTAssertThrowsError(try ServerInfo(xml: "<root status_code=\"200\"><hostname>a</hostname></root>")) {
            XCTAssertEqual($0 as? NvHTTPError, .missingField("uniqueid"))
        }
    }

    func testAppListKeepsOnlyInitializedApps() throws {
        let apps = try NvXML.appList(Data(SampleXML.appList.utf8))
        XCTAssertEqual(apps.map(\.appName), ["Desktop", "Steam Big Picture"])
        XCTAssertEqual(apps.map(\.appId), [881448767, 1093255277])
        XCTAssertEqual(apps.map(\.appUUID), ["A1", "B2"])
        XCTAssertEqual(apps.map(\.hdrSupported), [false, true])
    }

    func testAppListRequiresTerminatedRoot() {
        XCTAssertThrowsError(try NvXML.appList(Data("<root status_code=\"200\"><App><ID>1</ID></App>".utf8)))
        XCTAssertThrowsError(try NvXML.appList(Data("<root status_code=\"503\" status_message=\"x\"></root>".utf8))) {
            XCTAssertEqual($0 as? NvHTTPError, .hostResponse(code: 503, message: "x"))
        }
    }

    func testInvalidVersionQuad() throws {
        let x = "<root status_code=\"200\"><appversion>7.1</appversion><uniqueid>U</uniqueid><PairStatus>0</PairStatus><state>X</state></root>"
        XCTAssertThrowsError(try ServerInfo(xml: x).majorVersion())
    }
}

final class HTTPWireTests: XCTestCase {
    func testTargetMatchesNvHTTPOrderAndEncoding() {
        let u = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
        XCTAssertEqual(HTTPWire.target(path: "serverinfo", query: nil, deviceName: "iPhone12,8", uniqueId: "0123456789abcdef", uuid: u),
                       "/serverinfo?devicename=iPhone12%2C8&uniqueid=0123456789abcdef&uuid=e621e1f8-c36c-495a-93fc-0c247a3e6e5f")
        XCTAssertEqual(HTTPWire.target(path: "pair", query: "updateState=1&phrase=pairchallenge", deviceName: "x", uniqueId: "u", uuid: u),
                       "/pair?updateState=1&phrase=pairchallenge&devicename=x&uniqueid=u&uuid=e621e1f8-c36c-495a-93fc-0c247a3e6e5f")
    }

    func testRequestHasNoCompressionAndClosesConnection() {
        let r = String(decoding: HTTPWire.request(target: "/serverinfo?x=1", host: "192.168.0.10", port: 47989), as: UTF8.self)
        XCTAssertTrue(r.hasPrefix("GET /serverinfo?x=1 HTTP/1.1\r\nHost: 192.168.0.10:47989\r\n"))
        XCTAssertTrue(r.contains("Connection: close\r\n"))
        XCTAssertFalse(r.lowercased().contains("accept-encoding"))
        XCTAssertTrue(r.hasSuffix("\r\n\r\n"))
    }

    func testContentLengthBody() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Type: text/xml\r\n\r\nhelloEXTRA".utf8)
        let r = try XCTUnwrap(try HTTPWire.parse(raw, connectionClosed: false))
        XCTAssertEqual(r.status, 200); XCTAssertEqual(r.body, Data("hello".utf8)); XCTAssertEqual(r.headers["content-type"], "text/xml")
        XCTAssertNil(try HTTPWire.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nabc".utf8), connectionClosed: false))
        XCTAssertThrowsError(try HTTPWire.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nabc".utf8), connectionClosed: true))
    }

    func testChunkedBody() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n6;ext=1\r\npedia \r\n0\r\n\r\n".utf8)
        XCTAssertEqual(try HTTPWire.parse(raw, connectionClosed: false)?.body, Data("Wikipedia ".utf8))
        XCTAssertNil(try HTTPWire.parse(Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWi".utf8), connectionClosed: false))
    }

    func testBodyUntilCloseAndErrors() throws {
        XCTAssertNil(try HTTPWire.parse(Data("HTTP/1.1 200 OK\r\n\r\nparcial".utf8), connectionClosed: false))
        XCTAssertEqual(try HTTPWire.parse(Data("HTTP/1.1 200 OK\r\n\r\ntudo".utf8), connectionClosed: true)?.body, Data("tudo".utf8))
        XCTAssertEqual(try HTTPWire.parse(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8), connectionClosed: false)?.status, 404)
        XCTAssertThrowsError(try HTTPWire.parse(Data("lixo\r\n\r\n".utf8), connectionClosed: true))
        XCTAssertThrowsError(try HTTPWire.parse(Data(), connectionClosed: true))
    }
}

final class LaunchParametersTests: XCTestCase {
    /// Mesma string que NvHTTP.launchApp montaria para o StormVR (1920x1080x60, SOPS, estéreo, sem HDR, gamepad 0).
    func testQueryMatchesAndroidOrder() {
        let p = LaunchParameters(appId: 881448767, appUUID: "A1", width: 1920, height: 1080, fps: 60,
                                 riKey: Array(0..<16), riKeyId: -5, localAudio: true, coreQuery: "&corever=1")
        XCTAssertEqual(p.query(nvidiaServer: false),
                       "appid=881448767&appuuid=A1&mode=1920x1080x60&scaleFactor=100&additionalStates=1&sops=1"
                       + "&rikey=000102030405060708090A0B0C0D0E0F&rikeyid=-5&virtualDisplay=0&localAudioPlayMode=1"
                       + "&surroundAudioInfo=196610&remoteControllersBitmap=0&gcmap=0&gcpersist=1&corever=1")
    }

    func testNvidiaRulesAndFractionalFps() {
        var p = LaunchParameters(appId: 1, appUUID: nil, width: 2560, height: 1440, fps: 90, riKey: Array(repeating: 0, count: 16),
                                 riKeyId: 1, localAudio: false, coreQuery: "")
        XCTAssertTrue(p.query(nvidiaServer: true).contains("&mode=2560x1440x0&"))       // > 60 FPS no GFE vira 0
        XCTAssertTrue(p.query(nvidiaServer: true).contains("&sops=0&"))                // resolução fora da lista no GFE
        XCTAssertTrue(p.query(nvidiaServer: false).contains("&mode=2560x1440x90&"))
        XCTAssertFalse(p.query(nvidiaServer: false).contains("appuuid"))
        p.fps = 59.94
        XCTAssertTrue(p.query(nvidiaServer: false).contains("x59940&"))
    }

    func testLaunchResultParsing() throws {
        let ok = try LaunchResult(verb: .launch, xml: "<root status_code=\"200\"><sessionUrl0>rtsp://192.168.0.10:48010</sessionUrl0><gamesession>1</gamesession></root>")
        XCTAssertTrue(ok.accepted); XCTAssertEqual(ok.rtspSessionURL, "rtsp://192.168.0.10:48010")
        XCTAssertFalse(try LaunchResult(verb: .resume, xml: "<root status_code=\"200\"><resume>0</resume></root>").accepted)
        XCTAssertThrowsError(try LaunchResult(verb: .launch, xml: "<root status_code=\"200\"><resume>1</resume></root>"))
    }
}
