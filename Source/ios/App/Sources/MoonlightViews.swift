import StormCore
import StormStreaming
import SwiftUI
import UIKit

/// Moonlight/Apollo — Fase 3: PCs por IP, pareamento real por PIN, lista de apps com capas.
/// O streaming de vídeo/áudio NÃO existe ainda (Fase 6); a interface diz isso em vez de simular.
@MainActor
final class MoonlightModel: ObservableObject {
    enum HostStatus: Equatable {
        case unknown
        case checking
        case online(ServerInfo)
        case offline(String)
    }

    struct Host: Identifiable, Equatable {
        let ip: String
        var name: String?
        var status: HostStatus = .unknown
        /// Existe certificado do servidor fixado neste celular.
        var pinnedHere: Bool
        var id: String { ip }

        /// O PC confirma o pareamento pelo serverinfo HTTPS (PairStatus = 1).
        var pairedOnServer: Bool { if case .online(let s) = status { return s.pairStatus }; return false }
    }

    struct PairingPrompt: Identifiable {
        let ip: String
        let pin: String
        var id: String { ip + pin }
    }

    @Published private(set) var hosts: [Host] = []
    @Published var newIP = ""
    @Published var message: String?
    @Published var pairing: PairingPrompt?
    @Published private(set) var busy: Set<String> = []

    let store: MoonlightStore
    private var pairTask: Task<Void, Never>?

    init(store: MoonlightStore = MoonlightStore()) {
        self.store = store
        reloadList()
    }

    private func reloadList() {
        let old = Dictionary(uniqueKeysWithValues: hosts.map { ($0.ip, $0) })
        hosts = store.hosts().map { ip in
            var h = old[ip] ?? Host(ip: ip, name: store.lastKnownName(ip), pinnedHere: store.paired(ip))
            h.pinnedHere = store.paired(ip)
            return h
        }
    }

    private func update(_ ip: String, _ f: (inout Host) -> Void) {
        guard let i = hosts.firstIndex(where: { $0.ip == ip }) else { return }
        f(&hosts[i])
    }

    func add() {
        let ip = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ip.isEmpty else { message = "Digite o IP do PC (ex.: 192.168.0.10)."; return }
        guard !ip.contains(" "), !ip.contains(","), !ip.contains("/") else { message = "IP inválido: \(ip)"; return }
        guard store.addHost(ip) else { message = "Esse PC já está na lista."; return }
        newIP = ""
        message = nil
        reloadList()
        refresh(ip)
    }

    func refreshAll() { for h in hosts { refresh(h.ip) } }

    func refresh(_ ip: String) {
        update(ip) { $0.status = .checking }
        let store = self.store
        Task {
            let status: HostStatus
            do {
                let info = try await store.client(for: ip).serverInfo(likelyOnline: false)
                store.setLastKnownName(ip, info.hostname)
                status = .online(info)
            } catch {
                status = .offline(Self.describe(error))
            }
            update(ip) {
                $0.status = status
                if case .online(let s) = status { $0.name = s.hostname }
                $0.pinnedHere = store.paired(ip)
            }
        }
    }

    // MARK: pareamento

    func startPairing(_ ip: String) {
        guard pairTask == nil else { return }
        let pin: String
        do { pin = try PairingManager.generatePin() } catch { message = "Falha ao gerar o PIN: \(error)"; return }
        pairing = PairingPrompt(ip: ip, pin: pin)
        message = nil
        busy.insert(ip)
        let store = self.store
        pairTask = Task {
            var text: String
            do {
                let client = try store.client(for: ip)
                let info = try await client.serverInfo()
                if info.pairStatus {
                    text = "Este celular já está pareado com \(info.hostname)."
                } else if info.currentGame != 0 {
                    text = "O PC está transmitindo para outro aparelho. Encerre a transmissão e tente de novo."
                } else {
                    let r = try await PairingManager(http: client, identity: try store.identity()).pair(serverInfo: info, pin: pin)
                    switch r.state {
                    case .paired:
                        if let der = r.serverCertDER { try store.saveCert(ip, der: der) }
                        text = "Pareado com \(info.hostname)."
                    case .pinWrong: text = "PIN incorreto. Confira o PIN digitado no Apollo e tente de novo."
                    case .alreadyInProgress: text = "Outro aparelho está pareando com este PC agora. Tente de novo em instantes."
                    case .failed: text = "O PC recusou o pareamento (etapa: \(r.step))."
                    case .notPaired: text = "Não pareado."
                    }
                }
            } catch NvHTTPError.cancelled {
                text = "Pareamento cancelado."
            } catch is CancellationError {
                text = "Pareamento cancelado."
            } catch {
                text = "Falha no pareamento: \(Self.describe(error))"
            }
            pairing = nil
            busy.remove(ip)
            pairTask = nil
            message = text
            reloadList()
            refresh(ip)
        }
    }

    func cancelPairing() { pairTask?.cancel() }

    /// Desparear: pede ao PC para esquecer este celular e apaga o certificado fixado aqui.
    func unpair(_ ip: String) {
        busy.insert(ip)
        let store = self.store
        Task {
            var text: String
            do {
                try await store.client(for: ip).unpair()
                text = "O PC esqueceu este celular."
            } catch {
                text = "O PC não confirmou o despareamento (\(Self.describe(error))). O certificado foi apagado deste celular mesmo assim."
            }
            do { try store.forgetCert(ip) } catch { text += " Erro ao apagar o certificado: \(error)" }
            busy.remove(ip)
            message = text
            reloadList()
            refresh(ip)
        }
    }

    /// Remover: tira o PC da lista e apaga o certificado fixado (como o Android). O PC continua lembrando o celular
    /// até ser despareado lá ou aqui.
    func remove(_ ip: String) {
        do { try store.removeHost(ip) } catch { message = "Erro ao remover: \(error)" }
        reloadList()
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? NvHTTPError { return e.description }
        if let e = error as? KeychainError { return e.description }
        return "\(error)"
    }
}

struct MoonlightHostsView: View {
    @StateObject private var model = MoonlightModel()

    var body: some View {
        List {
            Section {
                Label("Streaming de vídeo e áudio chega na Fase 6", systemImage: "info.circle")
                Text("Nesta versão você já pode cadastrar o PC, parear com o Apollo pelo PIN e ver a lista de apps. Ainda não dá para transmitir.")
                    .font(.footnote).foregroundColor(.secondary)
                Text("A busca automática de PCs na rede (da versão 0.4 do Android) ainda não foi portada: adicione o PC pelo IP.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("Adicionar PC pelo IP"),
                    footer: Text("No PC, veja o IP em Configurações > Rede e Internet > Wi-Fi > Propriedades (Endereço IPv4). O Apollo precisa estar aberto.")) {
                HStack {
                    TextField("ex.: 192.168.0.10", text: $model.newIP)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).disableAutocorrection(true)
                        .onSubmit { model.add() }
                    Button("Adicionar") { model.add() }
                }
            }
            if let m = model.message {
                Section { Text(m).textSelection(.enabled) }
            }
            Section(header: Text("PCs (\(model.hosts.count))")) {
                if model.hosts.isEmpty { Text("Nenhum PC cadastrado.").foregroundColor(.secondary) }
                ForEach(model.hosts) { h in hostRow(h) }
            }
        }
        .navigationTitle("Moonlight")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshAll() }
        .toolbar { Button { model.refreshAll() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Atualizar") }
        .onAppear { model.refreshAll() }
        .sheet(item: $model.pairing) { p in
            PairingPinView(prompt: p) { model.cancelPairing() }
        }
    }

    @ViewBuilder
    private func hostRow(_ h: MoonlightModel.Host) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(h.name ?? h.ip).font(.headline)
                Spacer()
                Text(statusLabel(h)).font(.caption).foregroundColor(statusColor(h))
            }
            Text(h.ip).font(.caption).foregroundColor(.secondary)
            if case .online(let s) = h.status {
                Text("\(s.looksLikeApollo ? "Apollo/Sunshine" : "Servidor GameStream") \(s.appVersion)" + (s.currentGame != 0 ? " · transmitindo" : ""))
                    .font(.caption2).foregroundColor(.secondary)
            }
            if case .offline(let why) = h.status { Text(why).font(.caption2).foregroundColor(.red) }
            if h.pinnedHere, case .online(let s) = h.status, !s.pairStatus {
                Text("O PC não reconhece mais este celular (Apollo reinstalado ou despareado lá). Pareie de novo.")
                    .font(.caption2).foregroundColor(.orange)
            }
            HStack(spacing: 12) {
                if h.pairedOnServer {
                    NavigationLink("Apps", destination: MoonlightAppsView(ip: h.ip, title: h.name ?? h.ip, store: model.store))
                } else {
                    Button("Parear") { model.startPairing(h.ip) }.disabled(model.busy.contains(h.ip) || h.status == .checking)
                }
                Spacer()
                Menu {
                    Button("Atualizar") { model.refresh(h.ip) }
                    if h.pinnedHere || h.pairedOnServer { Button("Desparear") { model.unpair(h.ip) } }
                    Button("Remover da lista", role: .destructive) { model.remove(h.ip) }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func statusLabel(_ h: MoonlightModel.Host) -> String {
        switch h.status {
        case .unknown: return "—"
        case .checking: return "verificando…"
        case .offline: return "offline"
        case .online(let s): return s.pairStatus ? "pareado" : "não pareado"
        }
    }

    private func statusColor(_ h: MoonlightModel.Host) -> Color {
        switch h.status {
        case .online(let s): return s.pairStatus ? .green : .orange
        case .offline: return .red
        default: return .secondary
        }
    }
}

/// PIN gerado no celular para digitar no Apollo (como o Android, MoonlightActivity.kt:140-160).
struct PairingPinView: View {
    let prompt: MoonlightModel.PairingPrompt
    let onCancel: () -> Void

    var body: some View {
        NavigationView {
            VStack(spacing: 22) {
                Text("Digite este PIN no Apollo").font(.title3)
                Text(prompt.pin).font(.system(size: 54, weight: .bold, design: .monospaced))
                    .accessibilityLabel("PIN \(prompt.pin.map(String.init).joined(separator: " "))")
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. No PC, abra o painel do Apollo: https://localhost:47990")
                    Text("2. Vá em PIN (Pareamento) e digite \(prompt.pin).")
                    Text("3. Dê um nome ao aparelho e confirme. Esta tela fecha sozinha.")
                }
                .font(.callout)
                ProgressView("Aguardando o PIN no PC \(prompt.ip)…")
                Button("Cancelar", role: .cancel) { onCancel() }
            }
            .padding(24)
            .navigationTitle("Parear")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(true)
    }
}

// MARK: - apps

@MainActor
final class MoonlightAppsModel: ObservableObject {
    @Published private(set) var apps: [NvApp] = []
    @Published private(set) var covers: [Int: UIImage] = [:]
    @Published private(set) var loading = false
    @Published var error: String?

    let ip: String
    private let store: MoonlightStore

    init(ip: String, store: MoonlightStore) { self.ip = ip; self.store = store }

    func load() {
        guard !loading else { return }
        loading = true; error = nil
        let store = self.store, ip = self.ip
        Task {
            do {
                let client = try store.client(for: ip)
                let list = try await client.appList()
                apps = list
                loading = false
                for app in list where covers[app.appId] == nil {
                    // Capa: falha numa capa não esconde o app (o Android mostra o nome sem imagem).
                    if let data = try? await client.boxArt(appId: app.appId), let img = UIImage(data: data) {
                        covers[app.appId] = img
                    }
                }
            } catch {
                self.error = MoonlightModel.describe(error)
                loading = false
            }
        }
    }
}

struct MoonlightAppsView: View {
    @StateObject private var model: MoonlightAppsModel
    @State private var selected: NvApp?
    let title: String

    init(ip: String, title: String, store: MoonlightStore) {
        _model = StateObject(wrappedValue: MoonlightAppsModel(ip: ip, store: store))
        self.title = title
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Streaming chega na Fase 6: por enquanto a lista é só para conferir o pareamento e os apps do PC.")
                    .font(.footnote).foregroundColor(.secondary)
                if let e = model.error { Text(e).foregroundColor(.red).textSelection(.enabled) }
                if model.loading { ProgressView("Carregando apps…") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 14) {
                    ForEach(model.apps) { app in
                        Button { selected = app } label: { cover(app) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { model.load() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Atualizar") }
        .refreshable { await model.load() }
        .onAppear { if model.apps.isEmpty { model.load() } }
        .alert(item: $selected) { app in
            Alert(title: Text(app.appName),
                  message: Text("Abrir e transmitir apps chega na Fase 6. Nada foi iniciado no PC."),
                  dismissButton: .default(Text("OK")))
        }
    }

    private func cover(_ app: NvApp) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.25))
                if let img = model.covers[app.appId] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundColor(.secondary)
                }
            }
            .frame(width: 104, height: 146)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(app.appName).font(.caption).lineLimit(2).multilineTextAlignment(.center)
        }
    }
}
