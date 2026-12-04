import Foundation
import GameController
import StormStreaming

/// Gamepads pelo GameController do iOS (Xbox, PlayStation, MFi, Joy-Con pareados no Bluetooth). O remapeamento de
/// botões que o Android faz na tela "Mapear gamepad" (GamepadMap.kt) fica com o próprio iOS: Ajustes > Geral >
/// Controle de Jogo (adaptação: o sistema já oferece por controle e por app).
final class GamepadReader {
    private var observers: [NSObjectProtocol] = []
    private var onChange: ((PadState) -> Void)?

    static var connected: Bool { GCController.current?.extendedGamepad != nil }
    static var name: String? { GCController.current?.vendorName }

    /// Estado atual (para quem lê a cada quadro).
    static func read() -> PadState {
        guard let p = GCController.current?.extendedGamepad else { return PadState() }
        var s = PadState()
        s.a = p.buttonA.isPressed; s.b = p.buttonB.isPressed; s.x = p.buttonX.isPressed; s.y = p.buttonY.isPressed
        s.start = p.buttonMenu.isPressed; s.select = p.buttonOptions?.isPressed ?? false
        s.l1 = p.leftShoulder.isPressed; s.r1 = p.rightShoulder.isPressed
        s.ls = p.leftThumbstickButton?.isPressed ?? false; s.rs = p.rightThumbstickButton?.isPressed ?? false
        s.up = p.dpad.up.isPressed; s.down = p.dpad.down.isPressed; s.left = p.dpad.left.isPressed; s.right = p.dpad.right.isPressed
        s.l2 = p.leftTrigger.value; s.r2 = p.rightTrigger.value
        s.lx = p.leftThumbstick.xAxis.value; s.ly = -p.leftThumbstick.yAxis.value
        s.rx = p.rightThumbstick.xAxis.value; s.ry = -p.rightThumbstick.yAxis.value
        return s
    }

    /// Avisa a cada mudança (thread principal), inclusive de controles conectados depois.
    func start(_ onChange: @escaping (PadState) -> Void) {
        self.onChange = onChange
        GCController.controllers().forEach(attach)
        observers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? GCController { self?.attach(c) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.onChange?(PadState())
        })
    }

    private func attach(_ c: GCController) {
        c.extendedGamepad?.valueChangedHandler = { [weak self] _, _ in self?.onChange?(Self.read()) }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        GCController.controllers().forEach { $0.extendedGamepad?.valueChangedHandler = nil }
        onChange = nil
    }
}
