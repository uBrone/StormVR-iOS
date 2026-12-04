import Foundation

/// Entrada da telona da Sala VR → PC: porte de `MoonlightPane` (TvApps.kt 230-352). Cada laser/pinça (ponteiro 0 =
/// esquerdo, 1 = direito) é um dedo; no modo MOUSE só um controla o cursor por vez e o cursor desliza até o alvo com
/// suavização adaptativa (parado = firme, movendo = quase sem atraso); no modo TOQUE vira multitoque nativo.
/// Coordenadas (u, v) em 0..1 da imagem.
public final class VRScreenInput {
    public weak var sink: StreamInputSink?
    public weak var keys: StreamKeySink?
    public var streamWidth: Int
    public var streamHeight: Int
    /// "ptrsame" (padrão true) e "ptrmode0/1" (0 = mouse, 1 = toque).
    public var ptrSame = true
    public var ptrMode = [0, 0]
    public var onMessage: ((String) -> Void)?
    public private(set) var touchUnsupported = false

    private var tgx: Float = 0, tgy: Float = 0, curx: Float = 0, cury: Float = 0
    private var haveCur = false
    private var sentX = -1, sentY = -1
    private var touchActive = [false, false]
    private var mouseOwner = -1
    private var down = false
    private var padUsed = false

    public init(streamWidth: Int, streamHeight: Int) {
        self.streamWidth = streamWidth; self.streamHeight = streamHeight
    }

    public func modeOf(_ k: Int) -> Int { touchUnsupported ? 0 : (ptrSame ? ptrMode[0] : ptrMode[k == 0 ? 0 : 1]) }

    private func sendCursor(_ x: Float, _ y: Float) {
        guard let c = sink else { return }
        let xi = min(max(Int(x), 0), streamWidth - 1), yi = min(max(Int(y), 0), streamHeight - 1)
        if xi == sentX && yi == sentY { return }
        sentX = xi; sentY = yi
        c.mousePosition(x: Int16(clamping: xi), y: Int16(clamping: yi), width: Int16(clamping: streamWidth), height: Int16(clamping: streamHeight))
    }

    /// Relógio do cursor (o Android usa 8 ms; aqui a cada quadro, com o dt real).
    public func step(dt: Float) {
        guard haveCur else { return }
        let dx = tgx - curx, dy = tgy - cury
        let dist = (dx * dx + dy * dy).squareRoot()
        if dist < 0.3 { curx = tgx; cury = tgy; sendCursor(curx, cury); return }
        let tau: Float = 0.050 / (1 + dist / 10)            // erro de 10 px: metade da suavização; 100 px: ~1/11
        var t = dt
        // o Android integra em passos de 8 ms: mesma resposta com quadros mais longos
        while t > 0 {
            let h = min(t, 0.008)
            let a = 1 - exp(-h / tau)
            curx += (tgx - curx) * a; cury += (tgy - cury) * a
            t -= h
        }
        sendCursor(curx, cury)
    }

    private func pos(_ u: Float, _ v: Float, snap: Bool) {
        tgx = min(max(u * Float(streamWidth), 0), Float(streamWidth) - 1)
        tgy = min(max(v * Float(streamHeight), 0), Float(streamHeight) - 1)
        if !haveCur || snap { curx = tgx; cury = tgy; haveCur = true; sendCursor(curx, cury) }
    }

    private func sendTouch(_ k: Int, _ type: UInt8, _ u: Float, _ v: Float) {
        guard let c = sink else { return }
        let rc = c.touch(type: type, id: UInt32(k), x: min(max(u, 0), 1), y: min(max(v, 0), 1), pressure: 1)
        if rc == StreamMouse.errUnsupported && !touchUnsupported {
            touchUnsupported = true
            onMessage?("O PC não aceita toque (Sunshine antigo): usando mouse nos dois controles")
        }
    }

    /// Ponteiro k encostou / moveu / soltou.
    public func pointerDown(_ k: Int, u: Float, v: Float) {
        if modeOf(k) == 1 { sendTouch(k, StreamMouse.touchDown, u, v); if !touchUnsupported { touchActive[k] = true }; return }
        if mouseOwner == -1 {
            mouseOwner = k
            pos(u, v, snap: true); sink?.mouseButton(down: true, button: StreamMouse.buttonLeft); down = true
        }
    }

    public func pointerMove(_ k: Int, u: Float, v: Float) {
        if touchActive[k] { sendTouch(k, StreamMouse.touchMove, u, v) }
        else if k == mouseOwner { pos(u, v, snap: false) }
    }

    public func pointerUp(_ k: Int, u: Float, v: Float) {
        if touchActive[k] { sendTouch(k, StreamMouse.touchUp, u, v); touchActive[k] = false; return }
        if k == mouseOwner {
            pos(u, v, snap: true)
            if down { sink?.mouseButton(down: false, button: StreamMouse.buttonLeft) }
            down = false; mouseOwner = -1
        }
    }

    /// Mouse sem botão (hover): o cursor acompanha o laser.
    public func hover(u: Float, v: Float) { pos(u, v, snap: false) }

    /// Roda (L1/R1 e analógicos): `scrollPage` manda ±2 "cliques" de 120.
    public func scroll(up: Bool) { sink?.scroll(Int16(up ? 2 * 120 : -2 * 120)) }

    /// GRIP = botão direito (só no modo mouse).
    public func gripRight(_ k: Int, pressed: Bool, u: Float, v: Float) {
        guard modeOf(k) == 0 else { return }
        if pressed { pos(u, v, snap: true); sink?.mouseButton(down: true, button: StreamMouse.buttonRight) }
        else { sink?.mouseButton(down: false, button: StreamMouse.buttonRight) }
    }

    /// Tecla do Windows (VK): aperta e solta (`sendVk`, código com 0x8000 como no Android).
    public func vk(_ code: Int, shift: Bool = false) {
        let c = Int16(bitPattern: UInt16(0x8000 | (code & 0xFF)))
        keys?.key(code: c, down: true, modifiers: shift ? 1 : 0)
        keys?.key(code: c, down: false, modifiers: shift ? 1 : 0)
    }

    public func text(_ s: String) { keys?.text(s) }

    /// Gamepad Xbox virtual (`sendPad`): eixos −1..1 (y para baixo +), gatilhos 0..1.
    public func pad(buttons: Int32, lt: Float, rt: Float, lx: Float, ly: Float, rx: Float, ry: Float) {
        func s16(_ v: Float) -> Int16 { Int16(min(max(v, -1), 1) * 32766) }
        func u8(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255) }
        padUsed = true
        keys?.controller(buttons: buttons, lt: u8(lt), rt: u8(rt), lx: s16(lx), ly: s16(-ly), rx: s16(rx), ry: s16(-ry))
    }

    /// Solta tudo (fim da sessão, tela fechada, app em segundo plano): nada fica apertado no PC.
    public func releaseAll() {
        for k in 0..<2 where touchActive[k] { sendTouch(k, StreamMouse.touchCancelAll, 0, 0); touchActive[k] = false }
        if down { sink?.mouseButton(down: false, button: StreamMouse.buttonLeft) }
        down = false; mouseOwner = -1; haveCur = false; sentX = -1; sentY = -1
        if padUsed { pad(buttons: 0, lt: 0, rt: 0, lx: 0, ly: 0, rx: 0, ry: 0); padUsed = false }
    }
}
