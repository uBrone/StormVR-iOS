import StormCore
import SwiftUI

/// Configurações — mesmas abas do Android (SettingsActivity.kt:31-38). Abas não portadas abrem a explicação.
struct SettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ajustes").font(.system(size: 28, weight: .medium)).foregroundColor(.white)
                Text("As abas abaixo são as mesmas do StormVR para Android.")
                    .font(.system(size: 14)).foregroundColor(Theme.muted).padding(.bottom, 6)
                ForEach(FeatureCatalog.settingsTabs) { tab in
                    NavigationLink(destination: destination(for: tab)) { row(tab) }.buttonStyle(.plain)
                }
                NavigationLink(destination: DiagnosticsView()) {
                    row(Feature(id: "F-DIAG-01", emoji: "🩺", title: "Diagnóstico", subtitle: "versão, bibliotecas, modelo, permissões", availability: .available))
                }.buttonStyle(.plain)
                NavigationLink(destination: AboutView()) {
                    row(Feature(id: "F-DIAG-02", emoji: "ℹ️", title: "Sobre e licenças", subtitle: "versão, código-fonte, licenças de terceiros", availability: .available))
                }.buttonStyle(.plain)
            }
            .padding(18)
        }
        .background(Theme.screenBackground)
        .navigationTitle("Configurações")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func destination(for tab: Feature) -> some View {
        switch tab.id {
        case "F-UI-05": SupportView()
        case "F-UI-04/headset": HeadsetSettingsView()
        case "F-UI-04/sala": RoomSettingsView()
        case "F-UI-04/controles": ControlsSettingsView()
        case "F-UI-04/moonlight": MoonlightSettingsView()
        default: FeatureStatusView(feature: tab)
        }
    }

    private func row(_ f: Feature) -> some View {
        HStack(spacing: 12) {
            Text(f.emoji).font(.system(size: 20)).frame(width: 42, height: 42).background(Circle().fill(Theme.card2))
            VStack(alignment: .leading, spacing: 2) {
                Text(f.title).font(.system(size: 16, weight: .medium)).foregroundColor(.white)
                Text(f.subtitle).font(.system(size: 12)).foregroundColor(Theme.muted)
            }
            Spacer(minLength: 0)
            AvailabilityBadge(text: shortLabel(f.availability), available: f.availability.isAvailable)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.stroke, lineWidth: 1))
    }

    private func shortLabel(_ a: FeatureAvailability) -> String {
        switch a {
        case .available: return "Disponível"
        case .notYetPorted(let p): return "Fase \(p)"
        case .partial: return "Parcial"
        case .unsupportedOnIOS: return "Só Android"
        }
    }
}

/// "Me ajude a continuar melhorando o StormVR" — porte completo de SupportUi.kt.
struct SupportView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionCard(emoji: "💜", title: "Me ajude a continuar melhorando o StormVR",
                            subtitle: "O StormVR é feito por uma pessoa só, no tempo livre. Se ele está te ajudando, qualquer valor no LivePix paga o tempo de desenvolvimento e garante mais novidades.") {
                    Button("💜  Apoiar pelo LivePix") { openURL(SupportLinks.livePix) }
                        .buttonStyle(StormButtonStyle(primary: true))
                }
                SectionCard(emoji: "🌐", title: "Minhas redes", subtitle: "Vídeos, novidades e bastidores do projeto.") {
                    Button("📸  Instagram  @oluke.skull") { openURL(SupportLinks.instagram) }.buttonStyle(StormButtonStyle())
                    Button("🎵  TikTok  @oluke28") { openURL(SupportLinks.tiktok) }.buttonStyle(StormButtonStyle())
                    Button("▶️  YouTube  @OLUKE.F") { openURL(SupportLinks.youtube) }.buttonStyle(StormButtonStyle())
                }
                Text("Obrigado por usar o StormVR! 💜").font(.system(size: 13)).foregroundColor(Theme.muted)
            }
            .padding(18)
        }
        .background(Theme.screenBackground)
        .navigationTitle("Apoie e redes")
        .navigationBarTitleDisplayMode(.inline)
    }
}
