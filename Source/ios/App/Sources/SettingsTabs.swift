import StormCore
import StormInput
import StormStreaming
import StormTracking
import SwiftUI

/// Abas de configurações portadas na Fase 8 (SettingsActivity.kt): Headset, Sala VR, Controles e Moonlight.
/// Mesmas chaves do Android (Prefs.kt e SharedPreferences "vrroom"); funcional, sem acabamento visual.
struct HeadsetSettingsView: View {
    private let settings = StormSettings()
    @State private var orientation = StormSettings().orientation
    @State private var rate = Double(StormSettings().rateHz)
    @State private var v = VRPrefs().load()

    var body: some View {
        Form {
            Section(header: Text("Posição do celular no headset")) {
                Picker("Topo do celular", selection: $orientation) {
                    ForEach(HeadsetLandscape.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: orientation) { settings.orientation = $0 }
            }
            Section(header: Text("Lentes e IPD (Sala VR e StormSaber)"),
                    footer: Text("No Modo PC (SteamVR) a lente é a do driver (hmd_k1, hmd_k2, hmd_sep no painel do driver).")) {
                slider("IPD", $v.optics.ipdMm, 50...80, "%.0f mm")
                slider("Campo de visão", $v.optics.fovDeg, 60...120, "%.0f°")
                slider("Lente k1", $v.optics.k1, 0...0.8, "%.2f")
                slider("Lente k2", $v.optics.k2, 0...1, "%.2f")
                slider("Distância entre as imagens", $v.optics.sepMm, -20...20, "%.1f mm")
            }
            Section(header: Text("Envio ao SteamVR")) {
                VStack(alignment: .leading) {
                    Text("Taxa da cabeça: \(Int(rate)) Hz")
                    Slider(value: $rate, in: 20...500, step: 10) { e in if !e { settings.rateHz = Int(rate) } }
                }
            }
        }
        .navigationTitle("Headset")
    }

    private func slider(_ t: String, _ b: Binding<Float>, _ r: ClosedRange<Float>, _ f: String) -> some View {
        VStack(alignment: .leading) {
            Text("\(t): \(String(format: f, b.wrappedValue))")
            Slider(value: b, in: r) { e in if !e { v.optics.clamp(); VRPrefs().save(v) } }
        }
    }
}

struct RoomSettingsView: View {
    private let settings = StormSettings()
    @State private var v = VRPrefs().load()
    @State private var handsOn = StormSettings().handsOn
    @State private var twoHands = StormSettings().twoHands
    @State private var handScale = StormSettings().handScale
    @State private var leanOn = StormSettings().leanOn
    @State private var leanCm = Double(StormSettings().leanCm)
    @State private var baroOn = StormSettings().baroOn
    @State private var baroGain = StormSettings().baroGain
    @State private var extrasSteam = StormSettings().extrasToSteam

    var body: some View {
        Form {
            Section(header: Text("Tela")) {
                slider("Distância", $v.screen.distance, 1.5...4.5, "%.1f m")
                slider("Largura", $v.screen.width, 1.2...7.5, "%.1f m")
                Toggle("Tela curva", isOn: $v.screen.curved).onChange(of: v.screen.curved) { _ in save() }
                Toggle("Conteúdo 3D lado a lado", isOn: $v.sbs).onChange(of: v.sbs) { _ in save() }
                Toggle("Passthrough (câmera ao fundo, monocular)", isOn: $v.passthrough).onChange(of: v.passthrough) { _ in save() }
                Toggle("Modo leve (70 % da resolução)", isOn: $v.lite).onChange(of: v.lite) { _ in save() }
            }
            Section(header: Text("Clique")) {
                slider("Tolerância do clique", $v.tolPct, 0...100, "%.0f %%")
                Toggle("Clicar olhando (1,2 s)", isOn: $v.dwell).onChange(of: v.dwell) { _ in save() }
            }
            Section(header: Text("Mãos")) {
                Toggle("Mãos pela câmera", isOn: $handsOn).onChange(of: handsOn) { settings.handsOn = $0 }
                Toggle("Duas mãos", isOn: $twoHands).onChange(of: twoHands) { settings.twoHands = $0 }
                VStack(alignment: .leading) {
                    // VrRoomActivity: barra 80–130% (guarda 0,3–3)
                    Text("Tamanho da mão (calibra a distância das mãos): \(Int((handScale * 100).rounded()))%")
                    Slider(value: $handScale, in: 0.8...1.3, step: 0.01) { e in if !e { settings.handScale = handScale } }
                }
            }
            Section(header: Text("Extras do 3DoF"), footer: Text("Inclinar a cabeça vira deslocamento lateral; o barômetro estima quando você agacha. No iPhone o barômetro é o CMAltimeter (altitude relativa).")) {
                Toggle("Inclinar para o lado", isOn: $leanOn).onChange(of: leanOn) { settings.leanOn = $0 }
                VStack(alignment: .leading) {
                    Text("Deslocamento máximo: \(Int(leanCm)) cm")
                    Slider(value: $leanCm, in: 2...60, step: 1) { e in if !e { settings.leanCm = Int(leanCm) } }
                }
                Toggle("Barômetro (agachar)", isOn: $baroOn).onChange(of: baroOn) { settings.baroOn = $0 }
                VStack(alignment: .leading) {
                    Text(String(format: "Ganho do barômetro: %.1f×", baroGain))
                    Slider(value: $baroGain, in: 0.3...3) { e in if !e { settings.baroGain = baroGain } }
                }
                Toggle("Enviar os extras ao SteamVR", isOn: $extrasSteam).onChange(of: extrasSteam) { settings.extrasToSteam = $0 }
            }
        }
        .navigationTitle("Sala VR")
    }

    private func save() { VRPrefs().save(v) }

    private func slider(_ t: String, _ b: Binding<Float>, _ r: ClosedRange<Float>, _ f: String) -> some View {
        VStack(alignment: .leading) {
            Text("\(t): \(String(format: f, b.wrappedValue))")
            Slider(value: b, in: r) { e in if !e { save() } }
        }
    }
}

struct ControlsSettingsView: View {
    @State private var status = ControllerHub.shared.summary()
    @State private var ble = ControllerHub.shared.bleStatus
    @State private var swap = ControllerHub.shared.swapHands
    @State private var listening = false
    @State private var btfwd = BtForward.preference
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section(header: Text("Gamepad")) {
                NavigationLink("Gamepad (estado ao vivo)", destination: GamepadView())
            }
            Section(header: Text("Controles StormVR (ESP32 por Bluetooth/Wi-Fi) e outro celular"),
                    footer: Text("Wi-Fi: o controle envia para o IP deste iPhone, porta 5555 (direita) ou 5558 (esquerda). Bluetooth: o iPhone procura o serviço do StormVR e conecta até dois controles.")) {
                Toggle("Escutar controles agora", isOn: $listening)
                    .onChange(of: listening) { on in if on { ControllerHub.shared.start() } else { ControllerHub.shared.stop() } }
                Toggle("Trocar direita ↔ esquerda", isOn: $swap).onChange(of: swap) { ControllerHub.shared.swapHands = $0 }
                Toggle("Reenviar controles Bluetooth ao PC (SteamVR)", isOn: $btfwd).onChange(of: btfwd) { on in
                    BtForward.preference = on; BtForward.shared.enabled = on; BtForward.shared.host = StormSettings().host
                }
                Text(status).font(.system(.footnote, design: .monospaced))
                Text(ble).font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("Este celular como controle")) {
                NavigationLink("Modo controle", destination: ControllerModeView())
            }
        }
        .navigationTitle("Controles")
        .onReceive(timer) { _ in status = ControllerHub.shared.summary(); ble = ControllerHub.shared.bleStatus }
        .onDisappear { if listening { ControllerHub.shared.stop() } }
    }
}

struct MoonlightSettingsView: View {
    private let store = MoonlightStore()
    @State private var padToPc = MoonlightStore().padToPc
    @State private var ptrTouch = MoonlightStore().ptrMode(0) == 1

    var body: some View {
        Form {
            StreamQualitySection(store: store)
            Section(header: Text("Entradas")) {
                Toggle("Gamepad → PC (Xbox 360)", isOn: $padToPc).onChange(of: padToPc) { store.padToPc = $0 }
                Toggle("Telona da Sala VR como toque (em vez de mouse)", isOn: $ptrTouch)
                    .onChange(of: ptrTouch) { store.ptrSame = true; store.setPtrMode(0, $0 ? 1 : 0) }
            }
        }
        .navigationTitle("Moonlight")
    }
}
