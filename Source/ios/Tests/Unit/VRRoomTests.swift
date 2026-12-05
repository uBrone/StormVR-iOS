import StormCore
@testable import StormRender
@testable import StormStreaming
@testable import StormTracking
import XCTest
import simd

/// Fase 8: interação da Sala VR (porte de VrRoomActivity), painéis, entrada da telona e extras do 3DoF.
/// Esperados pela geometria e pelas regras do original, não pela saída da implementação.

private final class RoomSink: VRRoomSink {
    var calls: [String] = []
    var downs: [(Int, Float, Float)] = []
    func pointerDown(_ k: Int, u: Float, v: Float) { calls.append("down \(k)"); downs.append((k, u, v)) }
    func pointerMove(_ k: Int, u: Float, v: Float) { calls.append("move \(k)") }
    func pointerUp(_ k: Int, u: Float, v: Float) { calls.append("up \(k)") }
    func hover(u: Float, v: Float) { calls.append("hover") }
    func scroll(up: Bool) { calls.append("scroll \(up)") }
    func typeText(_ s: String) { calls.append("text \(s)") }
    func virtualKey(_ vk: Int) { calls.append("vk \(vk)") }
    func toolbar(_ b: VRToolbarLayout.Button) { calls.append("tb \(b.rawValue)") }
    func gripRight(_ k: Int, pressed: Bool, u: Float, v: Float) { calls.append("grip \(k) \(pressed)") }
}

final class VRRoomControllerTests: XCTestCase {
    private var room: VRRoomController!
    private var sink: RoomSink!
    private var now = 0.0

    override func setUp() {
        room = VRRoomController()
        room.screen.curved = false                 // tela plana a 2,5 m: contas simples
        sink = RoomSink()
        room.sink = sink
        now = 0
    }

    /// Mão com o meio da pinça em `p` (pontas do polegar = indicador = p) e o indicador em `tip`.
    private func hand(_ p: SIMD3<Float>, pinch: Bool = false, closing: Bool = false, tip: SIMD3<Float>? = nil, handState: Int = 3) -> VRRoomInput {
        var pts = [Float](repeating: 0, count: 63)
        pts[12] = p.x; pts[13] = p.y; pts[14] = p.z
        let t = tip ?? p
        pts[24] = t.x; pts[25] = t.y; pts[26] = t.z
        if tip != nil { pts[12] = 2 * p.x - t.x; pts[13] = 2 * p.y - t.y; pts[14] = 2 * p.z - t.z }   // meio da pinça continua em p
        var i = VRRoomInput()
        i.handsOn = true; i.handState = handState
        i.handValid = [true, false]; i.handPinch = [pinch, false]; i.handClosing = [closing, false]; i.handRatio = [pinch ? 0.3 : 1, 1]
        i.handPts = [pts, []]
        return i
    }

    /// Ponto a 0,5 m do olho na direção de um ponto da tela (s, z).
    private func toward(_ s: Float, _ z: Float, dist: Float = 0.5) -> SIMD3<Float> {
        simd_normalize(room.screen.point(s: s, z: z)) * dist
    }

    private func frames(_ inp: VRRoomInput, _ n: Int = 6, step: Double = 0.05) {
        for _ in 0..<n { var i = inp; i.now = now; i.dt = Float(step); room.update(i); now += step }
    }

    func testPinchOnTheScreenClicksWhereItAims() {
        frames(hand(toward(0, 0.5)))
        XCTAssertEqual(room.lasers[0].hover, .win)
        XCTAssertTrue(sink.calls.contains("hover"))
        frames(hand(toward(0, 0.5), pinch: true), 1)
        XCTAssertEqual(sink.downs.count, 1)
        XCTAssertEqual(sink.downs[0].1, 0.5, accuracy: 0.002)            // centro da tela = meio da imagem
        XCTAssertEqual(sink.downs[0].2, 0.5, accuracy: 0.002)
        frames(hand(toward(0, 0.5)), 1)
        XCTAssertEqual(sink.calls.last, "up 0")
    }

    func testClosingPinchFreezesTheCursor() {
        frames(hand(toward(0, 0.5)))
        let ax = room.lasers[0].ax
        // a pinça a caminho puxa a mão para o lado, mas o cursor fica onde estava
        frames(hand(toward(0.8, 0.5), closing: true))
        XCTAssertEqual(room.lasers[0].ax, ax, accuracy: 1e-5)
    }

    func testTremorWhilePinchedDoesNotDragButARealMoveDoes() {
        frames(hand(toward(0, 0.5)))
        frames(hand(toward(0, 0.5), pinch: true), 1)
        // tremor de 1 cm na tela (a tolerância padrão é ~4,3 cm a 3,6 m de largura): nada de arrasto
        frames(hand(toward(0.01, 0.5), pinch: true), 10)
        XCTAssertFalse(sink.calls.contains("move 0"))
        // movimento real de 50 cm depois do congelamento do clique: arrasta
        frames(hand(toward(0.5, 0.5), pinch: true), 10)
        XCTAssertTrue(sink.calls.contains("move 0"))
    }

    func testCornerHandleResizesTheScreen() {
        let w0 = room.screen.width
        let cs = room.screen.cornerS(1), cz = room.screen.cornerZ(1)          // canto superior direito
        frames(hand(toward(cs, cz)))
        XCTAssertEqual(room.lasers[0].hover, .corner)
        frames(hand(toward(cs, cz), pinch: true), 1)
        for k in 1...12 { frames(hand(toward(cs + 0.05 * Float(k), cz), pinch: true), 1) }   // puxa o canto 60 cm para fora
        frames(hand(toward(cs + 0.6, cz), pinch: true), 6)
        XCTAssertGreaterThan(room.screen.width, w0 + 0.6)                     // a tela cresce o dobro (os dois lados)
        XCTAssertLessThanOrEqual(room.screen.width, 7.5)
    }

    func testPinchingAKeyTypesIt() {
        room.kbVisible = true
        frames(hand(toward(0, 0.5)), 1)                    // posiciona o teclado (perto das mãos)
        let kb = room.keyboard
        let idx = kb.keys.firstIndex { $0.lower == "a" }!
        let r = kb.keys[idx].rect
        let u = Float(r.midX / VRKeyboardLayout.width), v = Float(r.midY / VRKeyboardLayout.height)
        let g = room.kbGeom, rot = room.kbRot
        let p = SIMD3(g.cx, g.cy, g.cz) + rot.columns.0 * (u - 0.5) * g.w + rot.columns.2 * (0.5 - v) * g.h
        let pinch = simd_normalize(p) * 0.35                                  // a pinça entre o olho e a tecla
        frames(hand(pinch))
        XCTAssertEqual(room.lasers[0].hover, .keyboard)
        XCTAssertEqual(room.lasers[0].hoverIdx, idx)
        frames(hand(pinch, pinch: true), 1)
        XCTAssertTrue(sink.calls.contains("text a"))
    }

    func testIndexTipPokingTheKeyboardTypes() {
        room.kbVisible = true
        frames(hand(SIMD3(0, 0.3, -0.3)), 1)
        let kb = room.keyboard, g = room.kbGeom
        let idx = kb.keys.firstIndex { $0.lower == "q" }!
        let r = kb.keys[idx].rect
        let u = Float(r.midX / VRKeyboardLayout.width), v = Float(r.midY / VRKeyboardLayout.height)
        let x = g.cx - g.w / 2 + u * g.w, z = g.cz + g.h / 2 - v * g.h
        // o indicador chega pela frente (5 cm) e afunda no plano do teclado
        frames(hand(SIMD3(0, 0.3, -0.3), tip: SIMD3(x, g.cy - 0.05, z)), 1)
        XCTAssertFalse(sink.calls.contains("text q"))
        frames(hand(SIMD3(0, 0.3, -0.3), tip: SIMD3(x, g.cy - 0.0, z)), 1)
        XCTAssertEqual(sink.calls.filter { $0 == "text q" }.count, 1)
        // parado dentro do plano: não repete
        frames(hand(SIMD3(0, 0.3, -0.3), tip: SIMD3(x, g.cy - 0.0, z)), 3)
        XCTAssertEqual(sink.calls.filter { $0 == "text q" }.count, 1)
    }

    func testDwellOnTheKeyboardButtonOpensTheKeyboardAfter1200ms() {
        room.dwell = true
        let tb = room.screen.tb
        var i = VRRoomInput()
        i.gaze = simd_normalize(room.screen.point(s: tb.cx, z: tb.cz))      // olhando o meio da barra = botão Teclado
        frames(i, 20, step: 0.05)                                            // 1,0 s
        XCTAssertFalse(room.kbVisible)
        frames(i, 6, step: 0.05)                                             // passou de 1,2 s
        XCTAssertTrue(room.kbVisible)
    }

    func testToolbarButtonsGoToTheApp() {
        room.toolbarAction(.center, now: 0)
        room.toolbarAction(.menu, now: 0)
        XCTAssertTrue(room.menuOpen)
        room.toolbarAction(.hide, now: 0)
        XCTAssertTrue(room.screenHidden)
        XCTAssertEqual(sink.calls, ["tb \(VRToolbarLayout.Button.center.rawValue)"])
    }

    /// Controle direito apontado para o meio de um botão da barra (menu aberto).
    private func aimAtToolbar(_ b: VRToolbarLayout.Button, du: CGFloat = 0) -> VRRoomInput {
        room.setMenu(true)
        let r = room.toolbarLayout.rects[b.rawValue], tb = room.screen.tb
        let u = Float((r.midX + du) / VRToolbarLayout.width), v = Float(r.midY / VRToolbarLayout.height)
        let s = tb.cx - tb.w / 2 + u * tb.w, z = tb.cz + tb.h / 2 - v * tb.h
        var i = VRRoomInput()
        i.ctlActive = [false, true]
        i.ctlDir = [SIMD3(0, 1, 0), simd_normalize(room.screen.point(s: s, z: z) - SIMD3(0.22, 0.40, -0.35))]
        return i
    }

    /// P8-T1: liga/desliga (Mãos, 6DoF, Sair…) só dispara segurando 0,6 s; um toque rápido não faz nada.
    func testToggleButtonsNeedHold() {
        var i = aimAtToolbar(.hands)
        frames(i, 2)
        XCTAssertEqual(room.lasers[1].hover, .toolbar)
        XCTAssertEqual(room.lasers[1].hoverIdx, VRToolbarLayout.Button.hands.rawValue)
        let tb = "tb \(VRToolbarLayout.Button.hands.rawValue)"
        i.ctlButtons = [0, VRRoomController.btnTrigger]
        frames(i, 3)                                                       // 0,15 s
        i.ctlButtons = [0, 0]
        frames(i, 2)
        XCTAssertFalse(sink.calls.contains(tb))
        i.ctlButtons = [0, VRRoomController.btnTrigger]
        frames(i, 8)                                                       // 0,40 s: ainda não
        XCTAssertFalse(sink.calls.contains(tb))
        XCTAssertGreaterThan(room.tbHold.progress, 0.5)
        frames(i, 6)                                                       // passou de 0,6 s
        XCTAssertEqual(sink.calls.filter { $0 == tb }.count, 1)
        XCTAssertEqual(room.tbHold.button, -1)
        frames(i, 20)                                                      // segurando mais: não repete
        XCTAssertEqual(sink.calls.filter { $0 == tb }.count, 1)
    }

    /// Botões comuns (Centrar) continuam disparando no toque.
    func testPlainButtonsFireOnPress() {
        var i = aimAtToolbar(.center)
        frames(i, 2)
        i.ctlButtons = [0, VRRoomController.btnTrigger]
        frames(i, 1)
        XCTAssertEqual(sink.calls.filter { $0 != "hover" }, ["tb \(VRToolbarLayout.Button.center.rawValue)"])
    }

    /// P8-T1: o botão sob a mira não troca pelo vizinho numa tremida pequena além da borda.
    func testToolbarHoverIsSticky() {
        let lay = room.toolbarLayout
        var l2 = lay; l2.layout(menuOpen: true)
        let r = l2.rects[VRToolbarLayout.Button.center.rawValue]
        let edge = Float((r.minX - 6) / VRToolbarLayout.width), v = Float(r.midY / VRToolbarLayout.height)   // 6 px fora, no vão/vizinho
        XCTAssertNotEqual(l2.at(u: edge, v: v), .center)
        XCTAssertEqual(l2.at(u: edge, v: v, sticky: .center), .center)
        let far = Float((r.minX - 80) / VRToolbarLayout.width)
        XCTAssertNotEqual(l2.at(u: far, v: v, sticky: .center), .center)
    }

    func testKeyboardKeysSendTextAndWindowsKeys() {
        let kb = room.keyboard
        room.pressKey(kb.keys.firstIndex { $0.kind == .shift }!, now: 0)
        room.pressKey(kb.keys.firstIndex { $0.lower == "ç" }!, now: 0)
        room.pressKey(kb.keys.firstIndex { $0.lower == "ç" }!, now: 0)           // o Shift vale para uma tecla só
        room.pressKey(kb.keys.firstIndex { $0.kind == .enter }!, now: 0)
        room.pressKey(kb.keys.firstIndex { $0.lower == "F5" }!, now: 0)
        room.pressKey(kb.keys.firstIndex { $0.kind == .backspace }!, now: 0)
        XCTAssertEqual(sink.calls, ["text Ç", "text ç", "vk 13", "vk 116", "vk 8"])
    }

    /// Controle ESP32/celular como laser (`updateHubControllers`): nasce ao lado da cabeça, gatilho clica,
    /// grip = botão direito sobre a janela, analógico rola, A pela tabela do gamepad.
    func testControllerLaserClicksGripsAndScrolls() {
        var i = VRRoomInput()
        let o = SIMD3<Float>(0.22, 0.40, -0.35)
        i.ctlActive = [false, true]
        i.ctlDir = [SIMD3(0, 1, 0), simd_normalize(room.screen.point(s: 0, z: 0.5) - o)]
        frames(i, 3)
        XCTAssertEqual(room.lasers[1].hover, .win)
        XCTAssertFalse(room.gazeOn)                                        // controle direito ativo: sem dwell
        i.ctlButtons = [0, VRRoomController.btnTrigger]
        frames(i, 1)
        XCTAssertEqual(sink.downs.count, 1)
        XCTAssertEqual(sink.downs[0].0, 1)
        XCTAssertEqual(sink.downs[0].1, 0.5, accuracy: 0.01); XCTAssertEqual(sink.downs[0].2, 0.5, accuracy: 0.01)
        i.ctlButtons = [0, VRRoomController.btnGrip]
        frames(i, 1)
        XCTAssertTrue(sink.calls.contains("up 1"))
        XCTAssertTrue(sink.calls.contains("grip 1 true"))
        i.ctlButtons = [0, 0]; i.ctlJoyY = [0, 0.9]
        frames(i, 1)
        XCTAssertTrue(sink.calls.contains("grip 1 false"))
        XCTAssertTrue(sink.calls.contains("scroll true"))
        i.ctlActive = [false, false]
        frames(i, 1)
        XCTAssertEqual(sink.calls.filter { $0.hasPrefix("scroll") }.count, 1)
    }

    func testGamepadShouldersScrollAndThumbTogglesKeyboard() {
        room.padButton(.l1, down: true, first: true, now: 0)
        room.padButton(.r1, down: true, first: true, now: 0)
        room.padButton(.thumb, down: true, first: true, now: 0)
        XCTAssertTrue(room.kbVisible)
        room.padButton(.b, down: true, first: true, now: 0)                  // com o teclado aberto, B fecha
        XCTAssertFalse(room.kbVisible)
        XCTAssertEqual(sink.calls, ["scroll true", "scroll false"])
    }

    func testDpadResizesScreenOrNavigatesKeys() {
        let w = room.screen.width
        room.dpad(dx: 0, dy: -1, dt: 0.1, step: true)                        // cima = maior (1,5 m/s)
        XCTAssertEqual(room.screen.width, w + 0.15, accuracy: 1e-5)
        room.kbVisible = true
        let f = room.kbFocus
        room.dpad(dx: 1, dy: 0, dt: 0.1, step: true)
        XCTAssertEqual(room.kbFocus, f + 1)
    }

    func testWrap180() {
        XCTAssertEqual(VRRoomController.wrap180(190), -170, accuracy: 1e-4)
        XCTAssertEqual(VRRoomController.wrap180(-190), 170, accuracy: 1e-4)
        XCTAssertEqual(VRRoomController.wrap180(45), 45, accuracy: 1e-4)
    }
}

final class VRScreenOrbitTests: XCTestCase {
    func testAzimuthOrbitsTheScreenToTheRight() {
        var s = VRScreen(); s.curved = false; s.az = 90; s.distance = 3
        let c = s.center
        XCTAssertEqual(c.x, 3, accuracy: 1e-5); XCTAssertEqual(c.y, 0, accuracy: 1e-5); XCTAssertEqual(c.z, 0.5, accuracy: 1e-5)
        let h = s.intersect(origin: .zero, direction: simd_normalize(SIMD3(3, 0, 0.5)))!
        XCTAssertEqual(h.x, 0, accuracy: 1e-4); XCTAssertEqual(h.y, 0.5, accuracy: 1e-4)
    }

    func testRotatedScreenRoundTrip() {
        var s = VRScreen(); s.az = -20; s.el = 10; s.yaw = 15; s.pitch = -5; s.roll = 8
        for (a, z) in [(Float(0.4), Float(0.6)), (-1.0, 0.2)] {
            let p = s.point(s: a, z: z)
            let h = s.intersect(origin: .zero, direction: simd_normalize(p))!
            XCTAssertEqual(h.x, a, accuracy: 2e-3); XCTAssertEqual(h.y, z, accuracy: 2e-3)
        }
    }

    func testPanelsBelowTheScreen() {
        let s = VRScreen()
        XCTAssertLessThan(s.tb.cz, s.wz - s.height / 2)
        XCTAssertLessThan(s.bar.cz, s.tb.cz)
        XCTAssertEqual(s.bar.w, s.width * 0.25, accuracy: 1e-6)
    }
}

final class VRPanelLayoutTests: XCTestCase {
    func testKeyboardLayoutMatchesTheOriginal() {
        let kb = VRKeyboardLayout()
        XCTAssertEqual(kb.keys.count, 14 + 11 + 11 + 11 + 11 + 5)
        XCTAssertEqual(kb.keys[kb.defaultFocus].lower, "g")                 // linha "asdf…", 5ª tecla
        let q = kb.keys.firstIndex { $0.lower == "q" }!
        let r = kb.keys[q].rect
        XCTAssertEqual(kb.keyAt(u: Float(r.midX / VRKeyboardLayout.width), v: Float(r.midY / VRKeyboardLayout.height)), q)
        XCTAssertEqual(kb.keys[kb.navigate(from: q, dx: 0, dy: 1)].lower, "a")
        XCTAssertEqual(kb.navigate(from: q, dx: -1, dy: 0), q)               // não sai da linha
        XCTAssertTrue(kb.inBar(u: 0.5, v: 0.97))
        XCTAssertFalse(kb.inBar(u: 0.5, v: 0.5))
        XCTAssertEqual(kb.keys.first { $0.lower == "Win/⌘" }?.vk, 0x5B)
    }

    func testCompactToolbarAndMenu() {
        var t = VRToolbarLayout()
        XCTAssertEqual(t.at(u: 0.5, v: 0.5), .keyboard)
        XCTAssertNil(t.at(u: 0.05, v: 0.5))
        t.layout(menuOpen: true)
        XCTAssertEqual(t.label(.menu), "Fechar")
        XCTAssertFalse(t.rects[VRToolbarLayout.Button.exit.rawValue].isEmpty)
        XCTAssertTrue(t.rects[VRToolbarLayout.Button.reload.rawValue].isEmpty)   // PC na telona: sem os botões do navegador
    }

    /// Navegador na telona: layout do VrUi.layoutToolbar (compacta: Voltar, Início, Home, Teclado, Menu; aberta: navegador à
    /// esquerda, URL no meio, o resto à direita).
    func testBrowserToolbarMatchesTheOriginal() {
        var t = VRToolbarLayout()
        t.browser = true
        t.layout(menuOpen: false)
        let order = VRToolbarLayout.Button.allCases.filter { !t.rects[$0.rawValue].isEmpty }.sorted { t.rects[$0.rawValue].minX < t.rects[$1.rawValue].minX }
        XCTAssertEqual(order, [.back, .home, .tvHome, .keyboard, .menu])
        XCTAssertEqual(t.rects[VRToolbarLayout.Button.back.rawValue].width, 250)
        t.layout(menuOpen: true)
        let r = { (b: VRToolbarLayout.Button) in t.rects[b.rawValue] }
        XCTAssertLessThan(r(.back).maxX, r(.fwd).minX); XCTAssertLessThan(r(.fwd).maxX, r(.reload).minX)
        XCTAssertLessThan(r(.keyboard).maxX, r(.url).minX)
        XCTAssertLessThan(r(.url).maxX, r(.zoomOut).minX)
        XCTAssertEqual(r(.menu).maxX, VRToolbarLayout.width - 12)
        t.urlText = "https://example.com/"
        XCTAssertEqual(t.label(.url), "https://example.com/")
        t.urlText = String(repeating: "a", count: 80)
        XCTAssertEqual(t.label(.url).count, 60)
        XCTAssertEqual(t.at(u: Float((r(.url).midX) / VRToolbarLayout.width), v: 0.5), .url)
    }

    func testBrowserURLNormalization() {
        XCTAssertEqual(BrowserURL.normalize(""), "https://www.google.com")
        XCTAssertEqual(BrowserURL.normalize("  youtube.com "), "https://youtube.com")
        XCTAssertEqual(BrowserURL.normalize("http://a.b/c"), "http://a.b/c")
        XCTAssertEqual(BrowserURL.normalize("previsão do tempo"), "https://www.google.com/search?q=previs%C3%A3o%20do%20tempo")
        XCTAssertEqual(BrowserURL.normalize("steamvr"), "https://www.google.com/search?q=steamvr")
    }
}

private final class InputRecorder: StreamInputSink, StreamKeySink {
    var calls: [String] = []
    var touchResult: Int32 = 0
    func mouseMove(dx: Int16, dy: Int16) { calls.append("move") }
    func mousePosition(x: Int16, y: Int16, width: Int16, height: Int16) { calls.append("pos \(x) \(y)") }
    func mouseButton(down: Bool, button: Int32) { calls.append("\(down ? "down" : "up") \(button)") }
    func scroll(_ amount: Int16) { calls.append("scroll \(amount)") }
    func touch(type: UInt8, id: UInt32, x: Float, y: Float, pressure: Float) -> Int32 { calls.append("touch \(type) \(id)"); return touchResult }
    func key(code: Int16, down: Bool, modifiers: Int32) { calls.append(String(format: "key %04X %@", UInt16(bitPattern: code), down ? "d" : "u")) }
    func text(_ s: String) { calls.append("text \(s)") }
    func controller(buttons: Int32, lt: UInt8, rt: UInt8, lx: Int16, ly: Int16, rx: Int16, ry: Int16) { calls.append("pad \(buttons) \(lt) \(ly)") }
}

final class VRScreenInputTests: XCTestCase {
    func testMouseModeClickAndSmoothedMove() {
        let r = InputRecorder(), s = VRScreenInput(streamWidth: 1920, streamHeight: 1080)
        s.sink = r; s.keys = r
        s.pointerDown(0, u: 0.5, v: 0.5)
        XCTAssertEqual(r.calls, ["pos 960 540", "down 1"])
        r.calls = []
        s.pointerMove(0, u: 0.6, v: 0.5)                    // alvo 192 px à direita: o cursor desliza
        s.step(dt: 0.008)
        let parts = r.calls.last!.split(separator: " ")
        XCTAssertEqual(parts.count, 3)
        let x = Int(parts[1]) ?? 0
        XCTAssertGreaterThan(x, 960); XCTAssertLessThan(x, 1152)
        for _ in 0..<60 { s.step(dt: 0.016) }
        XCTAssertEqual(r.calls.last, "pos 1152 540")
        s.pointerUp(0, u: 0.6, v: 0.5)
        XCTAssertEqual(r.calls.last, "up 1")
    }

    func testOnlyOnePointerOwnsTheMouse() {
        let r = InputRecorder(), s = VRScreenInput(streamWidth: 100, streamHeight: 100)
        s.sink = r
        s.pointerDown(0, u: 0.1, v: 0.1)
        s.pointerDown(1, u: 0.9, v: 0.9)                    // o outro espera
        s.pointerUp(1, u: 0.9, v: 0.9)
        XCTAssertEqual(r.calls.filter { $0.hasPrefix("down") }.count, 1)
        XCTAssertEqual(r.calls.filter { $0.hasPrefix("up") }.count, 0)
    }

    func testTouchModeAndFallbackWhenUnsupported() {
        let r = InputRecorder(), s = VRScreenInput(streamWidth: 100, streamHeight: 100)
        s.sink = r; s.ptrMode = [1, 1]
        var msg: String?
        s.onMessage = { msg = $0 }
        s.pointerDown(1, u: 0.5, v: 0.5); s.pointerMove(1, u: 0.6, v: 0.5); s.pointerUp(1, u: 0.6, v: 0.5)
        XCTAssertEqual(r.calls, ["touch 1 1", "touch 3 1", "touch 2 1"])
        r.calls = []; r.touchResult = StreamMouse.errUnsupported
        s.pointerDown(0, u: 0.5, v: 0.5)
        XCTAssertNotNil(msg)
        XCTAssertEqual(s.modeOf(0), 0)                        // daqui em diante, mouse
    }

    func testVirtualKeyUsesWindowsCodeAndReleaseAllFreesEverything() {
        let r = InputRecorder(), s = VRScreenInput(streamWidth: 100, streamHeight: 100)
        s.sink = r; s.keys = r
        s.vk(0x0D)
        XCTAssertEqual(r.calls, ["key 800D d", "key 800D u"])
        r.calls = []
        s.pointerDown(0, u: 0.5, v: 0.5)
        s.pad(buttons: 0x1000, lt: 1, rt: 0, lx: 0, ly: 1, rx: 0, ry: 0)
        XCTAssertEqual(r.calls.last, "pad 4096 255 -32766")              // y para baixo vira negativo, como no Android
        s.releaseAll()
        XCTAssertTrue(r.calls.contains("up 1"))
        XCTAssertEqual(r.calls.last, "pad 0 0 0")
        s.scroll(up: true)
        XCTAssertEqual(r.calls.last, "scroll 240")
    }
}

final class HeadExtrasTests: XCTestCase {
    func testLeanHasDeadZoneAndReachesTheMaximum() {
        var e = HeadExtras(); e.leanOn = true; e.leanMaxM = 0.2
        func q(_ deg: Float) -> (Float, Float) { (cos(deg * .pi / 360), sin(deg * .pi / 360)) }   // giro em z (eixo da frente)
        let small = q(-3)
        for _ in 0..<50 { e.updateLean(w: small.0, x: 0, y: 0, z: small.1) }
        XCTAssertEqual(e.lean, 0, accuracy: 1e-5)                         // 3° < zona morta de 4°
        let big = q(-30)                                                   // 30° para a direita
        for _ in 0..<80 { e.updateLean(w: big.0, x: 0, y: 0, z: big.1) }
        XCTAssertEqual(e.lean, 0.2, accuracy: 1e-3)
        let o = e.sceneOffset(gazeX: 0, gazeY: 1)                         // olhando para a frente: lado = +x
        XCTAssertEqual(o.x, 0.2, accuracy: 1e-3); XCTAssertEqual(o.y, 0, accuracy: 1e-6)
    }

    func testBarometerDropWithDeadZone() {
        var e = HeadExtras(); e.baroOn = true
        e.ingestAltitude(0)
        for _ in 0..<200 { e.ingestAltitude(-0.5) }                       // agachou 50 cm
        XCTAssertEqual(e.drop, -0.47, accuracy: 0.01)                     // menos a zona morta de 3 cm
        e.recenter()
        XCTAssertEqual(e.drop, 0)
    }

    func testExtraPoseUsesTheExtraFlag() {
        var p = HeadPose(quat: .identity, position: Vec3(0.1, -0.2, 0), timeUs: 1, recenterCount: 0)
        p.extra = true
        XCTAssertEqual(p.flags, Kbt.HeadFlag.extra)
        XCTAssertEqual(p.trackingMode, 0)
    }
}

final class StreamPadTests: XCTestCase {
    func testButtonsAxesAndDoubleStartToggle() {
        let r = InputRecorder(), p = StreamPad(enabled: true)
        p.keys = r
        var toggles: [Bool] = []
        p.onToggle = { toggles.append($0) }
        var s = PadState(); s.a = true; s.up = true; s.r2 = 1; s.ly = -1        // analógico para cima
        p.update(s, now: 0)
        XCTAssertEqual(r.calls.last, "pad \(0x1000 | 0x0001) 0 32766")
        var st = PadState(); st.start = true
        p.update(PadState(), now: 0.1); p.update(st, now: 0.2); p.update(PadState(), now: 0.3); p.update(st, now: 0.5)
        XCTAssertEqual(toggles, [false])                                       // dois Start em 300 ms: desliga
        XCTAssertEqual(r.calls.last, "pad 0 0 0")                              // e solta tudo no PC
        let n = r.calls.count
        p.update(s, now: 1)
        XCTAssertEqual(r.calls.count, n)                                       // desligado: nada vai ao PC
        p.setEnabled(true)
        XCTAssertEqual(toggles, [false, true])
    }
}
