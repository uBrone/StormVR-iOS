import GameController
import MetalKit
import StormCore
import StormInput
import StormRender
import StormSaber
import StormStreaming
import StormTracking
import SwiftUI
import UIKit
import simd

/// Ajustes da Sala VR (SharedPreferences "vrroom" do Android: mesmas chaves; largura, distância e curva da telona não são salvas, como lá).
struct VRPrefs {
    private let d = UserDefaults(suiteName: "vrroom") ?? .standard
    struct Values {
        var optics = VROptics()
        var screen = VRScreen()
        var fsFill = false, sbs = false, dwell = false
        var tolPct: Float = 50
        var clickFreezeMs: Double = 120
        /// Previsão da rotação ao desenhar (ms): `Prefs.predictionMs` do Android, padrão 30.
        var predMs: Int = 30
        /// Dedos na tela como controles (`fingerctl`, padrão ligado no Android).
        var fingerCtl = true
        /// "MODO PC (SteamVR)": envia cabeça e mãos ao driver (`pcmode`, padrão desligado).
        var pcMode = false
        /// Controles ESP32/celular: trocar mãos (`swap`), inverter o apontar (`iy`, `ip`).
        var swap = false, invYaw = false, invPitch = false
        /// 6DoF assistido pelo acelerômetro (`imupos`, padrão ligado).
        var imuPos = true
        /// Suavização da bolinha da pinça (`pinchsmooth`, 0..1, padrão 0,5).
        var pinchSmooth: Float = 0.5
        /// Fonte do 6DoF das mãos (`hsrc`): 0 = mãos (câmera), 1 = controle com bolinhas (prévia).
        var handSource = 0
        /// Bolinhas: a mão que o controle ocupa (`dleft`) e o tamanho da TELA do celular-controle em mm (`dscrw`, `dscrh`).
        var dotsLeft = false
        var dotsScreenW: Float = 71, dotsScreenH: Float = 153
        static let predOptions = [0, 15, 22, 30, 40, 60]
    }
    private func f(_ k: String, _ def: Float) -> Float { d.object(forKey: k) == nil ? def : d.float(forKey: k) }
    func load() -> Values {
        var v = Values()
        v.optics.ipdMm = f("ipd", 64); v.optics.sepMm = f("sep", 0); v.optics.fovDeg = f("fov", 90)
        v.optics.k1 = f("k1", 0); v.optics.k2 = f("k2", 0); v.optics.clamp()
        // largura, distância e curva NÃO são salvas (como no Android: voltam a 3,6 m, 3,0 m e curva ao abrir a Sala)
        v.screen.az = min(max(f("scraz", 0), -180), 180); v.screen.el = min(max(f("screl", 0), -80), 80)
        v.screen.yaw = min(max(f("scryaw", 0), -180), 180); v.screen.pitch = min(max(f("scrpitch", 0), -180), 180)
        v.screen.roll = min(max(f("scrroll", 0), -180), 180)
        v.fsFill = d.bool(forKey: "fsfill"); v.sbs = d.bool(forKey: "sbs"); v.dwell = d.bool(forKey: "dwell")
        v.tolPct = Float(d.object(forKey: "tol") == nil ? 50 : min(max(d.integer(forKey: "tol"), 0), 100))
        v.clickFreezeMs = Double(d.object(forKey: "clickfreeze") == nil ? 120 : min(max(d.integer(forKey: "clickfreeze"), 0), 400))
        v.predMs = d.object(forKey: "predms") == nil ? 30 : min(max(d.integer(forKey: "predms"), 0), 80)
        v.fingerCtl = d.object(forKey: "fingerctl") == nil ? true : d.bool(forKey: "fingerctl")
        v.pcMode = d.bool(forKey: "pcmode")
        v.swap = d.bool(forKey: "swap"); v.invYaw = d.bool(forKey: "iy"); v.invPitch = d.bool(forKey: "ip")
        v.imuPos = d.object(forKey: "imupos") == nil ? true : d.bool(forKey: "imupos")
        v.pinchSmooth = min(max(f("pinchsmooth", 0.5), 0), 1)
        v.handSource = min(max(d.integer(forKey: "hsrc"), 0), 1); v.dotsLeft = d.bool(forKey: "dleft")
        v.dotsScreenW = min(max(f("dscrw", 71), 40), 120); v.dotsScreenH = min(max(f("dscrh", 153), 80), 220)
        return v
    }
    func save(_ v: Values) {
        d.set(v.optics.ipdMm, forKey: "ipd"); d.set(v.optics.sepMm, forKey: "sep"); d.set(v.optics.fovDeg, forKey: "fov")
        d.set(v.optics.k1, forKey: "k1"); d.set(v.optics.k2, forKey: "k2")
        d.set(v.screen.az, forKey: "scraz"); d.set(v.screen.el, forKey: "screl")
        d.set(v.screen.yaw, forKey: "scryaw"); d.set(v.screen.pitch, forKey: "scrpitch"); d.set(v.screen.roll, forKey: "scrroll")
        d.set(v.fsFill, forKey: "fsfill"); d.set(v.sbs, forKey: "sbs"); d.set(v.dwell, forKey: "dwell")
        d.set(Int(v.tolPct), forKey: "tol"); d.set(Int(v.clickFreezeMs), forKey: "clickfreeze")
        d.set(v.predMs, forKey: "predms"); d.set(v.fingerCtl, forKey: "fingerctl"); d.set(v.pcMode, forKey: "pcmode")
        d.set(v.swap, forKey: "swap"); d.set(v.invYaw, forKey: "iy"); d.set(v.invPitch, forKey: "ip")
        d.set(v.imuPos, forKey: "imupos"); d.set(v.pinchSmooth, forKey: "pinchsmooth")
        d.set(v.handSource, forKey: "hsrc"); d.set(v.dotsLeft, forKey: "dleft")
        d.set(v.dotsScreenW, forKey: "dscrw"); d.set(v.dotsScreenH, forKey: "dscrh")
    }
}

/// Opções que no original valem só enquanto a Sala está aberta e voltam ao padrão a cada abertura (`VrState`: stereo,
/// curved, handsOn, handLasers, twoHands, lite, passthrough). A curva fica em `VRPrefs.Values.screen`, que também não salva.
struct VRSessionOptions {
    var stereo = true, handsOn = true, handLasers = true, twoHands = false, lite = false, passthrough = false
}

/// Ponte das ações da sala para o app da telona: Home, navegador ou PC (sem isolamento de ator: thread principal).
final class VRRoomBridge: VRRoomSink {
    let input: VRScreenInput
    var onToolbar: ((VRToolbarLayout.Button) -> Void)?
    /// Peça da Home escolhida (`TvHome.onOpen`).
    var onTile: ((VRTvApp) -> Void)?
    var browser: VRBrowser?
    /// App mostrado na telona (`tvApp`): só ele recebe os toques.
    var app = VRTvApp.home { didSet { webOwner = -1; homeDown = [nil, nil] } }
    /// PC transmitindo e na telona (`moonLive`): o teclado vai para ele; fora disso, para o navegador.
    var moonLive: () -> Bool = { false }
    private var homeDown: [VRTvApp?] = [nil, nil]
    /// Toques que ficam no painel do Moonlight (seletor de app, "■ Encerrar sessão"): true = não vão ao PC.
    var paneDown: ((Int, Float, Float) -> Bool)?
    var paneMove: ((Int, Float, Float) -> Bool)?
    var paneUp: ((Int, Float, Float) -> Bool)?
    /// Toques no StormSaber da telona (menus e botões do canto, como toques nas Views do StormSaberPane).
    var saberDown: ((Int, Float, Float) -> Bool)?
    var saberMove: ((Int, Float, Float) -> Bool)?
    var saberUp: ((Int, Float, Float) -> Bool)?
    /// Teclado digitando no campo de URL (`kbTargetUrl` do Android).
    var urlEditing = false
    private(set) var urlBuffer = ""
    var onURLText: ((String) -> Void)?
    var onURLGo: ((String) -> Void)?
    init(input: VRScreenInput) { self.input = input }
    private var web: VRBrowser? { app == .browser ? browser : nil }
    private var pc: Bool { app == .moonlight }
    /// No navegador só um ponteiro por vez (o primeiro que encostou), como o mouse do MoonlightPane.
    private var webOwner = -1
    func pointerDown(_ k: Int, u: Float, v: Float) {
        if let w = web { if webOwner == -1 { webOwner = k; w.pointerDown(u: u, v: v) } }
        else if pc { if paneDown?(k, u, v) != true { input.pointerDown(k, u: u, v: v) } }
        else if app == .home { homeDown[k == 0 ? 0 : 1] = VRTvHome.tileAt(u: u, v: v) }
        else if app == .saber { _ = saberDown?(k, u, v) }
    }
    func pointerMove(_ k: Int, u: Float, v: Float) {
        if let w = web { if webOwner == k { w.pointerMove(u: u, v: v) } }
        else if pc { if paneMove?(k, u, v) != true { input.pointerMove(k, u: u, v: v) } }
        else if app == .saber { _ = saberMove?(k, u, v) }
    }
    func pointerUp(_ k: Int, u: Float, v: Float) {
        if let w = web { if webOwner == k { webOwner = -1; w.pointerUp(u: u, v: v) } }
        else if pc { if paneUp?(k, u, v) != true { input.pointerUp(k, u: u, v: v) } }
        else if app == .home {
            // clique de view do Android: soltar em cima da mesma peça em que encostou
            let i = k == 0 ? 0 : 1, a = homeDown[i]
            homeDown[i] = nil
            if let a = a, VRTvHome.tileAt(u: u, v: v) == a { onTile?(a) }
        }
        else if app == .saber { _ = saberUp?(k, u, v) }
    }
    func hover(u: Float, v: Float) { if let w = web { w.hover(u: u, v: v) } else if pc { input.hover(u: u, v: v) } }
    func scroll(up: Bool) { if let w = web { w.scroll(up: up) } else if pc { input.scroll(up: up) } }
    func typeText(_ s: String) {
        if urlEditing { urlBuffer += s; onURLText?(urlBuffer) } else if moonLive() { input.text(s) } else { browser?.text(s) }
    }
    func virtualKey(_ vk: Int) {
        if urlEditing {
            switch vk {
            case 0x08: if !urlBuffer.isEmpty { urlBuffer.removeLast() }; onURLText?(urlBuffer)
            case 0x0D: let t = urlBuffer; urlEditing = false; onURLGo?(t)
            default: break
            }
        } else if moonLive() { input.vk(vk) } else { browser?.vk(vk) }
    }
    func startURL() { urlBuffer = ""; urlEditing = true; onURLText?("") }
    func toolbar(_ b: VRToolbarLayout.Button) { onToolbar?(b) }
    func gripRight(_ k: Int, pressed: Bool, u: Float, v: Float) { if pc { input.gripRight(k, pressed: pressed, u: u, v: v) } }
}

/// Quadros da câmera para o passthrough (consumidor da câmera compartilhada: sem segunda captura).
/// Também mede o atraso da câmera (captura → chegada) como `VrRenderer.arLatNs` do Android: média 0,8/0,2, aceito
/// entre 3 e 250 ms, começa em 45 ms. A Sala usa esse atraso para girar a cena com a rotação do instante da imagem.
final class VRPassthroughFeed: CameraFrameConsumer {
    weak var renderer: VRRenderer?
    var isBusy: Bool { false }
    private let lock = NSLock()
    private var latency = 0.045, lastFrame = 0.0

    func consume(_ frame: CameraFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        let lat = now - frame.timestamp
        lock.lock()
        if lat >= 0.003 && lat <= 0.25 { latency = 0.8 * latency + 0.2 * lat }
        lastFrame = now
        lock.unlock()
        let k = frame.intrinsics
        let fy = k.map { Float($0.columns.1.y) } ?? 0
        let c = k.map { SIMD2(Float($0.columns.2.x), Float($0.columns.2.y)) } ?? SIMD2(-1, -1)
        renderer?.setCamera(frame.pixelBuffer, flip180: frame.orientation == .down, fy: fy, center: c)
    }

    /// Instante cuja rotação combina com a imagem na tela (`VrRenderer.updateHead`: agora − atraso − 12 ms), ou nil
    /// se não chega quadro há mais de 200 ms (aí a cena usa a rotação atual).
    func syncTime(now: Double) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard lastFrame > 0, now - lastFrame < 0.2 else { return nil }
        return now - latency - 0.012
    }
}

/// Gamepad lido a cada quadro (tabela única do Android: `padButton`; duplo Start alterna o modo PC).
final class VRGamepad {
    private(set) var cur = PadState()
    private(set) var prev = PadState()
    var connected: Bool { GamepadReader.connected }
    func poll() { prev = cur; cur = GamepadReader.read() }
    var moonlightButtons: Int32 { cur.moonlightButtons }
}

/// Uma sessão VR completa: rastreamento (cabeça + mãos, envio ao SteamVR), transmissão (vídeo + áudio + entrada),
/// interação da sala e desenho. Um dono só para tudo: começa junto e termina junto (sem câmera, socket ou stream sobrando).
@MainActor
final class VRSessionModel: ObservableObject {
    enum Kind { case room, pc }

    @Published var status = "Conectando…"
    @Published var menu = false
    @Published var prefsV: VRPrefs.Values
    /// Opções da abertura (painel inicial e barra).
    @Published var sess = VRSessionOptions()
    /// Na VR (true) ou no painel inicial (false), como `vrMode` do original.
    @Published private(set) var inVR = false
    /// Endereço do campo "Navegador" do painel (`urlField`, começa no Google a cada abertura).
    @Published var urlField = "https://www.google.com"
    @Published var info = ""
    @Published var fullscreen = false
    @Published var padToPC = false
    @Published var toast: String?

    let kind: Kind
    /// `trackSession` (EXTRA_TRACK_ONLY, "Abrir rastreamento 6DoF"): a Sala em tela cheia com o Moonlight na telona e
    /// o Modo PC ligado; Voltar fecha.
    let trackSession: Bool
    let mtkView = VRTouchMTKView(frame: .zero, device: nil)
    let room = VRRoomController()
    private(set) var renderer: VRRenderer?
    /// Transmissão do PC na telona. O `StreamSession` não recomeça depois de parado: cada abertura do Moonlight usa um novo.
    private(set) var stream: StreamSession?
    private var streamOpen = false
    /// Modo PC: PC e app escolhidos na tela Moonlight. A Sala não tem: a peça Moonlight escolhe (`VRTvMoonlight`).
    private let fixedPC: (client: NvHTTPClient, app: NvApp)?
    /// Moonlight dentro da telona (`MoonlightPane`).
    private let tvMoon: VRTvMoonlight
    /// StormSaber na telona (`StormSaberPane` com `handleTouch = false`).
    private let tvSaber: VRTvSaber
    private(set) var tracking: HeadTrackingSession?
    private let settings = StormSettings()
    private let store: MoonlightStore
    private let sink = NativeInputSink()
    let screenInput: VRScreenInput
    private let bridge: VRRoomBridge
    private let feed = VRPassthroughFeed()
    private let pad = VRGamepad()
    /// Dedos na tela como mira (`fAim = FingerAim(40f, 28f)` do VrRoomActivity).
    let fAim = FingerAim(yawRange: 40, pitchRange: 28)
    /// Dedos valem na Sala (não no Modo PC nem em tela cheia).
    var fingersActive: Bool { kind == .room && !fullscreen && prefsV.fingerCtl }
    private var timer: Timer?
    private let prefs = VRPrefs()
    private var stopped = false
    private var lastFrame = ProcessInfo.processInfo.systemUptime
    private var lastStart = 0.0
    private var hatNext = 0.0
    private var browser: VRBrowser?
    /// App na telona (`tvApp`): a Sala abre na Home; o Modo PC, direto no Moonlight.
    @Published private(set) var tvApp = VRTvApp.home
    var browserOn: Bool { tvApp == .browser }
    private let videoGate = VideoGate()
    private let tvConv = NV12Converter(width: VRTvHome.w, height: VRTvHome.h)
    private lazy var homeFrame = VRTvHome.render(tvConv)
    private var hubHave = [false, false], hubYaw0: [Float] = [0, 0], hubSY: [Float] = [0, 0], hubSP: [Float] = [0, 0]
    let landscape: HeadsetLandscape

    init(kind: Kind, store: MoonlightStore, pc: (client: NvHTTPClient, app: NvApp)? = nil, trackSession: Bool = false) {
        self.kind = kind
        self.trackSession = trackSession
        self.store = store
        fixedPC = pc
        tvMoon = VRTvMoonlight(store: store)
        tvSaber = VRTvSaber()
        let p = VRPrefs().load()
        prefsV = p
        landscape = HeadsetLandscape(rawValue: StormSettings().orientation) ?? .default
        screenInput = VRScreenInput(streamWidth: store.width, streamHeight: store.height)
        screenInput.ptrSame = store.ptrSame
        screenInput.ptrMode = [store.ptrMode(0), store.ptrMode(1)]
        bridge = VRRoomBridge(input: screenInput)
        screenInput.sink = sink; screenInput.keys = sink
        room.sink = bridge
        renderer = VRRenderer(view: mtkView, room: room)
        renderer?.mode = kind == .pc ? .fullscreen : .room
        fullscreen = kind == .pc
        feed.renderer = renderer
        let scale = Float(UIScreen.main.nativeScale)
        renderer?.pixelsPerMm = 163 * scale / 25.4                    // ~163 pt por polegada nos iPhones (aproximação)
        mtkView.preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
        applyPrefs()
        tvMoon.renderer = renderer
        tvMoon.begin = { [weak self] c, a in self?.beginStream(c, a) }
        tvMoon.stopSession = { [weak self] in self?.closeStream() }
        tvMoon.endSession = { [weak self] done in self?.endStream(done) }
        tvMoon.onExit = { [weak self] in self?.showTv(.home) }
        let saberPane = tvSaber
        let r0 = renderer
        tvSaber.onFrame = { pb in r0?.setVideo(pb) }
        bridge.saberDown = { k, u, v in saberPane.pointerDown(k, u: u, v: v) }
        bridge.saberMove = { k, u, v in saberPane.pointerMove(k, u: u, v: v) }
        bridge.saberUp = { k, u, v in saberPane.pointerUp(k, u: u, v: v) }
        let pane = tvMoon
        bridge.paneDown = { k, u, v in pane.pointerDown(k, u: u, v: v) }
        bridge.paneMove = { k, u, v in pane.pointerMove(k, u: u, v: v) }
        bridge.paneUp = { k, u, v in pane.pointerUp(k, u: u, v: v) }
        screenInput.onMessage = { [weak self] m in DispatchQueue.main.async { self?.toast = m } }
        bridge.onToolbar = { [weak self] b in self?.toolbarAction(b) }
        bridge.onTile = { [weak self] a in self?.showTv(a) }
        bridge.moonLive = { [weak self] in self.map { $0.tvApp == .moonlight && $0.stream?.currentState == .streaming } ?? false }
        room.onPadAction = { [weak self] b in self?.padAction(b) }
        ControllerHub.shared.swapHands = prefsV.swap
        renderer?.inputProvider = { [weak self] in self?.frame() ?? VRFrameInput() }
    }

    private func wire(_ s: StreamSession) {
        let r = renderer
        let gate = videoGate
        s.onFrame = { pb in if gate.moonlight { r?.setVideo(pb) } }
        s.onState = { [weak self, weak s] st in DispatchQueue.main.async { if let self = self, s === self.stream { self.apply(st) } } }
    }

    private func makeTracking() -> HeadTrackingSession {
        let trackHost = settings.host.trimmingCharacters(in: .whitespaces)       // `prefs.host`: o IP da tela inicial
        let hands: HeadTrackingSession.Config.Hands? = sess.handsOn
            ? .init(tracker: .init(maxHands: sess.twoHands ? 2 : 1, maxFps: settings.handMaxFps, handScale: settings.handScale),
                    sendPos: settings.sendHandPos, sendPinch: settings.sendHandPinch)
            : nil
        var c = HeadTrackingSession.Config(host: trackHost, headPort: UInt16(clamping: settings.port), deviceId: settings.deviceId,
                                           mode: settings.sixDof ? .sixDoF : .threeDoF, landscape: landscape,
                                           rateHz: min(max(settings.rateHz, 50), 120), hands: hands)   // headHz = rateHz.coerceIn(50, 120)
        c.cameraAlways = kind == .room && sess.passthrough
        c.useAccelerometer = prefsV.imuPos
        c.sendToPC = pcModeOn && !trackHost.isEmpty
        return HeadTrackingSession(config: c)
    }

    /// `state.pcMode`: ligado no `trackSession` (e no antigo Modo PC do Moonlight); na Sala, a opção salva.
    private var pcModeOn: Bool { kind == .pc || trackSession || prefsV.pcMode }

    private func startTracking() {
        guard let t = tracking else { return }
        if let e = t.start() { status = "Rastreamento: \(e)" }
        // `startPcLink`: sem IP avisa e não envia; com IP avisa para onde vai
        else if pcModeOn {
            let h = settings.host.trimmingCharacters(in: .whitespaces)
            toast = h.isEmpty ? "Modo PC: defina o IP do PC na tela inicial do StormVR." : "Modo PC: enviando cabeça e mãos para \(h)"
        }
        t.setExtras(leanOn: settings.leanOn, leanCm: settings.leanCm, baroOn: settings.baroOn, baroGain: settings.baroGain, send: settings.extrasToSteam)
        t.cameraHub?.add(feed)
        t.handTracker?.dots = dotsSettings
        // `enterVr`: na sala sempre; em tela cheia + Modo PC só se for reenviar os controles Bluetooth ao PC
        if kind == .room && (!fullscreen || BtForward.preference) { ControllerHub.shared.start() }
        updateToggles()
    }

    /// Opções que precisam de outra configuração de câmera (6DoF, mãos, 2 mãos, câmera) recriam o rastreamento.
    private func restartTracking() {
        tracking?.stop(reason: "mudança de opção na Sala VR")
        tracking = makeTracking()
        startTracking()
    }

    private func updateToggles() {
        var t = Set<VRToolbarLayout.Button>()
        if settings.sixDof { t.insert(.dof) }
        if sess.handsOn { t.insert(.hands) }
        if sess.twoHands { t.insert(.twoHands) }
        if sess.lite { t.insert(.lite) }
        if sess.passthrough { t.insert(.camera) }
        room.toggles = t
    }

    /// Estados da transmissão: na Sala viram as mensagens da telona (`MoonlightPane.onStatus/onStarted/onEnded`);
    /// no Modo PC, o aviso na tela.
    private func apply(_ s: StreamSession.State) {
        guard streamOpen else { return }                             // fechada de propósito: sem aviso
        switch s {
        case .starting(let m): if kind == .room { tvMoon.onStatus(m) } else { status = m }
        case .streaming: if kind == .room { tvMoon.onStarted() } else { status = "" }
        case .ended(let code, let m):
            screenInput.releaseAll()
            streamOpen = false
            padToPC = false
            if kind == .room { tvMoon.onEnded(code: code, message: m) }
            else { status = "Transmissão encerrada" + (code != 0 ? " (erro \(code))" : "") + (m.isEmpty ? "" : "\n\(m)") }
        case .idle: break
        }
    }

    /// Sala: fica no painel inicial até "ENTRAR NO MODO VR" / "TELA CHEIA". Modo PC (`trackSession`): telona em tela
    /// cheia com o Moonlight direto.
    func start() {
        mtkView.isPaused = true
        if kind == .pc { tvApp = .moonlight; bridge.app = .moonlight; enterVr(fullscreen: true); openMoonlight() }
        else if trackSession { status = ""; enterVr(fullscreen: true) }    // `glView.post { enterVr(true) }`
        else { status = "" }
    }

    private var tvStarted = false
    /// `Prefs.saberLookFixed`, relida a cada entrada no VR.
    private var saberLookFixed = false

    /// `enterVr`: liga sensores, câmera, envio ao PC e controles; a telona continua como estava (navegador, PC).
    func enterVr(fullscreen fs: Bool) {
        guard !inVR, !stopped, let r = renderer else { return }
        if kind == .room {
            VRBrowser.homeURL = BrowserURL.normalize(urlField)
            r.mode = fs ? .fullscreen : .room
            fullscreen = fs
            r.stereo = sess.stereo
            room.handLasers = sess.handLasers
        }
        applyPrefs()
        saberLookFixed = settings.saberLookFixed
        if kind == .room && !tvStarted { tvStarted = true; showTv(trackSession ? .moonlight : .home, force: true) }   // `tvApp = TvApp.MOONLIGHT`
        // tela cheia comum = só a página com toque direto; tela cheia + Modo PC = cabeça e mãos (sem controles na tela)
        if kind == .pc || !fs || pcModeOn {
            tracking = makeTracking()
            startTracking()
            tracking?.recenter()                                     // `state.recenter = true`
        }
        lastFrame = ProcessInfo.processInfo.systemUptime
        mtkView.isPaused = false
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        inVR = true
    }

    /// `exitVr`: desliga sensores, câmera, envio e controles e volta ao painel; o navegador e a transmissão continuam.
    func exitVr() {
        guard inVR else { return }
        if kind == .pc || trackSession { exitRequested = true; return }   // Voltar fecha (`trackSession`: exitVr(); finish())
        syncFromRoom(); applySettings()
        timer?.invalidate(); timer = nil
        tracking?.cameraHub?.remove(feed)
        tracking?.stop(reason: "saiu do modo VR")
        tracking = nil
        ControllerHub.shared.stop()
        room.releaseTouches()
        screenInput.releaseAll()
        fAim.reset()
        room.kbVisible = false
        bridge.urlEditing = false
        fullscreen = false
        renderer?.mode = .room
        mtkView.isPaused = true
        inVR = false
    }

    private func tick() {
        guard let r = renderer else { return }
        let s = stream?.stats ?? StreamSession.Stats()
        let t = tracking?.snapshot
        let hands = t?.hands.map { "\($0.procFps) qps" } ?? "desligadas"
        info = String(format: "tela %.0f qps · GPU %.1f ms · vídeo %llu · %@ %@ · cabeça %.0f Hz · mãos %@",
                      r.fps, r.lastGpuMs, r.videoFrames, s.video.codec, s.video.size, t?.sendHz ?? 0, hands)
        let ex = tracking?.engine.extrasValue
        r.statusLines = (String(format: "%.0f qps · GPU %.1f ms · %@ %@ · RTT %@ ms", r.fps, r.lastGpuMs, s.video.codec, s.video.size,
                                s.rttMs.map { "\($0)" } ?? "—"),
                         "\(settings.sixDof ? "6DoF" : "3DoF") · mãos \(hands)\(padToPC ? " · gamepad → PC" : "")"
                         + (ex.map { $0.lean != 0 || $0.drop != 0 ? String(format: " · lado %.2f m, altura %.2f m", $0.lean, $0.drop) : "" } ?? ""))
        if toast != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.toast = nil } }
    }

    /// Um quadro (antes do desenho, na thread principal): cabeça, mãos, gamepad → sala → entrada do PC.
    private func frame() -> VRFrameInput {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = Float(min(max(now - lastFrame, 0.001), 0.1))
        lastFrame = now
        var f = VRFrameInput()
        guard let t = tracking else { return f }
        let e = t.engine.eyeInScene
        // modo câmera: rotação do instante da imagem (mesmo atraso do vídeo), como o Android: a telona não "nada"
        // sobre o mundo real
        let sync = kind == .room && sess.passthrough ? feed.syncTime(now: now) : nil
        t.engine.setCameraSync(sync != nil)
        // fora dele: rotação prevista `predMs` à frente (VrRenderer.predictRotation)
        let m = (sync.map { t.engine.eyeRotation(at: $0) } ?? t.engine.predictedEyeRotation(ms: Double(prefsV.predMs))).m
        f.eyeToScene = simd_float3x3(rows: [SIMD3(Float(m[0]), Float(m[1]), Float(m[2])),
                                            SIMD3(Float(m[3]), Float(m[4]), Float(m[5])),
                                            SIMD3(Float(m[6]), Float(m[7]), Float(m[8]))])
        f.head = SIMD3(Float(e.position.x), Float(e.position.y), Float(e.position.z))
        // "StormSaber: cabeça fixa": com o StormSaber na telona a vista olha para a frente e ignora o 3DoF (`freezeHead`)
        if kind == .room && tvApp == .saber && !fullscreen && saberLookFixed {
            f.eyeToScene = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0)))
        }
        pad.poll()
        if kind == .pc || fullscreen {
            var inp = VRRoomInput()
            handlePad(&inp, now: now, dt: dt)
            screenInput.step(dt: dt)
            return f
        }
        let h = t.latestHands
        if prefsV.handSource == 1, let ht = t.handTracker { let s = ht.dotsStatus; dotsSeen = s.seen; dotsDepthRaw = s.depthRaw }
        f.handValid = h.valid; f.handPinch = h.pinch; f.handRatio = h.ratio; f.handPts = h.pts
        var inp = VRRoomInput()
        inp.head = f.head
        inp.gaze = -f.eyeToScene.columns.2
        inp.handsOn = sess.handsOn
        inp.handState = sess.handsOn ? (h.valid[0] || h.valid[1] ? 3 : 2) : 0
        inp.handValid = h.valid; inp.handPinch = h.pinch; inp.handClosing = h.closing; inp.handRatio = h.ratio; inp.handPts = h.pts
        inp.now = now; inp.dt = dt
        handlePad(&inp, now: now, dt: dt)
        hubControllers(&inp, now: now, dt: dt)
        if fingersActive {                                           // updateFingerControllers
            for i in 0..<2 where fAim.used[i] {
                let yr = fAim.yaw[i] * .pi / 180, pr = fAim.pitch[i] * .pi / 180
                inp.fingerUsed[i] = true
                inp.fingerDir[i] = SIMD3(sin(yr) * cos(pr), cos(yr) * cos(pr), sin(pr))
                inp.fingerClick[i] = fAim.click(i, now: now)
            }
        }
        room.urlEditing = bridge.urlEditing && room.kbVisible           // refreshUi: editing = kbTargetUrl && kbVisible
        room.handsState = inp.handState
        room.dofState = settings.sixDof ? (t.engine.snapshot.arTracking.isNormal ? 2 : 1) : 0
        room.update(inp)
        if tvApp == .saber { feedSaber(inp, head: f.head) }
        if bridge.urlEditing && !room.kbVisible { bridge.urlEditing = false; room.urlText = browser?.web.url?.absoluteString ?? "" }
        screenInput.step(dt: dt)
        return f
    }

    // MARK: gamepad

    private func handlePad(_ inp: inout VRRoomInput, now: Double, dt: Float) {
        let c = pad.cur, p = pad.prev
        guard pad.connected else { return }
        if c.start && !p.start {                                     // Start duas vezes: gamepad ↔ PC (Xbox 360)
            if now - lastStart < 0.45 {
                lastStart = 0
                if padToPC { padToPC = false; screenInput.pad(buttons: 0, lt: 0, rt: 0, lx: 0, ly: 0, rx: 0, ry: 0) }
                else if stream?.currentState == .streaming { padToPC = true }
                toast = padToPC ? "Gamepad → PC (Xbox 360)" : "Gamepad → laser da Sala 3D"
                return
            }
            lastStart = now
        }
        if padToPC { sendPadToPC(); inp.padToPC = true; return }
        inp.l2 = c.l2; inp.r2 = c.r2
        inp.lx = c.lx; inp.ly = c.ly; inp.rx = c.rx; inp.ry = c.ry
        func edge(_ a: Bool, _ b: Bool, _ k: VRRoomController.PadButton) {
            if a { room.padButton(k, down: true, first: !b, now: now) }
        }
        edge(c.a, p.a, .a); edge(c.b, p.b, .b); edge(c.x, p.x, .x); edge(c.y, p.y, .y)
        edge(c.start, p.start, .start); edge(c.select, p.select, .select)
        if c.l1 && !p.l1 { room.padButton(.l1, down: true, first: true, now: now) }
        if c.r1 && !p.r1 { room.padButton(.r1, down: true, first: true, now: now) }
        if (c.ls && !p.ls) || (c.rs && !p.rs) { room.padButton(.thumb, down: true, first: true, now: now) }
        let dx: Float = c.left ? -1 : (c.right ? 1 : 0), dy: Float = c.up ? -1 : (c.down ? 1 : 0)
        let changed = (c.left != p.left) || (c.right != p.right) || (c.up != p.up) || (c.down != p.down)
        var step = changed && (dx != 0 || dy != 0)
        if step { hatNext = now + 0.35 } else if (dx != 0 || dy != 0) && now >= hatNext { step = true; hatNext = now + 0.11 }
        room.dpad(dx: dx, dy: dy, dt: dt, step: step)
    }

    /// Controles ESP32/celular (`updateHubControllers`): yaw relativo à conexão, suavização adaptativa, direção na cena.
    private func hubControllers(_ inp: inout VRRoomInput, now: Double, dt: Float) {
        for i in 0..<2 {
            let c = ControllerHub.shared.hand(left: i == 0)
            guard c.active(now: now) else {
                if hubHave[i] { toast = "Controle \(i == 0 ? "esquerdo" : "direito") desconectado" }
                hubHave[i] = false; continue
            }
            if !hubHave[i] {
                hubHave[i] = true; hubYaw0[i] = c.yaw; hubSY[i] = 0; hubSP[i] = c.pitch
                toast = "Controle \(i == 0 ? "esquerdo" : "direito") conectado (\(c.source))"
            }
            var yaw = c.yaw - hubYaw0[i]
            while yaw > 180 { yaw -= 360 }
            while yaw < -180 { yaw += 360 }
            var pitch = c.pitch
            if prefsV.invYaw { yaw = -yaw }                          // "Controles: inverter esquerda/direita do apontar"
            if prefsV.invPitch { pitch = -pitch }                    // "Controles: inverter cima/baixo do apontar"
            var ey = yaw - hubSY[i]
            while ey > 180 { ey -= 360 }
            while ey < -180 { ey += 360 }
            let ep = pitch - hubSP[i], err = (ey * ey + ep * ep).squareRoot()
            let al = 1 - exp(-min(max(dt, 0.001), 0.05) / (0.05 / (1 + err / 6)))
            hubSY[i] += ey * al; hubSP[i] += ep * al
            let yr = hubSY[i] * .pi / 180, pr = hubSP[i] * .pi / 180
            inp.ctlActive[i] = true
            inp.ctlDir[i] = SIMD3(-sin(yr) * cos(pr), cos(yr) * cos(pr), sin(pr))     // yaw + = esquerda
            inp.ctlButtons[i] = c.buttons
            inp.ctlJoyY[i] = c.joyY
        }
    }

    /// Controles e dedos da Sala viram os sabres (`updateHubControllers`, `updateFingerControllers`): controle real
    /// primeiro; o dedo só no lado sem controle e sem mão rastreada; sem nenhum dos dois o sabre some (o dedo que
    /// segura o sabre o mantém). `setBody`: lado e altura da cabeça, para desviar das paredes.
    private func feedSaber(_ inp: VRRoomInput, head: SIMD3<Float>) {
        for i in 0..<2 {
            if inp.ctlActive[i] { tvSaber.setSaber(i, inp.ctlDir[i], on: true) }
            else if inp.fingerUsed[i] && !room.lasers[i].fromHand { tvSaber.setSaber(i, inp.fingerDir[i], on: true) }
            else if !(fingersActive && fAim.used[i]) { tvSaber.setSaber(i, SIMD3(0, 1, 0), on: false) }
        }
        tvSaber.setBody(x: head.x, z: head.z)
    }

    private func sendPadToPC() {
        let c = pad.cur
        if c != pad.prev || c.l2 > 0 || c.r2 > 0 {
            screenInput.pad(buttons: pad.moonlightButtons, lt: c.l2, rt: c.r2, lx: c.lx, ly: c.ly, rx: c.rx, ry: c.ry)
        }
    }

    private func padAction(_ b: VRRoomController.PadButton) {
        switch b {
        case .y: recenter()
        case .start: renderer?.stereo.toggle()
        case .select: if room.kbVisible { room.kbVisible = false } else { exitVr() }   // Select = sair do VR
        case .b: browser?.back()                                     // B = Voltar e X = Recarregar no navegador (padButton)
        case .x: browser?.reload()
        default: break
        }
    }

    @Published var exitRequested = false

    // MARK: barra de ferramentas

    private func toolbarAction(_ b: VRToolbarLayout.Button) {
        switch b {
        case .dof: settings.sixDof.toggle(); restartTracking()
        case .hands: sess.handsOn.toggle(); restartTracking()
        case .twoHands: sess.twoHands.toggle(); restartTracking()
        case .camera: sess.passthrough.toggle(); applyPrefs(); restartTracking()
        case .lite: sess.lite.toggle(); applyPrefs()
        case .laser: sess.handLasers = room.handLasers
        case .tvHome: showTv(.home)                                  // Home = tela inicial da telona (a sala já reabriu a tela)
        case .home: if tvApp != .browser { showTv(.browser) }; browser?.home()   // Início = página inicial do navegador
        case .back: if tvApp == .browser { browser?.back() } else if tvApp != .home { showTv(.home) }
        case .fwd: browser?.forward()
        case .reload: browser?.reload()
        case .url: bridge.startURL(); room.kbVisible = true
        case .zoomIn: stepScale(-1)
        case .zoomOut: stepScale(1)
        case .center: recenter()
        case .exit: exitVr()
        default: break
        }
        updateToggles()
    }

    func recenter() { tracking?.recenter() }

    /// "MODO PC" ligado/desligado: recria o rastreamento com ou sem envio (`startPcLink`/`stopPcLink`).
    func pcModeChanged() { if inVR { restartTracking() } }

    // MARK: navegador

    /// Troca o app da telona (`showTv`): sair do Moonlight fecha a transmissão; a Home e o navegador viram a imagem da telona.
    func showTv(_ a: VRTvApp, force: Bool = false) {
        guard kind == .room, force || a != tvApp else { return }
        switch a {
        case .apps:                                                   // lançador de apps do Android: o iOS não abre outros apps aqui
            toast = "Apps: não disponível no iOS"; return
        default: break
        }
        let leaving = tvApp
        room.releaseTouches()
        if leaving == .moonlight && a != .moonlight { closeMoonlight() }
        if leaving == .browser && a != .browser { browser?.detach() }
        if leaving == .saber && a != .saber { tvSaber.hide() }        // a view some: o jogo para e o áudio pausa
        tvApp = a
        bridge.app = a
        videoGate.moonlight = a == .moonlight
        switch a {
        case .home: if let f = homeFrame { renderer?.setVideo(f) }
        case .browser:
            let b = browser ?? makeBrowser()
            b.attach(below: mtkView)
            if !bridge.urlEditing { room.urlText = b.web.url?.absoluteString ?? VRBrowser.homeURL }
        case .moonlight: openMoonlight()
        case .saber: tvSaber.show()
        default: break
        }
    }

    /// Sala: `MoonlightPane.open` (primeiro PC pareado + app da TV ou seletor). Modo PC: o PC e o app já escolhidos.
    private func openMoonlight() {
        // PC fixo (Moonlight › Modo PC); sem ele, o painel Moonlight: primeiro PC pareado + app da TV (Sala e `trackSession`)
        if let pc = fixedPC { beginStream(pc.client, pc.app) } else { tvMoon.open() }
    }

    /// A densidade da telona acompanha a largura da página do navegador (`dpiFor`).
    /// Largura da página (`widthIdx`, começa em 1280 px a cada abertura): Zoom do painel e da barra.
    @Published private(set) var widthIdx = 2

    /// `stepScale`: −1 = mais zoom (página mais estreita), +1 = menos zoom.
    func stepScale(_ d: Int) {
        let n = min(max(widthIdx + d, 0), VRBrowser.widths.count - 1)
        guard n != widthIdx else { return }
        widthIdx = n
        if inVR { let b = browser ?? makeBrowser(); b.stepWidth(n - b.widthIdx) }   // o WebView do original sempre existe
        else if let b = browser { b.stepWidth(n - b.widthIdx) }
        syncDensity()
    }

    private func syncDensity() {
        tvMoon.setDensity(VRTvMoonlight.density(pageWidth: VRBrowser.widths[widthIdx]))
    }

    /// `MoonlightPane.close`.
    private func closeMoonlight() { tvMoon.close() }

    /// `begin` → `MoonlightSession.start`: uma sessão nova por abertura.
    private func beginStream(_ c: NvHTTPClient, _ a: NvApp) {
        let s = StreamSession(client: c, app: a, config: .init(store: store))
        wire(s)
        stream = s
        streamOpen = true
        s.start()
    }

    /// Solta a entrada e desconecta (o app continua aberto no PC).
    private func closeStream() {
        guard streamOpen, let s = stream else { return }
        streamOpen = false
        screenInput.releaseAll()
        if padToPC { padToPC = false }
        Task.detached(priority: .userInitiated) { s.stop() }
    }

    /// "■ Encerrar sessão": desconecta e manda o PC fechar o app; `done` na thread principal.
    private func endStream(_ done: @escaping () -> Void) {
        guard let s = stream else { done(); return }
        streamOpen = false
        screenInput.releaseAll()
        if padToPC { padToPC = false }
        Task.detached(priority: .userInitiated) {
            await s.endSession()
            await MainActor.run { done() }
        }
    }

    private func makeBrowser() -> VRBrowser {
        let b = VRBrowser()
        let r = renderer
        b.onFrame = { pb in r?.setVideo(pb) }
        b.onURL = { [weak self] u in guard let self = self, !self.bridge.urlEditing else { return }; self.room.urlText = u }
        b.onFocus = { [weak self] editable in
            guard let self = self else { return }
            if editable { if !self.room.kbVisible { self.bridge.urlEditing = false; self.room.kbVisible = true } }
            else if self.room.kbVisible && !self.bridge.urlEditing { self.room.kbVisible = false }
        }
        bridge.browser = b
        bridge.onURLText = { [weak self] t in self?.room.urlText = t }
        bridge.onURLGo = { [weak self] t in self?.browser?.load(t); self?.room.kbVisible = false }
        browser = b
        if widthIdx != b.widthIdx { b.stepWidth(widthIdx - b.widthIdx) }
        return b
    }

    private func applyPrefs() {
        guard let r = renderer else { return }
        r.optics = prefsV.optics
        r.fullscreenFill = prefsV.fsFill
        r.sbs = prefsV.sbs
        r.passthrough = sess.passthrough && kind == .room
        r.pinchSmooth = prefsV.pinchSmooth
        r.lite = sess.lite
        room.screen = prefsV.screen
        room.dwell = prefsV.dwell
        room.tolPct = prefsV.tolPct
        room.clickFreezeMs = prefsV.clickFreezeMs
        // modo leve: 70 % da resolução (applyLite)
        mtkView.contentScaleFactor = UIScreen.main.nativeScale * (sess.lite ? 0.7 : 1)
        ControllerHub.shared.swapHands = prefsV.swap
        tracking?.handTracker?.dots = dotsSettings
    }

    // MARK: controle 6DoF com bolinhas

    /// Última leitura das bolinhas (`dotsSeen`, `dotsDepthRaw`): fica guardada ao sair do VR, como no original.
    private(set) var dotsSeen = false, dotsDepthRaw: Float = 0

    private var dotsSettings: HandTracker.DotsSettings? {
        prefsV.handSource == 1
            ? .init(left: prefsV.dotsLeft, screenWmm: prefsV.dotsScreenW, screenHmm: prefsV.dotsScreenH, scale: settings.handScale) : nil
    }

    /// "Fonte do 6DoF das mãos": escolher as bolinhas liga o rastreamento de mãos.
    func toggleHandSource() {
        prefsV.handSource = 1 - prefsV.handSource
        if prefsV.handSource == 1 { sess.handsOn = true }
        applySettings()
    }

    /// "Calibrar escala": com o controle a 40 cm da câmera, a distância medida passa a valer 40 cm. Devolve o aviso.
    func calibrateDots() -> String {
        guard prefsV.handSource == 1 && dotsSeen && dotsDepthRaw > 0.05 else {
            return "Precisa estar na Sala com o modo bolinhas ligado e vendo as 5 bolinhas"
        }
        settings.handScale = min(max(0.40 / dotsDepthRaw, 0.3), 3)
        applyPrefs()
        return "Escala calibrada: \(Int(settings.handScale * 100))%"
    }

    var handScaleNow: Float { settings.handScale }

    /// Aplica e salva os ajustes do menu (antes de abrir o menu, `syncFromRoom` traz a tela movida pelas mãos).
    func applySettings() {
        prefsV.optics.clamp()
        applyPrefs()
        prefs.save(prefsV)
    }

    func syncFromRoom() { prefsV.screen = room.screen }

    func toggleMode() {
        guard let r = renderer else { return }
        room.releaseTouches(); screenInput.releaseAll()
        r.mode = r.mode == .room ? .fullscreen : .room
        fullscreen = r.mode == .fullscreen
    }

    func setPtrMode(_ m: Int) {
        store.ptrSame = true; store.setPtrMode(0, m)
        screenInput.ptrSame = true; screenInput.ptrMode = [m, m]
    }

    // MARK: dedos na tela (Sala)

    /// `fingerTouch`: fase 0 encostou, 1 moveu, 2 soltou, 3 cancelado.
    func fingerTouch(id: Int, phase: Int, x: CGFloat, y: CGFloat, size: CGSize) {
        let now = ProcessInfo.processInfo.systemUptime
        let w = Float(max(size.width, 1)), h = Float(max(size.height, 1))
        switch phase {
        case 0: fAim.down(id: id, x: Float(x), y: Float(y), w: w, h: h, now: now)
        case 1: fAim.move(id: id, x: Float(x), y: Float(y), w: w, h: h, now: now)
        default: fAim.up(id: id, cancelled: phase == 3, now: now)
        }
    }

    // MARK: toque direto (tela cheia)

    /// Tela cheia: o dedo vira toque na imagem, com a mesma conversão de proporção do desenho (`forwardFullscreenTouch`).
    func fullscreenTouch(_ k: Int, phase: Int, x: CGFloat, y: CGFloat, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        var sx: CGFloat = 1, sy: CGFloat = 1
        let va = CGFloat(store.width) / CGFloat(max(store.height, 1))
        if !prefsV.fsFill { let sa = size.width / size.height; if sa > va { sx = va / sa } else { sy = sa / va } }
        let u = Float((x / size.width - 0.5) / sx + 0.5), v = Float((y / size.height - 0.5) / sy + 0.5)
        if kind == .room {                                           // o que estiver na telona: Home, navegador, painel ou PC
            switch phase {
            case 0: bridge.pointerDown(k, u: u, v: v)
            case 1: bridge.pointerMove(k, u: u, v: v)
            default: bridge.pointerUp(k, u: u, v: v)
            }
            return
        }
        switch phase {
        case 0: screenInput.pointerDown(k, u: u, v: v)
        case 1: screenInput.pointerMove(k, u: u, v: v)
        default: screenInput.pointerUp(k, u: u, v: v)
        }
    }

    func stop(endOnPC: Bool) {
        guard !stopped else { return }
        stopped = true
        timer?.invalidate()
        mtkView.isPaused = true
        room.releaseTouches()
        screenInput.releaseAll()
        tracking?.cameraHub?.remove(feed)
        browser?.close(); browser = nil; bridge.browser = nil
        if kind == .room { ControllerHub.shared.stop() }
        tracking?.stop(reason: "saiu da sessão VR")
        inVR = false
        tvMoon.close()
        tvSaber.close()
        renderer?.setTvOverlay(nil)
        guard let s = stream else { return }
        let open = streamOpen
        streamOpen = false
        Task.detached(priority: .userInitiated) { if endOnPC && open { await s.endSession() } else { s.stop() } }
    }
}

/// View do Metal com toques: em tela cheia, os dedos viram toque na imagem do PC; na sala com "dedos na tela", viram
/// mira (`onFinger`); sem isso, um toque abre o menu.
final class VRTouchMTKView: MTKView {
    var onTap: (() -> Void)?
    var onTouch: ((Int, Int, CGPoint) -> Void)?          // dedo (0/1), fase (0 encostou, 1 moveu, 2 soltou), ponto
    var onFinger: ((Int, Int, CGPoint) -> Void)?         // id do toque, fase (0/1/2, 3 = cancelado), ponto
    var direct = false
    var fingers = false
    private var ids: [ObjectIdentifier: Int] = [:]
    private var fingerIds: [ObjectIdentifier: Int] = [:], nextFinger = 0
    private func finger(_ touches: Set<UITouch>, _ phase: Int) {
        for t in touches {
            let k = ObjectIdentifier(t)
            if phase == 0 { fingerIds[k] = nextFinger; nextFinger += 1 }
            guard let id = phase >= 2 ? fingerIds.removeValue(forKey: k) : fingerIds[k] else { continue }
            onFinger?(id, phase, t.location(in: self))
        }
    }
    override init(frame: CGRect, device: MTLDevice?) { super.init(frame: frame, device: device); isMultipleTouchEnabled = true }
    required init(coder: NSCoder) { super.init(coder: coder); isMultipleTouchEnabled = true }
    private func slot(_ t: UITouch) -> Int? {
        if let i = ids[ObjectIdentifier(t)] { return i }
        guard let free = [0, 1].first(where: { !ids.values.contains($0) }) else { return nil }
        ids[ObjectIdentifier(t)] = free
        return free
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !direct && fingers { finger(touches, 0); return }
        guard direct else { if touches.count == 1 { onTap?() }; return }
        for t in touches { if let k = slot(t) { onTouch?(k, 0, t.location(in: self)) } }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !fingerIds.isEmpty { finger(touches, 1) }
        guard direct else { return }
        for t in touches { if let k = ids[ObjectIdentifier(t)] { onTouch?(k, 1, t.location(in: self)) } }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !fingerIds.isEmpty { finger(touches, 2) }
        guard direct else { return }
        for t in touches { if let k = ids.removeValue(forKey: ObjectIdentifier(t)) { onTouch?(k, 2, t.location(in: self)) } }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !fingerIds.isEmpty { finger(touches, 3) }
        guard direct else { return }
        for t in touches { if let k = ids.removeValue(forKey: ObjectIdentifier(t)) { onTouch?(k, 2, t.location(in: self)) } }
    }
}

struct VRMetalView: UIViewRepresentable {
    let view: VRTouchMTKView
    func makeUIView(context: Context) -> VRTouchMTKView { view }
    func updateUIView(_ uiView: VRTouchMTKView, context: Context) {}
}

/// Sala VR (telona com o PC, mãos, teclado, barra) ou Modo PC (SteamVR: o vídeo do driver em tela cheia + rastreamento).
struct VRRoomScreen: View {
    @StateObject private var model: VRSessionModel
    @Environment(\.presentationMode) private var presentation

    /// Sala VR: abre sem PC, na Home da telona (como o tile "Sala VR" do original).
    init(store: MoonlightStore) {
        _model = StateObject(wrappedValue: VRSessionModel(kind: .room, store: store))
    }

    /// "Abrir rastreamento 6DoF" (MainActivity.toggle → VrRoomActivity com EXTRA_TRACK_ONLY): `trackSession`, Modo PC
    /// ligado e o Moonlight em tela cheia pelo painel Moonlight (primeiro PC pareado + app da TV).
    init(trackOnly store: MoonlightStore) {
        _model = StateObject(wrappedValue: VRSessionModel(kind: .room, store: store, trackSession: true))
    }

    /// Modo PC: PC e app escolhidos na tela Moonlight.
    init(pcClient: NvHTTPClient, app: NvApp, store: MoonlightStore) {
        _model = StateObject(wrappedValue: VRSessionModel(kind: .pc, store: store, pc: (pcClient, app)))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            VRMetalView(view: model.mtkView).ignoresSafeArea()
            if !model.status.isEmpty {
                Text(model.status).foregroundColor(.white).multilineTextAlignment(.center)
                    .padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let t = model.toast {
                Text(t).font(.footnote).foregroundColor(.white).padding(8).background(Color.black.opacity(0.7)).cornerRadius(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 20)
            }
            if model.kind == .room && model.inVR {                       // sem botão Voltar no iPhone: Voltar = sair do VR
                Button { model.exitVr() } label: { Image(systemName: "chevron.backward.circle.fill").font(.title2).foregroundColor(.white.opacity(0.6)) }
                    .padding(12)
            } else if model.kind == .pc && (model.fullscreen || model.fingersActive) && !model.menu {
                Button { model.syncFromRoom(); model.menu = true } label: { Image(systemName: "ellipsis.circle.fill").font(.title2).foregroundColor(.white.opacity(0.6)) }
                    .padding(12)
            }
            if model.menu { menu.frame(maxWidth: .infinity, maxHeight: .infinity) }
            if model.kind == .room && !model.inVR && !model.trackSession {
                VRRoomStartPanel(model: model) { presentation.wrappedValue.dismiss() }
            }
        }
        .statusBar(hidden: true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            // Sala: o painel inicial fica em pé; a VR vira de lado ao entrar
            OrientationLock.set(model.kind == .pc || model.trackSession ? OrientationLock.mask(for: model.landscape) : .portrait)
            let v = model.mtkView
            v.onTap = { guard model.kind == .pc else { return }; if !model.menu { model.syncFromRoom() }; model.menu.toggle() }
            v.onTouch = { [weak v] k, ph, p in model.fullscreenTouch(k, phase: ph, x: p.x, y: p.y, size: v?.bounds.size ?? .zero) }
            v.onFinger = { [weak v] id, ph, p in model.fingerTouch(id: id, phase: ph, x: p.x, y: p.y, size: v?.bounds.size ?? .zero) }
            v.direct = model.fullscreen
            v.fingers = model.fingersActive
            model.start()
        }
        .onChange(of: model.inVR) { on in OrientationLock.set(on ? OrientationLock.mask(for: model.landscape) : .portrait) }
        .onChange(of: model.fullscreen) { f in model.mtkView.direct = f; model.mtkView.fingers = model.fingersActive }
        .onChange(of: model.prefsV.pcMode) { _ in model.pcModeChanged() }
        .onChange(of: model.prefsV.fingerCtl) { on in model.mtkView.fingers = model.fingersActive; if !on { model.fAim.reset() } }
        .onChange(of: model.exitRequested) { e in if e { presentation.wrappedValue.dismiss() } }
        .onDisappear {
            model.syncFromRoom(); model.applySettings()
            model.stop(endOnPC: false)
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationLock.set(.portrait)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            presentation.wrappedValue.dismiss()
        }
    }

    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Modo PC (SteamVR)").font(.headline)
                    Spacer()
                    Button("Fechar") { model.menu = false }
                }
                Text(model.info).font(.system(size: 11, design: .monospaced))
                HStack {
                    Button("Recentralizar") { model.recenter(); model.menu = false }
                    Spacer()
                    Button(model.fullscreen ? "Ver a sala" : "Tela cheia") { model.toggleMode(); model.menu = false }
                    Spacer()
                    Button("Sair") { presentation.wrappedValue.dismiss() }
                    Spacer()
                    if model.kind == .pc {                               // na Sala, o "■ Encerrar sessão" fica na telona
                        Button("Encerrar sessão") { model.stop(endOnPC: true); presentation.wrappedValue.dismiss() }.foregroundColor(.red)
                    }
                }
                Picker("Telona", selection: Binding(get: { model.screenInput.modeOf(0) }, set: { model.setPtrMode($0) })) {
                    Text("Mouse").tag(0); Text("Toque").tag(1)
                }.pickerStyle(.segmented)
                slider("IPD", $model.prefsV.optics.ipdMm, 50...80, "%.0f mm")
                slider("Campo de visão", $model.prefsV.optics.fovDeg, 60...120, "%.0f°")
                Picker("Previsão de rotação", selection: $model.prefsV.predMs) {
                    ForEach(VRPrefs.Values.predOptions, id: \.self) { Text($0 == 0 ? "desligada" : "\($0) ms").tag($0) }
                }.onChange(of: model.prefsV.predMs) { _ in model.applySettings() }
                slider("Lente k1", $model.prefsV.optics.k1, 0...0.8, "%.2f")
                slider("Lente k2", $model.prefsV.optics.k2, 0...1, "%.2f")
                slider("Distância entre as imagens", $model.prefsV.optics.sepMm, -20...20, "%.1f mm")
                toggle("Esticar em tela cheia", $model.prefsV.fsFill)
                if model.kind == .pc {
                    Text("No Modo PC a imagem já vem do SteamVR com os dois olhos e a lente do driver: os ajustes ópticos valem só para a Sala VR. A lente do SteamVR se ajusta no painel do driver (hmd_k1, hmd_k2, hmd_sep).")
                        .font(.footnote)
                }
                Text("Na sala: aponte com a pinça (cursor = bolinha entre os dedos), pince para clicar e segure para arrastar. Cantos = redimensionar; barra embaixo = mover a tela; barra de ferramentas: Teclado, Menu (mais opções), Centrar, Sair. Gamepad: gatilhos clicam, analógicos apontam, L1/R1 rolam, Start duas vezes = gamepad no PC.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            .padding(16)
        }
        .frame(maxWidth: 600, maxHeight: 360)
        .background(Color(.systemBackground).opacity(0.94)).cornerRadius(12)
    }

    private func slider(_ title: String, _ v: Binding<Float>, _ r: ClosedRange<Float>, _ fmt: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(String(format: fmt, v.wrappedValue))").font(.subheadline)
            Slider(value: v, in: r, onEditingChanged: { editing in if !editing { model.applySettings() } })
        }
    }

    private func toggle(_ title: String, _ v: Binding<Bool>) -> some View {
        Toggle(title, isOn: v).onChange(of: v.wrappedValue) { _ in model.applySettings() }
    }
}
