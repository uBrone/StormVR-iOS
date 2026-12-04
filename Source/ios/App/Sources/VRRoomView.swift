import MetalKit
import StormCore
import StormRender
import StormStreaming
import StormTracking
import SwiftUI
import UIKit
import simd

/// Ajustes ópticos e da tela (SharedPreferences "vrroom" do Android: ipd, sep, fov, k1, k2; tela: chaves "ios.*").
struct VRPrefs {
    private let d = UserDefaults(suiteName: "vrroom") ?? .standard
    func load() -> (VROptics, VRScreen, Bool) {
        var o = VROptics()
        if d.object(forKey: "ipd") != nil { o.ipdMm = d.float(forKey: "ipd") }
        if d.object(forKey: "sep") != nil { o.sepMm = d.float(forKey: "sep") }
        if d.object(forKey: "fov") != nil { o.fovDeg = d.float(forKey: "fov") }
        o.k1 = d.float(forKey: "k1"); o.k2 = d.float(forKey: "k2")
        o.clamp()
        var s = VRScreen()
        if d.object(forKey: "ios.width") != nil { s.width = min(max(d.float(forKey: "ios.width"), 1), 8) }
        if d.object(forKey: "ios.dist") != nil { s.distance = min(max(d.float(forKey: "ios.dist"), 1), 8) }
        if d.object(forKey: "ios.curved") != nil { s.curved = d.bool(forKey: "ios.curved") }
        return (o, s, d.bool(forKey: "fsfill"))
    }
    func save(_ o: VROptics, _ s: VRScreen) {
        d.set(o.ipdMm, forKey: "ipd"); d.set(o.sepMm, forKey: "sep"); d.set(o.fovDeg, forKey: "fov")
        d.set(o.k1, forKey: "k1"); d.set(o.k2, forKey: "k2")
        d.set(s.width, forKey: "ios.width"); d.set(s.distance, forKey: "ios.dist"); d.set(s.curved, forKey: "ios.curved")
    }
}

/// Uma sessão VR completa: rastreamento (cabeça + mãos, envio ao SteamVR), transmissão (vídeo + áudio + entrada) e
/// desenho. Um dono só para tudo: começa junto e termina junto (sem câmera, socket ou stream sobrando).
@MainActor
final class VRSessionModel: ObservableObject {
    enum Kind { case room, pc }

    @Published var status = "Conectando…"
    @Published var menu = false
    @Published var optics: VROptics
    @Published var screen: VRScreen
    @Published var info = ""
    @Published var fullscreen = false
    private var stopped = false

    let kind: Kind
    let mtkView = MTKView(frame: .zero)
    private(set) var renderer: VRRenderer?
    let stream: StreamSession
    private(set) var tracking: HeadTrackingSession?
    private let settings = StormSettings()
    private let sink = NativeInputSink()
    private var pointers = [VRPointer(), VRPointer()]
    private var timer: Timer?
    private let prefs = VRPrefs()
    let landscape: HeadsetLandscape

    init(kind: Kind, client: NvHTTPClient, app: NvApp, store: MoonlightStore) {
        self.kind = kind
        let p = VRPrefs().load()
        optics = p.0; screen = p.1
        landscape = HeadsetLandscape(rawValue: StormSettings().orientation) ?? .default
        stream = StreamSession(client: client, app: app, config: .init(store: store))
        renderer = VRRenderer(view: mtkView)
        renderer?.mode = kind == .pc ? .fullscreen : .room
        fullscreen = kind == .pc
        renderer?.optics = optics; renderer?.screen = screen; renderer?.fullscreenFill = p.2
        let scale = Float(UIScreen.main.nativeScale)
        renderer?.pixelsPerMm = 163 * scale / 25.4                    // ~163 pt por polegada nos iPhones (aproximação)
        mtkView.preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
        let r = renderer
        stream.onFrame = { pb in r?.setVideo(pb) }
        stream.onState = { [weak self] s in DispatchQueue.main.async { self?.apply(s) } }
        let host = client.host
        let trackHost = settings.host.trimmingCharacters(in: .whitespaces).isEmpty ? host : settings.host
        let hands: HeadTrackingSession.Config.Hands? = settings.handsOn
            ? .init(tracker: .init(maxHands: settings.twoHands ? 2 : 1, maxFps: settings.handMaxFps, handScale: settings.handScale),
                    sendPos: settings.sendHandPos, sendPinch: settings.sendHandPinch)
            : nil
        tracking = HeadTrackingSession(config: .init(host: trackHost, headPort: UInt16(clamping: settings.port), deviceId: settings.deviceId,
                                                     mode: settings.sixDof ? .sixDoF : .threeDoF, landscape: landscape,
                                                     rateHz: settings.rateHz, hands: hands))
        renderer?.inputProvider = { [weak self] in self?.frameInput() ?? VRFrameInput() }
    }

    private func apply(_ s: StreamSession.State) {
        switch s {
        case .starting(let m): status = m
        case .streaming: status = ""
        case .ended(let code, let m): status = "Transmissão encerrada" + (code != 0 ? " (erro \(code))" : "") + (m.isEmpty ? "" : "\n\(m)")
        case .idle: break
        }
    }

    func start() {
        if let t = tracking, let e = t.start() { status = "Rastreamento: \(e)" }
        stream.start()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    private func tick() {
        guard let r = renderer else { return }
        let s = stream.stats
        let t = tracking?.snapshot
        info = String(format: "tela %.0f qps · GPU %.1f ms · vídeo %llu · %@ %@ · cabeça %.0f Hz · mãos %@",
                      r.fps, r.lastGpuMs, r.videoFrames, s.video.codec, s.video.size, t?.sendHz ?? 0,
                      t?.hands.map { "\($0.procFps) qps" } ?? "desligadas")
    }

    /// Lido a cada quadro de desenho (thread principal): pose do olho, mãos e cursor; manda o mouse ao PC.
    private func frameInput() -> VRFrameInput {
        var f = VRFrameInput()
        guard let t = tracking else { return f }
        let e = t.engine.eyeInScene
        let m = e.rotation.m
        f.eyeToScene = simd_float3x3(rows: [SIMD3(Float(m[0]), Float(m[1]), Float(m[2])),
                                            SIMD3(Float(m[3]), Float(m[4]), Float(m[5])),
                                            SIMD3(Float(m[6]), Float(m[7]), Float(m[8]))])
        f.head = SIMD3(Float(e.position.x), Float(e.position.y), Float(e.position.z))
        guard kind == .room else { return f }
        let h = t.latestHands
        let now = ProcessInfo.processInfo.systemUptime
        let w = stream.config.width, hgt = stream.config.height
        for i in 0..<2 {
            f.handValid[i] = h.valid[i]; f.handPinch[i] = h.pinch[i]; f.handPts[i] = h.pts[i]
            var uv: SIMD2<Float>?
            if h.valid[i], let p = VRHandCursor.pinchPoint(h.pts[i]), let hit = VRHandCursor.hit(eye: f.head, pinch: p, screen: screen) {
                f.cursor[i] = hit
                uv = screen.uv(hit)
            }
            for a in pointers[i].update(uv: uv, pinch: h.valid[i] && h.pinch[i], now: now, width: w, height: hgt) {
                switch a {
                case .move(let x, let y): sink.mousePosition(x: Int16(clamping: x), y: Int16(clamping: y), width: Int16(clamping: w), height: Int16(clamping: hgt))
                case .down: sink.mouseButton(down: true, button: StreamMouse.buttonLeft)
                case .up: sink.mouseButton(down: false, button: StreamMouse.buttonLeft)
                }
            }
        }
        return f
    }

    func recenter() { tracking?.recenter() }

    func applySettings() {
        optics.clamp()
        renderer?.optics = optics; renderer?.screen = screen
        prefs.save(optics, screen)
    }

    func toggleMode() {
        guard let r = renderer else { return }
        r.mode = r.mode == .room ? .fullscreen : .room
        fullscreen = r.mode == .fullscreen
    }

    func stop(endOnPC: Bool) {
        guard !stopped else { return }
        stopped = true
        timer?.invalidate()
        mtkView.isPaused = true
        tracking?.stop(reason: "saiu da sessão VR")
        let s = stream
        Task.detached(priority: .userInitiated) { if endOnPC { await s.endSession() } else { s.stop() } }
    }
}

struct VRMetalView: UIViewRepresentable {
    let view: MTKView
    let onTap: () -> Void
    func makeUIView(context: Context) -> MTKView {
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
        return view
    }
    func updateUIView(_ uiView: MTKView, context: Context) { context.coordinator.onTap = onTap }
    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }
    final class Coordinator: NSObject {
        var onTap: () -> Void
        init(onTap: @escaping () -> Void) { self.onTap = onTap }
        @objc func tap() { onTap() }
    }
}

/// Sala VR (telona com o PC, mãos e cursor) ou Modo PC (SteamVR: o vídeo do driver em tela cheia + rastreamento).
struct VRRoomScreen: View {
    @StateObject private var model: VRSessionModel
    @Environment(\.presentationMode) private var presentation

    init(kind: VRSessionModel.Kind, client: NvHTTPClient, app: NvApp, store: MoonlightStore) {
        _model = StateObject(wrappedValue: VRSessionModel(kind: kind, client: client, app: app, store: store))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VRMetalView(view: model.mtkView) { model.menu.toggle() }.ignoresSafeArea()
            if !model.status.isEmpty {
                Text(model.status).foregroundColor(.white).multilineTextAlignment(.center)
                    .padding(10).background(Color.black.opacity(0.6)).cornerRadius(8)
            }
            if model.menu { menu }
        }
        .statusBar(hidden: true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            OrientationLock.set(OrientationLock.mask(for: model.landscape))
            model.start()
        }
        .onDisappear {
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
                Text(model.kind == .pc ? "Modo PC (SteamVR)" : "Sala VR").font(.headline)
                Text(model.info).font(.system(size: 11, design: .monospaced))
                HStack {
                    Button("Recentralizar") { model.recenter(); model.menu = false }
                    Spacer()
                    Button(model.fullscreen ? "Ver a sala" : "Tela cheia") { model.toggleMode() }
                    Spacer()
                    Button("Sair") { presentation.wrappedValue.dismiss() }
                    Spacer()
                    Button("Encerrar sessão") { model.stop(endOnPC: true); presentation.wrappedValue.dismiss() }.foregroundColor(.red)
                }
                slider("IPD", $model.optics.ipdMm, 50...80, "%.0f mm")
                slider("Campo de visão", $model.optics.fovDeg, 60...120, "%.0f°")
                slider("Lente k1", $model.optics.k1, 0...0.8, "%.2f")
                slider("Lente k2", $model.optics.k2, 0...1, "%.2f")
                slider("Distância entre as imagens", $model.optics.sepMm, -20...20, "%.1f mm")
                if model.kind == .room {
                    slider("Distância da tela", $model.screen.distance, 1...8, "%.1f m")
                    slider("Largura da tela", $model.screen.width, 1...8, "%.1f m")
                    Toggle("Tela curva", isOn: $model.screen.curved).onChange(of: model.screen.curved) { _ in model.applySettings() }
                } else {
                    Text("No Modo PC a imagem já vem do SteamVR com os dois olhos e a lente do driver: estes ajustes valem só para a Sala VR. A lente do SteamVR se ajusta no painel do driver (hmd_k1, hmd_k2, hmd_sep).")
                        .font(.footnote)
                }
                Text("Toque na tela para esconder este menu.").font(.footnote).foregroundColor(.secondary)
            }
            .padding(16)
        }
        .frame(maxWidth: 560, maxHeight: 340)
        .background(Color(.systemBackground).opacity(0.92)).cornerRadius(12)
    }

    private func slider(_ title: String, _ v: Binding<Float>, _ r: ClosedRange<Float>, _ fmt: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(String(format: fmt, v.wrappedValue))").font(.subheadline)
            Slider(value: v, in: r, onEditingChanged: { editing in if !editing { model.applySettings() } })
        }
    }
}
