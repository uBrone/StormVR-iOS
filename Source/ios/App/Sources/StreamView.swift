import AVFoundation
import CoreMedia
import StormCore
import StormStreaming
import StormTracking
import SwiftUI
import UIKit

/// Guarda só a imagem decodificada mais recente (thread do VideoToolbox → thread principal). Fora do MainActor.
final class FrameMailbox {
    private let lock = NSLock()
    private var pending: CVPixelBuffer?
    private var scheduled = false

    /// true = é preciso agendar a entrega na thread principal.
    func put(_ pb: CVPixelBuffer) -> Bool {
        lock.lock(); defer { lock.unlock() }
        pending = pb
        if scheduled { return false }
        scheduled = true
        return true
    }

    func take() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        let p = pending; pending = nil; scheduled = false
        return p
    }
}

/// Superfície do vídeo: `AVSampleBufferDisplayLayer` mostrando as imagens já decodificadas pelo VideoToolbox, e os
/// toques convertidos para o formato do `MotionEvent` (o `StreamMouse` é porte 1:1 do `MoonMouse`).
final class StreamDisplayView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    var mouse: StreamMouse?

    let mailbox = FrameMailbox()
    private(set) var shown: UInt64 = 0
    private var active: [UITouch] = []
    private var ids: [ObjectIdentifier: UInt32] = [:]
    private var nextId: UInt32 = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        displayLayer.videoGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { fatalError() }

    func setFill(_ fill: Bool) { displayLayer.videoGravity = fill ? .resize : .resizeAspect }

    /// Mostra a imagem mais recente da caixa (thread principal).
    func flush() {
        guard let pb = mailbox.take() else { return }
        var fmt: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmt) == noErr,
              let f = fmt else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: f,
                                                       sampleTiming: &timing, sampleBufferOut: &sb) == noErr, let s = sb else { return }
        if let att = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true), CFArrayGetCount(att) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(att, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(s)
        shown &+= 1
    }

    // MARK: toques → StreamTouchEvent (coordenadas em pixels da área do vídeo, como no Android)

    private func videoRect() -> CGRect {
        guard let m = mouse, displayLayer.videoGravity == .resizeAspect, m.streamWidth > 0, m.streamHeight > 0 else { return bounds }
        return AVMakeRect(aspectRatio: CGSize(width: m.streamWidth, height: m.streamHeight), insideRect: bounds)
    }

    private func send(_ action: StreamTouchEvent.Action, changed: UITouch?, event: UIEvent?) {
        guard let m = mouse else { return }
        let r = videoRect(), s = Float(contentScaleFactor)
        let ptrs = active.map { t -> StreamTouchEvent.Pointer in
            let p = t.location(in: self)
            let force = t.maximumPossibleForce > 0 ? Float(t.force / t.maximumPossibleForce) : 1
            return .init(id: ids[ObjectIdentifier(t)] ?? 0, x: Float(p.x - r.minX) * s, y: Float(p.y - r.minY) * s, pressure: force)
        }
        let idx = changed.flatMap { c in active.firstIndex { $0 === c } } ?? 0
        let ms = Int64((event?.timestamp ?? ProcessInfo.processInfo.systemUptime) * 1000)
        m.handle(StreamTouchEvent(action: action, index: idx, pointers: ptrs, viewWidth: Float(r.width) * s,
                                  viewHeight: Float(r.height) * s, timeMs: ms))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            ids[ObjectIdentifier(t)] = nextId; nextId &+= 1
            active.append(t)
            send(active.count == 1 ? .down : .pointerDown, changed: t, event: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(.move, changed: nil, event: event) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches where active.contains(where: { $0 === t }) {
            send(active.count == 1 ? .up : .pointerUp, changed: t, event: event)
            active.removeAll { $0 === t }; ids[ObjectIdentifier(t)] = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        send(.cancel, changed: nil, event: event)
        active.removeAll(); ids.removeAll()
    }
}

struct StreamDisplayRepresentable: UIViewRepresentable {
    let view: StreamDisplayView
    func makeUIView(context: Context) -> StreamDisplayView { view }
    func updateUIView(_ uiView: StreamDisplayView, context: Context) {}
}

@MainActor
final class StreamModel: ObservableObject {
    @Published var status = "Conectando…"
    @Published var streaming = false
    @Published var ended = false
    @Published var showStats = false
    @Published var stats = StreamSession.Stats()
    @Published var shown: UInt64 = 0
    @Published var fps = 0.0
    @Published var mouseMode: Int
    @Published var log: [String] = []

    let display = StreamDisplayView(frame: .zero)
    let store: MoonlightStore
    let session: StreamSession
    let mouse: StreamMouse
    private let sink = NativeInputSink()
    let pad: StreamPad
    private let gamepad = GamepadReader()
    private var timer: Timer?
    private var lastShown: UInt64 = 0
    private var lastTick = ProcessInfo.processInfo.systemUptime

    init(client: NvHTTPClient, app: NvApp, store: MoonlightStore) {
        self.store = store
        pad = StreamPad(enabled: store.padToPc)
        let cfg = StreamSession.Config(store: store)
        session = StreamSession(client: client, app: app, config: cfg)
        mouseMode = store.mouseMode
        mouse = StreamMouse(sink: nil, mode: store.mouseMode, streamWidth: cfg.width, streamHeight: cfg.height)
        mouse.sink = sink
        display.mouse = mouse
        display.setFill(store.fill)
        mouse.onMessage = { [weak self] m in DispatchQueue.main.async { self?.status = m } }
        let box = display.mailbox
        let view = display
        session.onFrame = { [weak view] pb in                  // thread do VideoToolbox
            if box.put(pb) { DispatchQueue.main.async { view?.flush() } }
        }
        session.onLog = { [weak self] m in DispatchQueue.main.async { self?.append(m) } }
        session.onState = { [weak self] s in DispatchQueue.main.async { self?.apply(s) } }
        pad.keys = sink
        pad.onToggle = { [weak self] on in
            self?.store.padToPc = on
            self?.status = on ? "Gamepad → PC (Xbox 360)" : "Gamepad → desligado"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if self?.streaming == true { self?.status = "" } }
        }
    }

    private func append(_ m: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        log.append("\(f.string(from: Date())) \(m)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    private func apply(_ s: StreamSession.State) {
        switch s {
        case .idle: break
        case .starting(let m): status = m; append(m)
        case .streaming: streaming = true; status = ""; append("transmissão iniciada")
        case .ended(let code, let m):
            streaming = false; ended = true
            status = "Transmissão encerrada" + (code != 0 ? " (erro \(code))" : "") + (m.isEmpty ? "" : "\n\(m)")
            append(status.replacingOccurrences(of: "\n", with: " — "))
        }
    }

    func start() {
        session.start()
        let p = pad
        gamepad.start { [weak self] s in if self?.streaming == true { p.update(s, now: ProcessInfo.processInfo.systemUptime) } }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        shown = display.shown
        fps = Double(shown &- lastShown) / max(now - lastTick, 0.001)
        lastShown = shown; lastTick = now
        stats = session.stats
    }

    func cycleMouse() {
        let m = (store.mouseMode + 1) % 3
        store.mouseMode = m; mouse.modeSetting = m; mouseMode = m
        status = Self.mouseNames[m]
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.streaming == true, self?.status == Self.mouseNames[m] { self?.status = "" }
        }
    }

    static let mouseNames = ["Mouse: ABSOLUTO (o dedo é o cursor)", "Mouse: TOUCHPAD (arrastar move o cursor)", "Mouse: TOQUE nativo (multitoque no PC)"]

    func togglePad() {
        pad.setEnabled(!pad.enabled)
    }

    private func releaseInputs() {
        pad.release()
        gamepad.stop()
    }

    func leave() {
        releaseInputs()
        timer?.invalidate()
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.stop() }
    }

    /// "Encerrar sessão": desconecta e pede ao PC para fechar o app (`quitApp`), sem prender a tela.
    func endSessionInBackground() {
        releaseInputs()
        timer?.invalidate()
        let s = session
        Task.detached(priority: .userInitiated) { await s.endSession() }
    }

    var report: String {
        let s = stats
        let info = AppInfo()
        var out = ["StormVR iOS \(info.version) (\(info.build)) commit \(info.shortCommit) — STREAMING (Fase 6)",
                   "app \(session.app.appName) · \(session.config.width)×\(session.config.height) @ \(session.config.fps) · \(session.config.bitrateKbps) kbps · áudio no PC \(session.config.localAudio ? "sim" : "não")",
                   "rede: \(s.streamingRemotely == 0 ? "local" : (s.streamingRemotely == 1 ? "remota" : "automática")) · pacote \(s.packetSize) B · formatos oferecidos \(s.formats)",
                   "vídeo: \(s.video.codec) \(s.video.size) · recebidos \(s.video.received) · decodificados \(s.video.decoded) · mostrados \(shown) · \(String(format: "%.0f", fps)) qps na tela",
                   String(format: "decodificação: %.1f ms (média %.1f) · erros %llu · IDR pedidos pelo decodificador %llu · IDR enviados ao PC %llu", s.video.lastDecodeMs, s.video.avgDecodeMs, s.video.errors, s.video.idrRequests, s.idrSent),
                   String(format: "latência LOCAL: PC (captura→envio) %.1f ms · chegada→decodificador %.1f ms · RTT %@", s.hostLatencyMs, s.networkLatencyMs,
                          s.rttMs.map { "\($0) ± \(s.rttVarMs ?? 0) ms" } ?? "—"),
                   String(format: "áudio: buffer %.0f ms · descartados %llu quadros · faltas %llu", s.audioBufferedMs, s.audioDropped, s.audioUnderruns),
                   "Não é a latência ponta a ponta (sem medição de foto do vídeo)."]
        if let e = s.video.lastError { out.append("último erro de vídeo: \(e)") }
        out.append("")
        out.append(contentsOf: log)
        return out.joined(separator: "\n")
    }
}

struct StreamScreen: View {
    @StateObject private var model: StreamModel
    @State private var menu = false
    @Environment(\.presentationMode) private var presentation

    init(client: NvHTTPClient, app: NvApp, store: MoonlightStore) {
        _model = StateObject(wrappedValue: StreamModel(client: client, app: app, store: store))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StreamDisplayRepresentable(view: model.display).ignoresSafeArea()
            if !model.status.isEmpty {
                Text(model.status).foregroundColor(.white).multilineTextAlignment(.center)
                    .padding(12).background(Color.black.opacity(0.6)).cornerRadius(10)
            }
            if model.showStats { statsOverlay }
            VStack {
                HStack {
                    Spacer()
                    Button { menu = true } label: {
                        Text("■").font(.system(size: 18)).foregroundColor(.white)
                            .frame(width: 44, height: 44).background(Color.purple.opacity(0.6)).clipShape(Circle())
                    }
                    .accessibilityLabel("Menu da transmissão")
                    .padding(14)
                }
                Spacer()
            }
        }
        .statusBar(hidden: true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            let l = HeadsetLandscape(rawValue: StormSettings().orientation) ?? .default
            OrientationLock.set(OrientationLock.mask(for: l))
            model.start()
        }
        .onDisappear {
            model.leave()
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationLock.set(.portrait)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            model.leave()            // como o Android ao sair da Activity: desconecta, o app continua no PC
        }
        .actionSheet(isPresented: $menu) {
            ActionSheet(title: Text("Moonlight"), buttons: [
                .destructive(Text("■ Encerrar sessão (fecha o app no PC)")) {
                    model.endSessionInBackground()          // sai na hora; o pedido ao PC segue em segundo plano
                    presentation.wrappedValue.dismiss()
                },
                .default(Text("⏏ Só sair (o PC continua rodando)")) { presentation.wrappedValue.dismiss() },
                .default(Text(StreamModel.mouseNames[model.mouseMode] + " — trocar")) { model.cycleMouse() },
                .default(Text("Gamepad → PC: " + (model.pad.enabled ? "LIGADO" : "desligado") + " (Start 2x alterna)")) { model.togglePad() },
                .default(Text(model.showStats ? "Esconder estatísticas" : "Mostrar estatísticas")) { model.showStats.toggle() },
                .default(Text("Copiar relatório")) { UIPasteboard.general.string = model.report },
                .cancel(Text("Fechar")),
            ])
        }
    }

    private var statsOverlay: some View { statsBox(model.stats, fps: model.fps) }

    private func statsBox(_ s: StreamSession.Stats, fps: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(s.video.codec) \(s.video.size) · \(String(format: "%.0f", fps)) qps na tela")
            Text(String(format: "decodificação %.1f ms · erros %llu · IDR %llu", s.video.avgDecodeMs, s.video.errors, s.video.idrRequests))
            Text(String(format: "PC %.1f ms · rede→decod. %.1f ms · RTT %@", s.hostLatencyMs, s.networkLatencyMs, s.rttMs.map { "\($0) ms" } ?? "—"))
            Text(String(format: "áudio buffer %.0f ms · faltas %llu", s.audioBufferedMs, s.audioUnderruns))
        }
        .font(.system(size: 11, design: .monospaced)).foregroundColor(.green)
        .padding(6).background(Color.black.opacity(0.55)).cornerRadius(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
        .allowsHitTesting(false)
    }
}
