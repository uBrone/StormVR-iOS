import StormCore
import StormStreaming
import StormInput
import SwiftUI

/// Tela inicial — mesma estrutura do Android (MainActivity.buildUi, MainActivity.kt:58-112):
/// topo com logo/engrenagem/apoio, cartão "Conectar ao PC" (IP + 3DoF/6DoF + iniciar),
/// atalhos grandes e o botão de apoio. O que ainda não foi portado aparece como indisponível.
struct HomeView: View {
    @State private var host: String
    @State private var sixDof: Bool
    @State private var twoHands: Bool
    /// Sala VR aberta pelo atalho (sem PC, na Home da telona), como o tile "Sala VR" do MainActivity.
    @State private var roomOpen = false
    /// 6DoF: "Abrir rastreamento 6DoF" abre a Sala em `trackSession` (MainActivity.toggle).
    @State private var trackOpen = false
    private let settings: StormSettings

    init(settings: StormSettings = StormSettings()) {
        self.settings = settings
        _host = State(initialValue: settings.host)
        _sixDof = State(initialValue: settings.sixDof)
        _twoHands = State(initialValue: settings.twoHands)
    }

    private var trackingFeature: Feature {
        sixDof ? FeatureCatalog.headTracking6DoF : FeatureCatalog.headTracking3DoF
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                header
                connectCard
                Text("O que você quer fazer?").font(.system(size: 15)).foregroundColor(.white).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Array(FeatureCatalog.homeTiles.enumerated()), id: \.element.id) { index, feature in
                        if feature.id == "F-UI-02" {
                            Button { roomOpen = true } label: { Tile(feature: feature, highlight: index == 0) }
                                .buttonStyle(.plain)
                        } else {
                            NavigationLink(destination: destination(for: feature)) {
                                Tile(feature: feature, highlight: index == 0)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                NavigationLink(destination: SupportView()) {
                    Text("💜  Me ajude a continuar melhorando o StormVR")
                }
                .buttonStyle(StormButtonStyle(primary: true))

                HStack(spacing: 10) {
                    NavigationLink(destination: DiagnosticsView()) { Text("🩺  Diagnóstico") }
                        .buttonStyle(StormButtonStyle())
                    NavigationLink(destination: AboutView()) { Text("ℹ️  Sobre") }
                        .buttonStyle(StormButtonStyle())
                }
                Text("Toque na engrenagem ⚙ para ajustes. Versão da Fase 8 do porte para iOS: rastreamento 3DoF/6DoF e das mãos, transmissão do PC (Moonlight/Apollo) em tela cheia, na Sala VR e no Modo PC (SteamVR), gamepad e StormSaber. Itens ainda não portados aparecem como indisponíveis.")
                    .font(.system(size: 12)).foregroundColor(Theme.muted)
            }
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 24)
        }
        .background(Theme.screenBackground)
        .navigationBarHidden(true)
        .fullScreenCover(isPresented: $roomOpen) { VRRoomScreen(store: MoonlightStore()) }
        .onAppear(perform: Self.applyBtForward)
    }

    /// `MainActivity.onResume`: reenvio dos controles Bluetooth ao PC pela preferência (padrão ligado) e, ligado, o hub escutando.
    static func applyBtForward() {
        BtForward.shared.host = StormSettings().host
        BtForward.shared.enabled = BtForward.preference
        if BtForward.preference { ControllerHub.shared.start() }
    }

    // MARK: topo: logo + nome + 💜 + ⚙

    private var header: some View {
        HStack(spacing: 12) {
            Image("Logo").resizable().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("StormVR").font(.system(size: 26, weight: .bold)).foregroundColor(.white)
                Text("Seu celular vira headset e controles").font(.system(size: 12.5)).foregroundColor(Theme.muted)
            }
            Spacer(minLength: 0)
            NavigationLink(destination: SupportView()) { roundIcon("💜") }
            NavigationLink(destination: SettingsView()) { roundIcon("⚙") }
        }
    }

    private func roundIcon(_ s: String) -> some View {
        Text(s).font(.system(size: 21)).frame(width: 46, height: 46)
            .background(Circle().fill(Theme.card2))
            .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
    }

    // MARK: conectar ao PC + rastreamento da cabeça

    private var connectCard: some View {
        SectionCard(emoji: "🖥", title: "Conectar ao PC",
                    subtitle: "Informe o IP do PC onde roda o SteamVR e escolha como a cabeça é rastreada.") {
            TextField("ex.: 192.168.100.108", text: $host)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card2))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke, lineWidth: 1))
                .onChange(of: host) { settings.host = $0 }
                .padding(.bottom, 6)

            HStack(spacing: 12) {
                modeButton(title: "3DoF", selected: !sixDof) { setMode(false) }
                modeButton(title: "6DoF", selected: sixDof) { setMode(true) }
            }

            // Mesmos textos do Android (MainActivity.kt:127-128), com ARKit no lugar do ARCore.
            Text(sixDof
                 ? "6DoF: posição + rotação + mãos pela câmera (ARKit). O app precisa ficar na tela, aberto e com a tela ligada."
                 : "3DoF: só rotação pelo giroscópio. No iOS o envio só acontece com o app aberto (não há serviço em segundo plano).")
                .font(.system(size: 12)).foregroundColor(Theme.muted)

            Group {
            if sixDof {
                Button {
                    // toggle(): sem IP não abre ("Informe o IP do PC." no status)
                    guard !host.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    settings.host = host.trimmingCharacters(in: .whitespaces)
                    trackOpen = true
                } label: { Text("Abrir rastreamento 6DoF") }
                .buttonStyle(StormButtonStyle(primary: true))
                .fullScreenCover(isPresented: $trackOpen) { VRRoomScreen(trackOnly: MoonlightStore()) }
                // Só no iOS (divergência aprovada em 2026-12-08): o rastreamento 6DoF não tem painel; texto igual ao do painel da Sala.
                Toggle("Rastrear as duas mãos (mais pesado; desmarcado = 1 mão, mais fluido)", isOn: $twoHands)
                    .font(.system(size: 13)).foregroundColor(.white).tint(Theme.accent)
                    .onChange(of: twoHands) { settings.twoHands = $0 }
            } else {
                NavigationLink(destination: HeadTrackingView()) {
                    Text("Abrir rastreamento 3DoF")
                }
                .buttonStyle(StormButtonStyle(primary: true))
            }
            }
            .accessibilityHint(trackingFeature.availability.label)

            AvailabilityBadge(text: trackingFeature.availability.label, available: trackingFeature.availability.isUsable)
            Text(statusText).font(.system(size: 13)).foregroundColor(.white)

            NavigationLink(destination: PCLinkDiagnosticsView()) {
                Text("📡  Testar conexão com o SteamVR")
            }
            .buttonStyle(StormButtonStyle())
            Text("Envia pacotes de TESTE (não é rastreamento) e mostra se o driver respondeu.")
                .font(.system(size: 12)).foregroundColor(Theme.muted)
        }
    }

    @ViewBuilder
    private func destination(for feature: Feature) -> some View {
        switch feature.id {
        case "F-ML-01": MoonlightHostsView()
        case "F-SAB-04": StormSaberScreen()
        case "F-CTL-07": GamepadView()
        case "F-CTL-04": ControllerModeView()
        default: FeatureStatusView(feature: feature)
        }
    }

    private var statusText: String {
        let h = host.trimmingCharacters(in: .whitespaces)
        if h.isEmpty { return "Informe o IP do PC." }
        return sixDof ? "PC: \(h):\(settings.port) · modo 6DoF" : "PC: \(h):\(settings.port) · o rastreamento abre na próxima tela"
    }

    private func modeButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text((selected ? "● " : "") + title) }
            .buttonStyle(ModeButtonStyle(selected: selected))
    }

    /// 3DoF e 6DoF são exclusivos (MainActivity.setMode).
    private func setMode(_ six: Bool) {
        sixDof = six
        settings.sixDof = six
    }
}

private struct ModeButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium)).foregroundColor(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(selected ? Theme.accent : Theme.card2))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Quadro grande da tela inicial (Ui.tile).
private struct Tile: View {
    let feature: Feature
    let highlight: Bool
    var body: some View {
        VStack(spacing: 4) {
            Text(feature.emoji).font(.system(size: 30))
            Text(feature.title).font(.system(size: 15.5, weight: .medium)).foregroundColor(.white)
            Text(feature.subtitle).font(.system(size: 11.5))
                .foregroundColor(highlight ? Color.white.opacity(0.86) : Theme.muted)
                .multilineTextAlignment(.center)
            AvailabilityBadge(text: feature.availability.isAvailable ? "Disponível" : (feature.availability.isUsable ? "Parcial" : "Indisponível"),
                              available: feature.availability.isUsable)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 128)
        .padding(.horizontal, 10).padding(.vertical, 14)
        .background(
            Group {
                if highlight { RoundedRectangle(cornerRadius: 22).fill(Theme.accentGradient) }
                else { RoundedRectangle(cornerRadius: 22).fill(Theme.card) }
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(highlight ? Color.clear : Theme.stroke, lineWidth: 1))
    }
}

/// Destino de uma funcionalidade ainda não portada (ou impossível no iOS): explica o motivo
/// em vez de simular funcionamento.
struct FeatureStatusView: View {
    let feature: Feature
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionCard(emoji: feature.emoji, title: feature.title, subtitle: feature.subtitle) {
                    AvailabilityBadge(text: feature.availability.label, available: feature.availability.isAvailable)
                    Text(explanation).font(.system(size: 14)).foregroundColor(.white)
                    Text("Referência: \(feature.id) em docs/ios/FEATURE_PARITY.md")
                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                }
            }
            .padding(18)
        }
        .background(Theme.screenBackground)
        .navigationTitle(feature.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var explanation: String {
        switch feature.availability {
        case .available:
            return "Disponível nesta versão."
        case .notYetPorted(let phase):
            return "Esta função existe no StormVR para Android e ainda não foi portada para o iOS. Ela está planejada para a Fase \(phase) do porte. Nada é simulado: enquanto não estiver pronta, ela fica desativada."
        case let .partial(ready, phase):
            return "Já funciona: \(ready). O restante chega na Fase \(phase)."
        case .unsupportedOnIOS(let reason):
            return reason
        }
    }
}
