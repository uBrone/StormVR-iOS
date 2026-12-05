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

import SwiftUI

/// Tela "Gamepad" (GamepadMapActivity do Android): mostra o controle conectado e os botões ao vivo. O remapeamento é
/// feito pelo iOS (Ajustes › Geral › Controle de Jogo), que já oferece isso por controle e por app.
struct GamepadView: View {
    @State private var state = PadState()
    @State private var name: String? = GamepadReader.name
    @State private var reader = GamepadReader()

    var body: some View {
        List {
            Section(header: Text("Controle")) {
                Text(name ?? "Nenhum gamepad conectado").foregroundColor(name == nil ? .secondary : .primary)
                Text("Pareie em Ajustes › Bluetooth (Xbox, PlayStation, MFi, Joy-Con). Para trocar botões de lugar: Ajustes › Geral › Controle de Jogo.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("Botões ao vivo")) {
                let on: [(String, Bool)] = [("A", state.a), ("B", state.b), ("X", state.x), ("Y", state.y), ("L1", state.l1), ("R1", state.r1),
                                            ("Start", state.start), ("Select", state.select), ("L3", state.ls), ("R3", state.rs),
                                            ("↑", state.up), ("↓", state.down), ("←", state.left), ("→", state.right)]
                Text(on.filter { $0.1 }.map { $0.0 }.joined(separator: " ").ifEmpty("—")).font(.system(.body, design: .monospaced))
                Text(String(format: "L2 %.2f · R2 %.2f", state.l2, state.r2)).font(.system(.footnote, design: .monospaced))
                Text(String(format: "Esquerdo %+.2f %+.2f · Direito %+.2f %+.2f", state.lx, state.ly, state.rx, state.ry)).font(.system(.footnote, design: .monospaced))
            }
            Section(header: Text("Uso")) {
                Text("Transmissão do PC: o gamepad vira um controle Xbox 360 no PC (Start duas vezes liga/desliga).")
                Text("Sala VR: gatilhos clicam, analógicos apontam, L1/R1 rolam, A/B/X/Y como no Android; Start duas vezes envia ao PC.")
            }.font(.footnote)
        }
        .navigationTitle("Gamepad")
        .onAppear { reader.start { s in state = s; name = GamepadReader.name } }
        .onDisappear { reader.stop() }
    }
}

private extension String { func ifEmpty(_ d: String) -> String { isEmpty ? d : self } }
