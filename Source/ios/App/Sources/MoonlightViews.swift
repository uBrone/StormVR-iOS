import StormCore
import StormStreaming
import SwiftUI
import UIKit

/// Moonlight/Apollo: PCs por IP, pareamento real por PIN, lista de apps com capas (Fase 3) e transmissão em tela
/// cheia (Fase 6, `StreamScreen`).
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
        /// O que o último serverinfo disse sobre o certificado fixado (mudou? o PC ainda reconhece o celular?).
        var trust: NvHTTPClient.PinnedTrust = .notPinned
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
    /// Pedido de confirmação antes de apagar o pareamento local (o PC continua lembrando o celular).
    @Published var confirmLocalForget: LocalForget?

    struct LocalForget: Identifiable {
        let ip: String
        let alsoRemoveFromList: Bool
        var id: String { ip + (alsoRemoveFromList ? "/remove" : "/forget") }
    }

    let store: MoonlightStore
    private var pairTask: Task<Void, Never>?

    /// Busca automática (mDNS `_nvstream._tcp`). A entrada manual de IP continua disponível.
    @Published private(set) var discovered: [PCDiscovery.Found] = []
    @Published private(set) var discoveryNote: String?
    private var discovery: PCDiscovery?

    func startDiscovery() {
        guard discovery == nil else { return }
        let d = PCDiscovery()
        d.onChange = { [weak self] l in Task { @MainActor [weak self] in self?.discovered = l; self?.discoveryNote = nil } }
        d.onError = { [weak self] why in Task { @MainActor [weak self] in self?.discoveryNote = why } }
        discovery = d
        d.start()
    }

    func stopDiscovery() {
        discovery?.stop()
        discovery = nil
    }

    func add(discovered f: PCDiscovery.Found) {
        guard let ip = f.address else { return }
        newIP = ip
        add()
    }

    func isListed(_ ip: String?) -> Bool { ip.map { ip in hosts.contains { $0.ip == ip } } ?? false }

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
        guard !ip.contains(" "), !ip.contains(","), !ip.contains("/"), MoonlightStore.splitHostPort(ip) != nil else {
            message = "Endereço inválido: \(ip). Use o IP (ex.: 192.168.0.10) ou IP:porta (ex.: 192.168.0.10:48989)."; return
        }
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
            var trust = NvHTTPClient.PinnedTrust.notPinned
            do {
                let client = try store.client(for: ip)
                let info = try await client.serverInfo(likelyOnline: false)
                trust = client.lastTrust
                store.setLastKnownName(ip, info.hostname)
                status = .online(info)
            } catch {
                status = .offline(Self.describe(error))
            }
            update(ip) {
                $0.status = status
                $0.trust = trust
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

    /// Desparear NO PC (revogação remota, como o Moonlight oficial): confere, pede `/unpair` e confere de novo.
    /// Só apaga o pareamento deste celular quando o PC confirmou que já não reconhece o celular. Se o servidor não
    /// tem `/unpair` (Apollo/Sunshine), NADA é apagado aqui e o usuário recebe o caminho no painel do PC.
    func unpair(_ ip: String) {
        busy.insert(ip)
        let store = self.store
        Task {
            var text: String
            do {
                let client = try store.client(for: ip)
                let outcome = await client.revokeThisClient()
                text = PairingGuidance.unpairMessage(outcome, deviceName: NvHTTPClient.deviceModel())
                if PairingGuidance.clearsLocalPairing(outcome) {
                    try store.forgetCert(ip)
                    text += " O pareamento também foi apagado deste celular."
                }
            } catch {
                text = "Erro: \(Self.describe(error)). Nada foi alterado."
            }
            busy.remove(ip)
            message = text
            reloadList()
            refresh(ip)
        }
    }

    /// Apagar o pareamento SÓ neste celular (o PC continua listando o aparelho até ser removido no painel dele).
    /// Não toca na identidade do celular nem nos outros PCs.
    func forgetLocally(_ ip: String) {
        do {
            try store.forgetCert(ip)
            message = "Pareamento apagado só neste celular. O PC ainda lista este aparelho; remova-o no painel do Apollo se quiser revogar o acesso."
        } catch { message = "Erro ao apagar o pareamento: \(Self.describe(error))" }
        reloadList()
        refresh(ip)
    }

    /// Remover: tira o PC da lista e apaga o certificado fixado dele (como o Android). Os outros PCs e a identidade
    /// do celular não mudam. O PC continua lembrando o celular até ser removido no painel dele.
    func remove(_ ip: String) {
        do { try store.removeHost(ip) } catch { message = "Erro ao remover: \(Self.describe(error))" }
        reloadList()
    }

    func requestRemove(_ h: Host) {
        if h.pinnedHere { confirmLocalForget = LocalForget(ip: h.ip, alsoRemoveFromList: true) } else { remove(h.ip) }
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
            StreamQualitySection(store: model.store)
            TvRoomSection(store: model.store)
            Section(header: Text("PCs encontrados na rede"),
                    footer: Text("Busca automática do Apollo/Sunshine na rede local (Bonjour). Se nada aparecer: o Apollo precisa estar aberto, o celular na mesma rede e a permissão de Rede Local ativada. Pelo cabo (Acesso Pessoal), se o PC não aparecer, adicione pelo IP.")) {
                if model.discovered.isEmpty {
                    HStack { ProgressView(); Text("Procurando…").foregroundColor(.secondary) }
                }
                ForEach(model.discovered) { f in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(f.serviceName)
                            Text(f.address ?? "descobrindo o IP…").font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        if model.isListed(f.address) {
                            Text("na lista").font(.caption).foregroundColor(.secondary)
                        } else {
                            Button("Adicionar") { model.add(discovered: f) }.disabled(f.ipv4 == nil)
                        }
                    }
                }
                if let n = model.discoveryNote { Text(n).font(.footnote).foregroundColor(.orange) }
            }
            Section(header: Text("Adicionar PC pelo IP"),
                    footer: Text("No PC, veja o IP em Configurações > Rede e Internet > Wi-Fi > Propriedades (Endereço IPv4). O Apollo precisa estar aberto. Se o Apollo usa outra porta, digite IP:porta.")) {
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
        .onAppear { model.refreshAll(); model.startDiscovery() }
        .onDisappear { model.stopDiscovery() }
        .sheet(item: $model.pairing) { p in
            PairingPinView(prompt: p) { model.cancelPairing() }
        }
        .alert(item: $model.confirmLocalForget) { f in
            Alert(title: Text(f.alsoRemoveFromList ? "Remover o PC da lista?" : "Apagar o pareamento só neste celular?"),
                  message: Text((f.alsoRemoveFromList ? "O pareamento com este PC também será apagado deste celular. " : "")
                                + "Isso NÃO revoga o acesso no PC: o Apollo continua listando este aparelho até você apagá-lo em "
                                + "Pareamento por PIN > Gerenciamento de Dispositivos. Os outros PCs não são afetados."),
                  primaryButton: .destructive(Text(f.alsoRemoveFromList ? "Remover" : "Apagar")) {
                      if f.alsoRemoveFromList { model.remove(f.ip) } else { model.forgetLocally(f.ip) }
                  },
                  secondaryButton: .cancel())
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
                Text("\(s.looksLikeApollo ? "Apollo" : "Sunshine ou outro servidor GameStream") \(s.appVersion)" + (s.currentGame != 0 ? " · transmitindo" : ""))
                    .font(.caption2).foregroundColor(.secondary)
            }
            if case .offline(let why) = h.status { Text(why).font(.caption2).foregroundColor(.red) }
            if h.pinnedHere, case .online(let s) = h.status, !s.pairStatus {
                Text(PairingGuidance.trustWarning(h.trust))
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
                    if h.pinnedHere {
                        Button("Desparear no PC") { model.unpair(h.ip) }
                        Button("Apagar pareamento só neste celular", role: .destructive) {
                            model.confirmLocalForget = MoonlightModel.LocalForget(ip: h.ip, alsoRemoveFromList: false)
                        }
                    }
                    Button("Remover da lista", role: .destructive) { model.requestRemove(h) }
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
    let store: MoonlightStore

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
                Text("Toque num app para transmitir em tela cheia. No menu ■: encerrar a sessão, só sair, modo do mouse e estatísticas.")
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
        .fullScreenCover(item: $selected) { app in
            if let client = try? model.store.client(for: model.ip) {
                StreamScreen(client: client, app: app, store: model.store)     // como no original: o Modo PC abre pelo "Abrir rastreamento 6DoF"
            } else {
                Text("Não foi possível abrir a identidade deste aparelho (Keychain).").padding()
            }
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

/// Qualidade da transmissão (MoonlightStore.java: mesmas chaves e padrões do Android).
/// "TV da Sala 3D (modo TV)" do MoonlightActivity: app aberto pela peça Moonlight da telona e "perguntar o app".
struct TvRoomSection: View {
    let store: MoonlightStore
    @State private var app = "Desktop"
    @State private var ask = true
    @State private var audio = true
    @State private var names: [String] = []
    @State private var choosing = false
    @State private var hostIPs: [String] = []
    @State private var choosingHost = false
    @State private var msg = ""

    var body: some View {
        Section(header: Text("TV da Sala 3D (modo TV)")) {
            Button("App aberto na TV: \(app)  (tocar para trocar)") { chooseApp() }
            Button("Áudio também no PC: " + (audio ? "LIGADO" : "desligado")) { audio.toggle(); store.localAudio = audio }
            Button("Perguntar o app ao abrir na Sala 3D: " + (ask ? "SIM" : "não (abre o app acima)")) { ask.toggle(); store.askApp = ask }
            if !msg.isEmpty { Text(msg).font(.footnote).foregroundColor(.secondary) }
        }
        .onAppear { app = store.tvApp; ask = store.askApp; audio = store.localAudio }
        .confirmationDialog("App para a TV da Sala 3D", isPresented: $choosing, titleVisibility: .visible) {
            ForEach(names, id: \.self) { n in Button(n) { store.tvApp = n; app = n } }
        }
        .confirmationDialog("Em qual PC conectar?", isPresented: $choosingHost, titleVisibility: .visible) {
            ForEach(hostIPs, id: \.self) { ip in
                Button(store.lastKnownName(ip).map { "\($0) (\(ip))" } ?? ip) { loadApps(ip) }
            }
        }
    }

    /// `chooseTvApp`: lista os apps do PC pareado. Divergência aprovada (2026-12-08): o Android usa sempre o primeiro PC
    /// pareado; aqui, com mais de um, pergunta antes qual PC.
    private func chooseApp() {
        let ips = store.pairedHosts()
        guard let first = ips.first else { msg = "Pareie um PC primeiro."; return }
        if ips.count > 1 { hostIPs = ips; choosingHost = true; return }
        loadApps(first)
    }

    private func loadApps(_ ip: String) {
        msg = "Buscando apps de \(ip)..."
        Task { @MainActor in
            do {
                let list = try await store.client(for: ip).appList().map { $0.appName }
                msg = list.isEmpty ? "Nenhum app no PC." : ""
                names = list
                choosing = !list.isEmpty
            } catch { msg = "Erro: \((error as? NvHTTPError)?.description ?? error.localizedDescription)" }
        }
    }
}

/// "Qualidade da transmissão" do MoonlightActivity (`refreshQuality`): os mesmos botões, opções e textos.
struct StreamQualitySection: View {
    let store: MoonlightStore
    @State private var tick = 0                                       // redesenha os textos depois de cada toque

    /// Resolução nativa deste celular (deitado, números pares), a última opção do original.
    static var phoneRes: (Int, Int) {
        let b = UIScreen.main.nativeBounds
        let w = Int(max(b.width, b.height)), h = Int(min(b.width, b.height))
        return (w - w % 2, h - h % 2)
    }
    static var resOptions: [(Int, Int)] {
        var o: [(Int, Int)] = [(1280, 720), (1920, 1080), (2560, 1440)]
        if !o.contains(where: { $0 == phoneRes }) { o.append(phoneRes) }
        return o
    }
    private static let mouseNames = ["ABSOLUTO (o dedo é o cursor)", "TOUCHPAD (arrastar move o cursor)", "TOQUE nativo (multitoque no PC)"]
    private static let ptrNames = ["MOUSE (gatilho = clique, GRIP = botão direito)", "TOQUE (multitoque no PC)"]

    var body: some View {
        Section(header: Text("Qualidade da transmissão")) {
            let _ = tick
            Button("Resolução: \(store.width)×\(store.height)" + (store.width == Self.phoneRes.0 && store.height == Self.phoneRes.1 ? "  (nativa do celular)" : "")) {
                let o = Self.resOptions, i = o.firstIndex { $0 == (store.width, store.height) } ?? -1
                let n = o[(i + 1) % o.count]; store.setResolution(n.0, n.1); tick += 1
            }
            Button("Tela: " + (store.fill ? "preencher tudo (pode esticar)" : "manter proporção 16:9 (barras pretas)")) { store.fill.toggle(); tick += 1 }
            Button("Mouse na tela cheia: " + Self.mouseNames[min(max(store.mouseMode, 0), 2)]) { store.mouseMode = (store.mouseMode + 1) % 3; tick += 1 }
            Button("Gamepad do celular → PC (tela cheia): " + (store.padToPc ? "LIGADO" : "desligado") + "  (Start 2x alterna)") { store.padToPc.toggle(); tick += 1 }
            Button("Telona (Sala 3D): " + (store.ptrSame ? "mesmo modo nos DOIS controles" : "modo diferente em CADA controle")) { store.ptrSame.toggle(); tick += 1 }
            Button((store.ptrSame ? "Os dois controles: " : "Controle ESQUERDO: ") + Self.ptrNames[store.ptrMode(0)]) { store.setPtrMode(0, 1 - store.ptrMode(0)); tick += 1 }
            if !store.ptrSame {
                Button("Controle DIREITO: " + Self.ptrNames[store.ptrMode(1)]) { store.setPtrMode(1, 1 - store.ptrMode(1)); tick += 1 }
            }
            Button("Quadros por segundo: \(store.fps)") {
                let o = [30, 60, 90, 120], i = o.firstIndex(of: store.fps) ?? -1
                store.setFps(o[(i + 1) % o.count]); tick += 1
            }
            Button("Taxa de bits: \(store.bitrateKbps / 1000) Mbps") {
                let o = [10000, 20000, 40000, 80000], i = o.firstIndex(of: store.bitrateKbps) ?? -1
                store.setBitrateKbps(o[(i + 1) % o.count]); tick += 1
            }
        }
    }
}
