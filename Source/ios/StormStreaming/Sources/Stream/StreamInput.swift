import Foundation
import StormNative

/// Destino das entradas (a ponte C na sessão real; um gravador nos testes).
public protocol StreamInputSink: AnyObject {
    func mouseMove(dx: Int16, dy: Int16)
    func mousePosition(x: Int16, y: Int16, width: Int16, height: Int16)
    func mouseButton(down: Bool, button: Int32)
    func scroll(_ amount: Int16)
    /// Devolve o código do moonlight-common-c (LI_ERR_UNSUPPORTED = -5501 se o PC não aceita toque).
    func touch(type: UInt8, id: UInt32, x: Float, y: Float, pressure: Float) -> Int32
}

/// Teclado, texto e gamepad (TvApps.kt: `sendVk`, `sendText`, `sendPad`).
public protocol StreamKeySink: AnyObject {
    func key(code: Int16, down: Bool, modifiers: Int32)
    func text(_ s: String)
    func controller(buttons: Int32, lt: UInt8, rt: UInt8, lx: Int16, ly: Int16, rx: Int16, ry: Int16)
}

public final class NativeInputSink: StreamInputSink, StreamKeySink {
    public init() {}
    public func key(code: Int16, down: Bool, modifiers: Int32) { _ = storm_input_key(code, down ? 1 : 0, modifiers) }
    public func text(_ s: String) {
        let b = Array(s.utf8)
        b.withUnsafeBufferPointer { p in p.baseAddress.map { _ = $0.withMemoryRebound(to: CChar.self, capacity: b.count) { storm_input_text($0, UInt32(b.count)) } } }
    }
    /// Controle 0, máscara 1 (um controle presente), como `sendControllerInput(0, 1, ...)` do Android.
    public func controller(buttons: Int32, lt: UInt8, rt: UInt8, lx: Int16, ly: Int16, rx: Int16, ry: Int16) {
        _ = storm_input_controller(0, 1, buttons, lt, rt, lx, ly, rx, ry)
    }
    public func mouseMove(dx: Int16, dy: Int16) { _ = storm_input_mouse_move(dx, dy) }
    public func mousePosition(x: Int16, y: Int16, width: Int16, height: Int16) { _ = storm_input_mouse_position(x, y, width, height) }
    public func mouseButton(down: Bool, button: Int32) { _ = storm_input_mouse_button(down ? 1 : 0, button) }
    public func scroll(_ amount: Int16) { _ = storm_input_scroll(amount) }
    public func touch(type: UInt8, id: UInt32, x: Float, y: Float, pressure: Float) -> Int32 {
        storm_input_touch(Int32(type), id, x, y, pressure)
    }
}

/// Evento de toque no formato do `MotionEvent` do Android (o que o `MoonMouse` espera).
public struct StreamTouchEvent {
    public enum Action { case down, pointerDown, move, pointerUp, up, cancel }
    public struct Pointer { public var id: UInt32; public var x: Float; public var y: Float; public var pressure: Float
        public init(id: UInt32, x: Float, y: Float, pressure: Float) { self.id = id; self.x = x; self.y = y; self.pressure = pressure } }
    public var action: Action
    public var index: Int                     // ponteiro que mudou (down/up)
    public var pointers: [Pointer]            // em pixels da tela, origem no canto superior esquerdo da área do vídeo
    public var viewWidth: Float
    public var viewHeight: Float
    public var timeMs: Int64
    public init(action: Action, index: Int, pointers: [Pointer], viewWidth: Float, viewHeight: Float, timeMs: Int64) {
        self.action = action; self.index = index; self.pointers = pointers; self.viewWidth = viewWidth; self.viewHeight = viewHeight; self.timeMs = timeMs
    }
}

/// Porte 1:1 de `MoonMouse.kt`: 0 ABSOLUTO (o dedo é o cursor), 1 TOUCHPAD (arrastar move; toque = clique; 2 dedos =
/// clique direito/rolagem; segurar e arrastar = arrastar), 2 TOQUE nativo (multitoque; se o PC não aceitar, absoluto).
public final class StreamMouse {
    public static let buttonLeft: Int32 = 1, buttonRight: Int32 = 3
    public static let touchDown: UInt8 = 0x01, touchUp: UInt8 = 0x02, touchMove: UInt8 = 0x03, touchCancelAll: UInt8 = 0x07
    public static let errUnsupported: Int32 = -5501

    public weak var sink: StreamInputSink?
    public var modeSetting: Int
    public var streamWidth: Int
    public var streamHeight: Int
    public var onMessage: ((String) -> Void)?
    public private(set) var touchUnsupported = false
    private var warned = false
    private var absDown = false
    private var lastX: Float = 0, lastY: Float = 0, accX: Float = 0, accY: Float = 0
    private var downT: Int64 = 0, downX: Float = 0, downY: Float = 0
    private var moved = false, dragging = false, maxPtr = 0
    private var lastScrollY: Float = 0

    public init(sink: StreamInputSink?, mode: Int, streamWidth: Int, streamHeight: Int) {
        self.sink = sink; modeSetting = mode; self.streamWidth = streamWidth; self.streamHeight = streamHeight
    }

    public var mode: Int { modeSetting == 2 && touchUnsupported ? 0 : modeSetting }

    public func handle(_ ev: StreamTouchEvent) {
        guard let c = sink else { return }
        switch mode { case 2: touch(c, ev); case 1: pad(c, ev); default: absolute(c, ev) }
    }

    // ---- 0: absoluto
    private func absolute(_ c: StreamInputSink, _ ev: StreamTouchEvent) {
        let rw = streamWidth, rh = streamHeight
        guard let p0 = ev.pointers.first else { return }
        func pos() {
            let x = min(max(Int(p0.x / max(ev.viewWidth, 1) * Float(rw)), 0), rw - 1)
            let y = min(max(Int(p0.y / max(ev.viewHeight, 1) * Float(rh)), 0), rh - 1)
            c.mousePosition(x: Int16(clamping: x), y: Int16(clamping: y), width: Int16(clamping: rw), height: Int16(clamping: rh))
        }
        switch ev.action {
        case .down: pos(); c.mouseButton(down: true, button: Self.buttonLeft); absDown = true
        case .move: pos()
        case .up, .cancel: pos(); if absDown { c.mouseButton(down: false, button: Self.buttonLeft) }; absDown = false
        default: break
        }
    }

    // ---- 1: touchpad
    private func avgY(_ ev: StreamTouchEvent) -> Float { ev.pointers.reduce(0) { $0 + $1.y } / Float(max(1, ev.pointers.count)) }

    private func pad(_ c: StreamInputSink, _ ev: StreamTouchEvent) {
        let sens: Float = 1.8
        switch ev.action {
        case .down:
            guard let p = ev.pointers.first else { return }
            downT = ev.timeMs; downX = p.x; downY = p.y; lastX = p.x; lastY = p.y
            moved = false; dragging = false; maxPtr = 1; accX = 0; accY = 0
        case .pointerDown:
            maxPtr = max(maxPtr, ev.pointers.count); lastScrollY = avgY(ev)
        case .move:
            if ev.pointers.count >= 2 {
                let y = avgY(ev), dy = y - lastScrollY; lastScrollY = y
                if abs(dy) >= 1 { c.scroll(Int16(clamping: Int(dy * 4))); moved = true }
            } else if let p = ev.pointers.first {
                let dx = p.x - lastX, dy = p.y - lastY
                lastX = p.x; lastY = p.y
                if hypot(p.x - downX, p.y - downY) > 12 { moved = true }
                if !dragging && !moved && ev.timeMs - downT > 450 { dragging = true; c.mouseButton(down: true, button: Self.buttonLeft) }
                accX += dx * sens; accY += dy * sens
                let ix = Int(accX), iy = Int(accY)          // trunca em direção a zero, como toInt() do Kotlin
                if ix != 0 || iy != 0 { accX -= Float(ix); accY -= Float(iy); c.mouseMove(dx: Int16(clamping: ix), dy: Int16(clamping: iy)) }
            }
        case .pointerUp:
            let idx = ev.index == 0 ? 1 : 0
            if idx < ev.pointers.count { lastX = ev.pointers[idx].x; lastY = ev.pointers[idx].y }
        case .up:
            if dragging { c.mouseButton(down: false, button: Self.buttonLeft) }
            else if !moved && ev.timeMs - downT < 280 {
                let b = maxPtr >= 2 ? Self.buttonRight : Self.buttonLeft
                c.mouseButton(down: true, button: b); c.mouseButton(down: false, button: b)
            }
            dragging = false; moved = false; maxPtr = 0
        case .cancel:
            if dragging { c.mouseButton(down: false, button: Self.buttonLeft) }
            dragging = false; moved = false; maxPtr = 0
        }
    }

    // ---- 2: toque nativo
    private func touch(_ c: StreamInputSink, _ ev: StreamTouchEvent) {
        let w = max(ev.viewWidth, 1), h = max(ev.viewHeight, 1)
        func send(_ type: UInt8, _ i: Int) {
            guard i < ev.pointers.count else { return }
            let p = ev.pointers[i]
            let rc = c.touch(type: type, id: p.id, x: min(max(p.x / w, 0), 1), y: min(max(p.y / h, 0), 1), pressure: min(max(p.pressure, 0), 1))
            if rc == Self.errUnsupported && !touchUnsupported {
                touchUnsupported = true
                if !warned { warned = true; onMessage?("O PC não aceita toque (Sunshine antigo): usando mouse absoluto") }
            }
        }
        switch ev.action {
        case .down, .pointerDown: send(Self.touchDown, ev.index)
        case .move: for i in ev.pointers.indices { send(Self.touchMove, i) }
        case .up, .pointerUp: send(Self.touchUp, ev.index)
        case .cancel: _ = c.touch(type: Self.touchCancelAll, id: 0, x: 0, y: 0, pressure: 0)
        }
    }
}
