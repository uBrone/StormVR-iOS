import CoreGraphics
import CoreVideo
import Foundation
import StormRender

/// StormSaber dentro da telona da Sala: o `SaberPane` no display virtual de 1600 × 900 com `handleTouch = false`
/// (`StormSaberPane` do original). O laser e a pinça da Sala tocam nos menus; os sabres vêm dos controles e dos dedos
/// da Sala (`setSaber`). Sem cabeça: a cena fica olhando para a frente (a Sala não chama `setHead`).
@MainActor
final class VRTvSaber {
    static let w = CGFloat(VRScreen.texW), h = CGFloat(VRScreen.texH)

    let pane = SaberPane(session: SaberSession(), width: VRTvSaber.w, height: VRTvSaber.h, handleTouch: false)
    var session: SaberSession { pane.session }
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let conv = NV12Converter(width: Int(VRTvSaber.w), height: Int(VRTvSaber.h))
    private var timer: Timer?
    private var lastT: Double = 0
    private var frameN = 0

    // MARK: visibilidade (`onVisibilityChanged`) e fim

    /// A telona passou a mostrar o StormSaber: o jogo volta a andar e a música continua de onde parou.
    func show() {
        guard timer == nil else { return }
        lastT = 0
        if session.screen == .playing { session.audio.resume() }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    /// Saiu da telona: o jogo para de andar (o `onDraw` deixa de ser chamado) e o áudio pausa.
    func hide() {
        timer?.invalidate(); timer = nil
        session.audio.pause()
        pane.releaseTouches()
    }

    /// A Sala fechou: para o jogo e o áudio (os controles são da Sala, não do jogo).
    func close() {
        hide()
        session.game.stop()
        session.audio.stop()
    }

    /// Direção em que o controle (ou o dedo) aponta, no referencial do laser; `on = false` desliga o sabre.
    func setSaber(_ i: Int, _ d: SIMD3<Float>, on: Bool) {
        session.game.setSaber(i, dx: d.x, dy: d.y, dz: d.z, on: on)
    }

    /// Lado e altura da cabeça (`setBody`): para desviar das paredes.
    func setBody(x: Float, z: Float) { session.game.bodyX = x; session.game.bodyZ = z }

    // MARK: quadro

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastT == 0 ? 0.016 : Float(min(max(now - lastT, 0.001), 0.05))
        lastT = now
        pane.step(dt: dt)
        frameN += 1
        guard frameN % 2 == 0 else { return }                        // desenho na CPU: a imagem a 30 quadros/s, o jogo a 60
        let p = pane
        if let pb = conv.render({ c in p.draw(c) }) { onFrame?(pb) }
    }

    // MARK: toques do laser e da pinça (u, v em 0..1 da telona)

    func pointerDown(_ k: Int, u: Float, v: Float) -> Bool { pane.touch(id: k, phase: 0, x: CGFloat(u) * Self.w, y: CGFloat(v) * Self.h); return true }
    func pointerMove(_ k: Int, u: Float, v: Float) -> Bool { pane.touch(id: k, phase: 1, x: CGFloat(u) * Self.w, y: CGFloat(v) * Self.h); return true }
    func pointerUp(_ k: Int, u: Float, v: Float) -> Bool { pane.touch(id: k, phase: 2, x: CGFloat(u) * Self.w, y: CGFloat(v) * Self.h); return true }
}
