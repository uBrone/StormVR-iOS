import StormCore
import StormStreaming
import StormTracking
import SwiftUI

/// Diagnóstico — tudo aqui é medido/consultado de verdade no aparelho.
struct DiagnosticsView: View {
    @StateObject private var permissions = PermissionsModel()
    @State private var modelStatus = "verificando…"
    @State private var probeStatus = "não executado"
    @State private var probing = false

    private let info = AppInfo()
    private let caps = DeviceCapabilities.current()

    var body: some View {
        List {
            Section(header: Text("Build")) {
                row("Versão", "\(info.version) (\(info.build))")
                row("Commit", info.shortCommit)
                row("Data do build", info.buildDate)
                row("Origem do build", info.buildKind)
                row("Bundle ID", info.bundleIdentifier)
                row("Baseado no StormVR Android", info.upstreamVersion)
            }
            Section(header: Text("Aparelho")) {
                row("Modelo", Self.machine())
                row("Sistema", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                row("Arquitetura do app", Self.arch)
                row("Ambiente", Self.isSimulator ? "Simulador (não é o iPhone)" : "Aparelho físico")
            }
            Section(header: Text("Bibliotecas nativas"), footer: Text("Valores devolvidos pelas próprias bibliotecas compiladas para iOS arm64.")) {
                row("moonlight-common-c (Apollo)", NativeLibraries.moonlightLaunchQuery)
                row("Opus", NativeLibraries.opusVersion)
                row("OpenSSL", NativeLibraries.openSSLVersion)
                row("Protocolo (protocol.h)", protocolSummary)
            }
            Section(header: Text("MediaPipe (mãos)"), footer: Text("O teste carrega o modelo e roda uma inferência numa imagem preta. O rastreamento das mãos fica na tela de rastreamento (opção "Mãos pela câmera").")) {
                row("Modelo hand_landmarker.task", modelStatus)
                row("Teste do HandLandmarker", probeStatus)
                Button(probing ? "Testando…" : "Testar MediaPipe agora") { runProbe() }.disabled(probing)
            }
            Section(header: Text("Sensores")) {
                row("ARKit (6DoF + câmera)", caps.arWorldTracking ? "suportado" : "não suportado")
                row("Movimento (3DoF)", caps.deviceMotion ? "disponível" : "indisponível")
                row("Barômetro", caps.barometer ? "disponível" : "indisponível")
            }
            Section(header: Text("SteamVR (driver no PC)"), footer: Text("Pacotes de teste sintéticos para as portas UDP do driver, com contadores e respostas.")) {
                NavigationLink("📡 Teste de conexão com o SteamVR", destination: PCLinkDiagnosticsView())
            }
            Section(header: Text("Permissões"), footer: Text("Rede local: o iOS não informa o estado dessa permissão; o pedido aparece no primeiro envio para o PC (teste de conexão acima ou Moonlight).")) {
                row("Câmera", permissions.camera)
                Button("Pedir acesso à câmera") { permissions.requestCamera() }
                row("Movimento e condicionamento", permissions.motion)
                Button("Pedir acesso ao movimento") { permissions.requestMotion() }
                row("Bluetooth", permissions.bluetooth)
                Button("Pedir acesso ao Bluetooth") { permissions.requestBluetooth() }
            }
            Section(header: Text("Funcionalidades")) {
                ForEach(FeatureCatalog.all) { f in row("\(f.emoji) \(f.title)", f.availability.label) }
            }
        }
        .navigationTitle("Diagnóstico")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { verifyModel(); permissions.refresh() }
    }

    private var protocolSummary: String {
        let p = NativeLibraries.protocolInfo
        return "cabeça \(p.head) B, mãos \(p.hand) B, controle \(p.controller)/\(p.controllerQ)/\(p.controllerP) B"
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    private func verifyModel() {
        DispatchQueue.global(qos: .utility).async {
            let text: String
            switch HandModel.verify() {
            case .missing: text = "AUSENTE do app"
            case .wrongSize(let n): text = "tamanho errado (\(n) B)"
            case .wrongHash(let h): text = "SHA-256 diferente (\(h.prefix(12))…)"
            case .ok(let size): text = "ok, \(size) B, SHA-256 conferido"
            }
            DispatchQueue.main.async { modelStatus = text }
        }
    }

    private func runProbe() {
        probing = true
        probeStatus = "executando…"
        DispatchQueue.global(qos: .userInitiated).async {
            let text: String
            do {
                let r = try HandLandmarkerProbe.run()
                text = String(format: "ok: %d mão(s) na imagem preta, %.0f ms (criação + inferência, CPU)", r.handsDetected, r.milliseconds)
            } catch {
                text = "falhou: \(error)"
            }
            DispatchQueue.main.async { probeStatus = text; probing = false }
        }
    }

    static func machine() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    static var arch: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "outra"
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
}
