import Foundation

/// Estado de um gamepad num instante (y dos analógicos para baixo positivo, como o Android).
public struct PadState: Equatable {
    public var a = false, b = false, x = false, y = false, start = false, select = false, l1 = false, r1 = false
    public var ls = false, rs = false, up = false, down = false, left = false, right = false
    public var l2: Float = 0, r2: Float = 0, lx: Float = 0, ly: Float = 0, rx: Float = 0, ry: Float = 0
    public init() {}

    /// Bits do controle Xbox do Moonlight (`MoonPad.bit` / `padBit` do Android).
    public var moonlightButtons: Int32 {
        var b: Int32 = 0
        if a { b |= 0x1000 }; if self.b { b |= 0x2000 }; if x { b |= 0x4000 }; if y { b |= 0x8000 }
        if l1 { b |= 0x0100 }; if r1 { b |= 0x0200 }; if start { b |= 0x0010 }; if select { b |= 0x0020 }
        if ls { b |= 0x0040 }; if rs { b |= 0x0080 }
        if up { b |= 0x0001 }; if down { b |= 0x0002 }; if left { b |= 0x0004 }; if right { b |= 0x0008 }
        return b
    }
}

/// Gamepad do celular → controle Xbox 360 virtual no PC (porte de `MoonPad.kt`). Start duas vezes seguidas (< 450 ms)
/// liga/desliga o envio; desligar solta tudo no PC. Preferência `padtopc` (padrão ligado) no MoonlightStore.
public final class StreamPad {
    public weak var keys: StreamKeySink?
    public private(set) var enabled: Bool
    public var onToggle: ((Bool) -> Void)?
    private var prev = PadState()
    private var lastStart = -1.0
    private var sentAny = false

    public init(enabled: Bool) { self.enabled = enabled }

    /// Novo estado lido do controle; `now` em segundos.
    public func update(_ s: PadState, now: Double) {
        defer { prev = s }
        if s.start && !prev.start {
            if lastStart >= 0 && now - lastStart < 0.45 {
                lastStart = -1
                enabled.toggle()
                if !enabled { release() }
                onToggle?(enabled)
                return
            }
            lastStart = now
        }
        guard enabled, s != prev || s.l2 > 0 || s.r2 > 0 || !sentAny else { return }
        send(s)
    }

    private func send(_ s: PadState) {
        func s16(_ v: Float) -> Int16 { Int16(min(max(v, -1), 1) * 32766) }
        func u8(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255) }
        keys?.controller(buttons: s.moonlightButtons, lt: u8(s.l2), rt: u8(s.r2), lx: s16(s.lx), ly: s16(-s.ly), rx: s16(s.rx), ry: s16(-s.ry))
        sentAny = true
    }

    /// Liga/desliga pelo menu (o mesmo efeito do duplo Start).
    public func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if !on { release() }
        onToggle?(on)
    }

    /// Solta todos os botões e eixos no PC (fim da sessão, envio desligado).
    public func release() {
        guard sentAny else { return }
        send(PadState())
        sentAny = false
    }
}
