import CoreBluetooth
import CoreMotion
import StormCore
import StormInput
import StormStreaming
import StormTracking
import SwiftUI
import UIKit

/// Abas de configurações (SettingsActivity.kt): Headset, Sala VR, Controles e Moonlight, com os mesmos cartões, textos e
/// chaves do original (Prefs.kt).
private struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) { content }.padding(18) }
            .foregroundColor(.white)
            .background(Theme.screenBackground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private func muted(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundColor(Theme.muted) }

/// `pageHeadset`: posição do celular no headset, porta UDP e o cartão "3DoF avançado".
struct HeadsetSettingsView: View {
    private let settings = StormSettings()
    @State private var orientation = StormSettings().orientation
    @State private var port = String(StormSettings().port)

    var body: some View {
        SettingsPage(title: "Headset") {
            SectionCard(emoji: "📐", title: "Posição do celular no headset",
                        subtitle: "Escolha o lado em que fica o TOPO do celular quando ele está no headset. Se o mundo aparecer de cabeça para baixo, troque. Não há rotação automática.") {
                Button(orientation == 1 ? "Topo do celular à ESQUERDA  (tocar para trocar)" : "Topo do celular à DIREITA  (tocar para trocar)") {
                    orientation = orientation == 1 ? 2 : 1; settings.orientation = orientation
                }.buttonStyle(StormButtonStyle())
            }
            SectionCard(emoji: "📡", title: "Rede", subtitle: "O IP do PC fica na tela inicial. Só mude a porta se o driver estiver usando outra.") {
                Text("Porta UDP da pose (cabeça e mãos)").font(.system(size: 14))
                TextField("5556", text: $port, onCommit: savePort).keyboardType(.numberPad)
                    .padding(10).background(Color.white.opacity(0.08)).cornerRadius(8)
                muted("Dica: a escolha entre 3DoF e 6DoF está na tela inicial, no cartão “Conectar ao PC”.")
            }
            ExtrasCard()
        }
        .onDisappear(perform: savePort)
    }

    /// Ao sair do campo: 1024..65535, senão mantém a porta salva.
    private func savePort() {
        if let p = Int(port.trimmingCharacters(in: .whitespaces)) { settings.port = min(max(p, 1024), 65535) }
        port = String(settings.port)
    }
}

/// `ExtrasUi.build`: cartão "3DoF avançado", o mesmo nos Ajustes e no painel da Sala VR.
struct ExtrasCard: View {
    private let settings = StormSettings()
    private let hasBaro = CMAltimeter.isRelativeAltitudeAvailable()
    @State private var leanOn = StormSettings().leanOn
    @State private var leanCm = Double(StormSettings().leanCm)
    @State private var baroOn = StormSettings().baroOn
    @State private var baroGain = StormSettings().baroGain
    @State private var extrasSteam = StormSettings().extrasToSteam
    @State private var saberFixed = StormSettings().saberLookFixed

    var body: some View {
        SectionCard(emoji: "🧍", title: "3DoF avançado", subtitle: "Só valem no 3DoF (no 6DoF a posição é medida de verdade). Cada opção liga e desliga sozinha.") {
            Toggle("Inclinar a cabeça anda para o lado", isOn: $leanOn).onChange(of: leanOn) { settings.leanOn = $0 }
            Text("Quanto anda ao inclinar (até 30°): \(Int(leanCm)) cm").font(.system(size: 13)).foregroundColor(Theme.muted)
            Slider(value: $leanCm, in: 2...60, step: 1) { e in if !e { settings.leanCm = Int(leanCm) } }
            Toggle(hasBaro ? "Barômetro: detectar agachar e levantar" : "Barômetro (este aparelho não tem)",
                   isOn: Binding(get: { baroOn && hasBaro }, set: { baroOn = $0 && hasBaro; settings.baroOn = baroOn }))
            Text(String(format: "Sensibilidade do barômetro: %.1f ×", baroGain)).font(.system(size: 13)).foregroundColor(Theme.muted)
            Slider(value: $baroGain, in: 0.3...3, step: 0.1) { e in if !e { settings.baroGain = baroGain } }
            muted("Dica: fique de pé, recentre (botão Centrar) e então agache. Se descer pouco, aumente a sensibilidade.")
            Toggle("Enviar a inclinação e o barômetro ao SteamVR", isOn: $extrasSteam).onChange(of: extrasSteam) { settings.extrasToSteam = $0 }
            Toggle("StormSaber: cabeça fixa (ignorar o 3DoF)", isOn: $saberFixed).onChange(of: saberFixed) { settings.saberLookFixed = $0 }
            muted("Cabeça fixa deixa a tela do StormSaber parada à sua frente enquanto você joga. Padrão: desligado.")
        }
        .tint(Theme.accent)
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

/// `pageControls`: controles Bluetooth (ESP32) → PC, o modo controle e o gamepad.
struct ControlsSettingsView: View {
    @State private var btfwd = BtForward.preference
    @State private var msg = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingsPage(title: "Controles") {
            SectionCard(emoji: "📶", title: "Controles Bluetooth (ESP32)",
                        subtitle: "Envia os controles ESP32 ligados a este celular para o PC. Direita = porta 5555, esquerda = 5558. Sai junto com o rastreamento 3DoF e continua com a tela apagada.") {
                Toggle("Enviar controles Bluetooth ao PC", isOn: $btfwd).tint(Theme.accent).onChange(of: btfwd) { on in
                    BtForward.preference = on; BtForward.shared.host = StormSettings().host; BtForward.shared.enabled = on
                    if on { ControllerHub.shared.start() }
                }
                Button("Permissões Bluetooth") { permissions() }.buttonStyle(StormButtonStyle())
                if !msg.isEmpty { muted(msg) }
            }
            SectionCard(emoji: "🕹", title: "Este celular como controle",
                        subtitle: "Botões na tela editáveis, eixos, 6DoF (ARCore ou bolinhas), gamepad e S Pen — tudo em abas dentro do modo controle.") {
                NavigationLink(destination: ControllerModeView()) { Text("Abrir o modo controle") }.buttonStyle(StormButtonStyle(primary: true))
            }
            SectionCard(emoji: "🎮", title: "Gamepad (USB / Bluetooth)", subtitle: "Mapeie cada botão do gamepad. Vale no Moonlight, na Sala VR e no modo controle.") {
                NavigationLink(destination: GamepadView()) { Text("Mapear gamepad") }.buttonStyle(StormButtonStyle())
            }
        }
    }

    /// "Permissões Bluetooth": já concedidas → avisa; ainda não pedidas → o iOS pergunta ao começar a procurar; negadas → Ajustes do iPhone.
    private func permissions() {
        switch CBManager.authorization {
        case .allowedAlways: msg = "Permissões Bluetooth já concedidas."
        case .notDetermined: ControllerHub.shared.start()
        default: if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
        }
    }
}

/// `pageMoonlight`: as opções ficam na própria tela do Moonlight.
struct MoonlightSettingsView: View {
    var body: some View {
        SettingsPage(title: "Moonlight") {
            SectionCard(emoji: "📺", title: "Moonlight (espelhar o PC)",
                        subtitle: "Qualidade, modo do mouse (absoluto, touchpad ou toque), gamepad e telona. Abra a tela do Moonlight para escolher o PC e ajustar.") {
                NavigationLink(destination: MoonlightHostsView()) { Text("Abrir o Moonlight") }.buttonStyle(StormButtonStyle(primary: true))
            }
        }
    }
}
