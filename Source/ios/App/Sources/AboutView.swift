import StormCore
import SwiftUI

/// Sobre: versão, origem do código (obrigação da AGPL-3.0) e licenças de terceiros.
struct AboutView: View {
    @Environment(\.openURL) private var openURL
    private let info = AppInfo()

    var body: some View {
        List {
            Section(header: Text("StormVR para iOS")) {
                LabeledRow(title: "Versão", value: "\(info.version) (build \(info.build))")
                LabeledRow(title: "Commit", value: info.shortCommit)
                LabeledRow(title: "Data do build", value: info.buildDate)
                LabeledRow(title: "Baseado em", value: "StormVR Android \(info.upstreamVersion)")
            }
            Section(header: Text("Código-fonte"),
                    footer: Text("O StormVR é software livre sob a GNU Affero General Public License v3.0. Você tem direito ao código-fonte correspondente a este app.")) {
                if let url = URL(string: info.sourceURL), info.sourceURL != AppInfo.unknown {
                    Button("Código deste build") { openURL(url) }
                }
                Button("Projeto original (oluke0f-art/StormVR)") { openURL(SupportLinks.upstreamRepository) }
            }
            Section(header: Text("Licenças")) {
                ForEach(LicenseCatalog.entries) { entry in
                    NavigationLink(destination: LicenseTextView(entry: entry)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.component)
                            Text(entry.license).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Sobre")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LabeledRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack { Text(title); Spacer(); Text(value).foregroundColor(.secondary).textSelection(.enabled) }
    }
}

/// Componentes de terceiros embutidos neste app e o arquivo com o texto da licença
/// (copiado no build, de cada projeto, para Resources/Licenses/generated).
enum LicenseCatalog {
    struct Entry: Identifiable {
        var id: String { file }
        let component: String
        let license: String
        let file: String
    }

    static let entries: [Entry] = [
        Entry(component: "StormVR", license: "GNU AGPL-3.0", file: "StormVR-LICENSE"),
        Entry(component: "moonlight-common-c (fork Apollo)", license: "GNU GPL-3.0", file: "moonlight-common-c-LICENSE"),
        Entry(component: "ENet", license: "MIT", file: "enet-LICENSE"),
        Entry(component: "OpenSSL 3.5", license: "Apache-2.0", file: "OpenSSL-LICENSE"),
        Entry(component: "Opus 1.5.2", license: "BSD-3-Clause", file: "Opus-COPYING"),
        Entry(component: "MediaPipe Tasks Vision e modelo Hand Landmarker", license: "Apache-2.0", file: "MediaPipe-LICENSE"),
        Entry(component: "stb_vorbis 1.25 (Sean Barrett)", license: "domínio público / MIT", file: "stb_vorbis-LICENSE"),
        Entry(component: "OpenSaberVR (base do StormSaber)", license: "MIT", file: "OpenSaberVR-LICENSE"),
    ]

    static func text(for entry: Entry) -> String? {
        guard let url = Bundle.main.url(forResource: entry.file, withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

private struct LicenseTextView: View {
    let entry: LicenseCatalog.Entry
    var body: some View {
        ScrollView {
            Text(LicenseCatalog.text(for: entry) ?? "Texto da licença não encontrado no app (\(entry.file).txt). Isto indica um build incompleto.")
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding()
        }
        .navigationTitle(entry.component)
        .navigationBarTitleDisplayMode(.inline)
    }
}
