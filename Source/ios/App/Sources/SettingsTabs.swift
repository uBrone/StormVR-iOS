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

/// Página "🥽 Sala VR" dos Ajustes (`pageRoom` do SettingsActivity.kt): as opções ficam no painel que abre antes de
/// entrar na sala (VRRoomStartPanel); aqui só os atalhos, com os textos do original.
struct RoomSettingsView: View {
    @State private var roomOpen = false

    var body: some View {
        Form {
            Section(header: Text("🥽 Sala VR"),
                    footer: Text("Navegador, TV, mãos, tela curva, posição e giro da tela, lente e estéreo. As opções ficam no painel que abre antes de entrar na sala, separadas por abas.")) {
                Button("Abrir a Sala VR") { roomOpen = true }
            }
            Section(header: Text("⚔️ StormSaber"),
                    footer: Text("Músicas em Arquivos › No meu iPhone › StormVR › Playlists/. Ajuste o tamanho, a posição da mão e o alcance do sabre dentro do jogo (“Ajustar sabres”).")) {
                NavigationLink("Abrir o StormSaber", destination: StormSaberScreen())
            }
            Section(header: Text("📱 Apps do Android na TV"),
                    footer: Text("Abra apps do celular numa janela da Sala 3D (precisa de root).")) {
                Text("Apps: não disponível no iOS").foregroundColor(.secondary)
            }
        }
        .navigationTitle("Sala VR")
        .fullScreenCover(isPresented: $roomOpen) { VRRoomScreen(store: MoonlightStore()) }
    }
}

struct ControlsSettingsView: View {
    @State private var status = ControllerHub.shared.summary()
    @State private var ble = ControllerHub.shared.bleStatus
    @State private var swap = (UserDefaults(suiteName: "vrroom") ?? .standard).bool(forKey: "swap")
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
                Toggle("Trocar direita ↔ esquerda", isOn: $swap).onChange(of: swap) { on in
                    ControllerHub.shared.swapHands = on
                    (UserDefaults(suiteName: "vrroom") ?? .standard).set(on, forKey: "swap")   // o mesmo `swap` da Sala
                }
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
                Toggle("Telona (Sala 3D) como toque (em vez de mouse)", isOn: $ptrTouch)
                    .onChange(of: ptrTouch) { store.ptrSame = true; store.setPtrMode(0, $0 ? 1 : 0) }
            }
        }
        .navigationTitle("Moonlight")
    }
}
