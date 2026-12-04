import CoreVideo
import Darwin
import Foundation
import StormNative

/// O que fazer no PC antes de conectar (`NvConnection.startApp`, NvConnection.java:314-350). Puro e testável.
public enum StreamLaunchPlan: Equatable {
    case launch
    case resume
    case quitAndLaunch
    case fail(String)

    public static func decide(info: ServerInfo, app: NvApp) -> StreamLaunchPlan {
        guard info.pairStatus else { return .fail("Este aparelho não está pareado com o PC.") }
        let runningUUID = info.currentGameUUID ?? ""
        guard info.currentGame != 0 || !runningUUID.isEmpty else { return .launch }
        if info.currentGame == app.appId || (!runningUUID.isEmpty && runningUUID == app.appUUID) { return .resume }
        if app.appUUID == NvApp.remoteInputUUID { return .launch }      // "só entrada": não fecha o app em execução
        return .quitAndLaunch
    }

    /// Mensagens do Android para os códigos de erro do PC (470, 525, 599).
    public static func message(forHostCode code: Int) -> String? {
        switch code {
        case 470: return "Esta sessão não foi iniciada por este aparelho, então não pode ser retomada. Encerre a transmissão no outro aparelho ou no PC e tente de novo. (código 470)"
        case 525: return "O app está minimizado. Retome-o manualmente no PC ou encerre a sessão e transmita de novo. (código 525)"
        case 599: return "Esta sessão não foi iniciada por este aparelho, então não pode ser encerrada daqui. Encerre no outro aparelho ou no PC. (código 599)"
        default: return nil
        }
    }
}

/// Rede local ou remota (`detectServerConnectionType`). No iOS: PC na mesma sub-rede de uma interface ativa = local;
/// senão automático (o moonlight-common-c decide). Puro na comparação, testável.
public enum StreamNetwork {
    public static let local: Int32 = 0, remote: Int32 = 1, auto: Int32 = 2

    public static func sameSubnet(_ a: UInt32, _ b: UInt32, mask: UInt32) -> Bool { mask != 0 && (a & mask) == (b & mask) }

    public static func ipv4(_ s: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, s, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    public static func connectionType(host: String) -> Int32 {
        guard let target = ipv4(host) else { return auto }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return auto }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            let flags = Int32(i.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), let m = i.pointee.ifa_netmask else { continue }
            let name = String(cString: i.pointee.ifa_name)
            if name.hasPrefix("utun") || name.hasPrefix("ipsec") { continue }        // VPN: não decide como local
            let addr = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if sameSubnet(addr, target, mask: mask) { return local }
        }
        return auto
    }
}

/// Uma sessão de streaming do Apollo/Sunshine (porte de `MoonlightSession.java` + `NvConnection.start`).
/// Vídeo pelo VideoToolbox (`StreamVideoDecoder`), áudio pelo AVAudioEngine (`StreamAudioPlayer`), entradas pela ponte C.
public final class StreamSession {
    public enum State: Equatable { case idle, starting(String), streaming, ended(code: Int32, message: String) }

    public struct Config {
        public var width: Int, height: Int, fps: Int, bitrateKbps: Int, localAudio: Bool
        public init(width: Int, height: Int, fps: Int, bitrateKbps: Int, localAudio: Bool) {
            self.width = width; self.height = height; self.fps = fps; self.bitrateKbps = bitrateKbps; self.localAudio = localAudio
        }
        public init(store: MoonlightStore) {
            self.init(width: store.width, height: store.height, fps: store.fps, bitrateKbps: store.bitrateKbps, localAudio: store.localAudio)
        }
    }

    public struct Stats: Equatable {
        public var video = StreamVideoDecoder.Stats()
        public var audioBufferedMs = 0.0
        public var audioDropped: UInt64 = 0
        public var audioUnderruns: UInt64 = 0
        public var rttMs: UInt32?
        public var rttVarMs: UInt32?
        public var hostLatencyMs = 0.0
        public var networkLatencyMs = 0.0         // receiveTime do quadro → entregue ao decodificador
        public var streamingRemotely: Int32 = 2
        public var packetSize: Int32 = 1392
        public var formats = ""
        public var idrSent: UInt64 = 0            // pedidos de quadro completo enviados (keep-alive + recuperação)
        public init() {}
    }

    /// Mudanças de estado e mensagens (thread qualquer).
    public var onState: ((State) -> Void)?
    public var onLog: ((String) -> Void)?
    /// Cada imagem decodificada (thread do VideoToolbox).
    public var onFrame: ((CVPixelBuffer) -> Void)?

    public let video = StreamVideoDecoder()
    public let audio = StreamAudioPlayer()
    public let client: NvHTTPClient
    public let app: NvApp
    public let config: Config

    private let lock = NSLock()
    private var state: State = .idle
    private var stopped = false
    private var connected = false
    private var lastMessage = ""
    private var keepAliveThread: Thread?
    private var info = Stats()
    private var retained: Unmanaged<StreamSession>?

    /// Uma conexão por vez no moonlight-common-c (o `connectionAllowed` do Android).
    private static let connectionGate = DispatchSemaphore(value: 1)

    public init(client: NvHTTPClient, app: NvApp, config: Config) {
        self.client = client; self.app = app; self.config = config
        video.onFrame = { [weak self] pb, _ in self?.onFrame?(pb) }
    }

    public var currentState: State { lock.lock(); defer { lock.unlock() }; return state }

    public var stats: Stats {
        lock.lock(); var s = info; lock.unlock()
        s.video = video.stats
        let a = audio.stats
        s.audioBufferedMs = a.bufferedMs; s.audioDropped = a.dropped; s.audioUnderruns = a.underruns
        var rtt: UInt32 = 0, v: UInt32 = 0
        if connected, storm_stream_rtt(&rtt, &v) != 0 { s.rttMs = rtt; s.rttVarMs = v }
        return s
    }

    private func set(_ s: State) {
        lock.lock(); state = s; lock.unlock()
        onState?(s)
    }

    private func log(_ m: String) { onLog?(m) }

    // MARK: início

    public func start() {
        set(.starting("Conectando ao PC…"))
        Task.detached(priority: .userInitiated) { [self] in
            do {
                guard let params = try await self.prepare() else { return }
                self.connect(params)
            } catch {
                let msg = (error as? NvHTTPError)?.description ?? error.localizedDescription
                if case NvHTTPError.hostResponse(let code, _) = error, let m = StreamLaunchPlan.message(forHostCode: code) {
                    self.finish(code: Int32(code), message: m)
                } else {
                    self.finish(code: -1, message: msg)
                }
            }
        }
    }

    private struct Prepared {
        var info: ServerInfo
        var rtsp: String?
        var riKey: [UInt8]
        var riKeyId: Int32
        var formats: Int32
        var remote: Int32
        var packetSize: Int32
    }

    /// `startApp()`: serverinfo, decisão launch/resume/quit e o pedido ao PC.
    private func prepare() async throws -> Prepared? {
        let si = try await client.serverInfo(likelyOnline: true)
        log("PC: \(si.hostname) · versão \(si.appVersion)\(si.gfeVersion.map { " · GFE \($0)" } ?? "") · codecs 0x\(String(si.serverCodecModeSupport, radix: 16))")
        var formats: Int32 = 0x0001                                       // VIDEO_FORMAT_H264
        if StreamVideoDecoder.hevcSupported { formats |= 0x0100 }        // VIDEO_FORMAT_H265
        let remote = StreamNetwork.connectionType(host: client.host)
        let packet: Int32 = remote == StreamNetwork.remote ? 1024 : 1392
        let riKey = try StormCrypto.random(16)
        let riKeyId = try StormCrypto.random(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }

        var p = LaunchParameters(appId: app.appId, appUUID: app.appUUID.isEmpty ? nil : app.appUUID,
                                 width: config.width, height: config.height, fps: Float(config.fps),
                                 riKey: riKey, riKeyId: riKeyId, localAudio: config.localAudio,
                                 coreQuery: NativeLibraries.moonlightLaunchQuery)
        p.hdr = false
        var rtsp: String?
        switch StreamLaunchPlan.decide(info: si, app: app) {
        case .fail(let m):
            finish(code: -1, message: m); return nil
        case .resume:
            set(.starting("Retomando \(app.appName)…"))
            let r = try await client.launch(.resume, p)
            guard r.accepted else { finish(code: -1, message: "Não foi possível retomar a sessão no PC."); return nil }
            rtsp = r.rtspSessionURL
        case .quitAndLaunch:
            set(.starting("Fechando o app aberto no PC…"))
            guard try await client.cancel() else { finish(code: -1, message: "O PC não fechou a sessão anterior. Feche-a no PC."); return nil }
            fallthrough
        case .launch:
            set(.starting("Abrindo \(app.appName)…"))
            let r = try await client.launch(.launch, p)
            guard r.accepted else { finish(code: -1, message: "O PC não abriu o app."); return nil }
            rtsp = r.rtspSessionURL
        }
        lock.lock()
        let stop = stopped
        info.streamingRemotely = remote; info.packetSize = packet
        info.formats = formats & 0x0100 != 0 ? "H.264, HEVC" : "H.264"
        lock.unlock()
        if stop { return nil }
        return Prepared(info: si, rtsp: rtsp, riKey: riKey, riKeyId: riKeyId, formats: formats, remote: remote, packetSize: packet)
    }

    /// `MoonBridge.startConnection` numa thread própria (bloqueia até conectar ou falhar).
    private func connect(_ p: Prepared) {
        Self.connectionGate.wait()
        lock.lock(); let stop = stopped; lock.unlock()
        if stop { Self.connectionGate.signal(); return }
        set(.starting("Iniciando a transmissão…"))
        retained = Unmanaged.passRetained(self)
        let ctx = retained!.toOpaque()

        var cb = StormStreamCallbacks()
        cb.ctx = ctx
        cb.stage = { c, name, failed, err in
            let s = Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue()
            let n = name.map { String(cString: $0) } ?? "?"
            if failed != 0 { s.lock.lock(); s.lastMessage = "Falha em \(n) (código \(err))"; s.lock.unlock(); s.log(s.lastMessage) }
            else { s.set(.starting("Iniciando: \(n)")) }
        }
        cb.started = { c in Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue().didStart() }
        cb.terminated = { c, err in Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue().didTerminate(err) }
        cb.status = { c, st in
            Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue().log(st == 0 ? "conexão: boa" : "conexão: ruim (perda de pacotes)")
        }
        cb.log = { c, m in
            guard let m = m else { return }
            let s = Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue()
            let text = String(cString: m)
            if text.hasPrefix("IDR frame request sent") {          // keep-alive a cada 1,2 s: só conta
                s.lock.lock(); s.info.idrSent &+= 1; s.lock.unlock(); return
            }
            s.log("core: " + text)
        }
        cb.videoSetup = { c, fmt, w, h, fps in
            let s = Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue()
            let r = s.video.setup(videoFormat: fmt, width: w, height: h)
            s.log("vídeo: \(StreamCodec(videoFormat: fmt)?.name ?? "?") \(w)×\(h) @ \(fps)\(r != 0 ? " — SEM SUPORTE" : "")")
            return r
        }
        cb.videoFrame = { c, data, len, _, num, recvMs, hostTenths in
            let s = Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue()
            guard let data = data else { return 0 }
            s.noteFrame(receiveMs: recvMs, hostTenths: hostTenths)
            return s.video.submit(UnsafeRawBufferPointer(start: data, count: Int(len)), frameNumber: num)
        }
        cb.audioInit = { c, rate, ch, spf in
            let s = Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue()
            let r = s.audio.start(sampleRate: Int(rate), channels: Int(ch), samplesPerFrame: Int(spf))
            s.log("áudio: Opus \(rate) Hz, \(ch) canais, \(spf) amostras por pacote\(r != 0 ? " — falhou: \(s.audio.failure ?? "")" : "")")
            return r
        }
        cb.audioCleanup = { c in Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue().audio.stop() }
        cb.audioPcm = { c, pcm, frames, _ in
            guard let pcm = pcm else { return }
            Unmanaged<StreamSession>.fromOpaque(c!).takeUnretainedValue().audio.play(pcm, frames: Int(frames))
        }

        let host = client.host
        let rc: Int32 = host.withCString { a in
            p.info.appVersion.withCString { v in
                withOptionalCString(p.info.gfeVersion) { g in
                    withOptionalCString(p.rtsp) { r in
                        var sp = StormStreamParams()
                        sp.address = a; sp.appVersion = v; sp.gfeVersion = g; sp.rtspSessionUrl = r
                        sp.serverCodecModeSupport = Int32(truncatingIfNeeded: p.info.serverCodecModeSupport)
                        sp.width = Int32(config.width); sp.height = Int32(config.height); sp.fps = Int32(config.fps)
                        sp.bitrateKbps = Int32(config.bitrateKbps)
                        sp.packetSize = p.packetSize
                        sp.streamingRemotely = p.remote
                        sp.supportedVideoFormats = p.formats
                        sp.clientRefreshRateX100 = Int32(config.fps * 100)
                        sp.colorSpace = 1            // COLORSPACE_REC_709 (getPreferredColorSpace do Android)
                        sp.colorRange = 0            // COLOR_RANGE_LIMITED
                        withUnsafeMutableBytes(of: &sp.riKey) { dst in p.riKey.withUnsafeBytes { dst.copyMemory(from: $0) } }
                        sp.riKeyId = p.riKeyId
                        return storm_stream_start(&sp, &cb)
                    }
                }
            }
        }
        if rc != 0 {
            Self.connectionGate.signal()
            retained?.release(); retained = nil
            lock.lock(); let m = lastMessage; lock.unlock()
            finish(code: rc, message: m.isEmpty ? "Não foi possível iniciar a transmissão (código \(rc))." : m)
            return
        }
        lock.lock(); let stopNow = stopped; lock.unlock()
        if stopNow { teardownConnection() }
    }

    private func noteFrame(receiveMs: UInt64, hostTenths: UInt16) {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)              // mesmo relógio do PltGetMillis do moonlight-common-c
        let now = UInt64(ts.tv_sec) * 1000 + UInt64(ts.tv_nsec) / 1_000_000
        lock.lock()
        let net = now >= receiveMs && receiveMs > 0 ? Double(now - receiveMs) : 0
        info.networkLatencyMs = info.networkLatencyMs == 0 ? net : info.networkLatencyMs * 0.95 + net * 0.05
        let h = Double(hostTenths) / 10
        info.hostLatencyMs = info.hostLatencyMs == 0 ? h : info.hostLatencyMs * 0.95 + h * 0.05
        lock.unlock()
    }

    private func didStart() {
        lock.lock(); connected = true; lock.unlock()
        startKeepAlive()
        set(.streaming)
    }

    private func didTerminate(_ err: Int32) {
        lock.lock(); let wasStopped = stopped; let m = lastMessage; lock.unlock()
        log("conexão encerrada (código \(err))")
        DispatchQueue.global().async { self.teardownConnection() }
        if !wasStopped { finish(code: err, message: m.isEmpty ? Self.describe(err) : m) }
    }

    static func describe(_ err: Int32) -> String {
        switch err {
        case 0: return "O PC encerrou a transmissão."
        case -100: return "Nenhum vídeo chegou do PC (firewall ou rede bloqueando as portas UDP do Apollo)."
        case -101: return "O vídeo parou de chegar do PC."
        case -102: return "A conexão caiu logo no início."
        case -103: return "O PC bloqueou a captura (conteúdo protegido)."
        default: return "A transmissão caiu (código \(err))."
        }
    }

    /// Watchdog de imagem parada do StormVR (`startKeepAlive`): pede um quadro novo a cada 1,2 s enquanto conectado.
    private func startKeepAlive() {
        let t = Thread { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: 1.2)
                guard let s = self else { return }
                s.lock.lock(); let go = s.connected && !s.stopped; s.lock.unlock()
                if !go { return }
                storm_stream_request_idr()
            }
        }
        t.name = "StormVR-VideoKeepAlive"
        keepAliveThread = t
        t.start()
    }

    private func finish(code: Int32, message: String) {
        lock.lock()
        if case .ended = state { lock.unlock(); return }
        lock.unlock()
        set(.ended(code: code, message: message))
    }

    // MARK: fim

    /// Desconecta (o app continua aberto no PC). Bloqueante: chame fora da thread principal se quiser.
    public func stop() {
        lock.lock(); let was = stopped; stopped = true; lock.unlock()
        if was { return }
        teardownConnection()
        finish(code: 0, message: "Transmissão encerrada.")
    }

    private func teardownConnection() {
        lock.lock()
        let wasConnected = connected || retained != nil
        connected = false
        let r = retained; retained = nil
        lock.unlock()
        guard wasConnected, r != nil else { return }
        storm_stream_stop()
        video.teardown()
        audio.stop()
        Self.connectionGate.signal()
        r?.release()
    }

    /// "Encerrar sessão": desconecta e manda o PC fechar o app (`endSession` → `quitApp`).
    public func endSession() async {
        stop()
        do {
            let ok = try await client.cancel()
            log(ok ? "PC: app encerrado" : "PC: não encerrou o app (cancel=0)")
        } catch {
            log("PC: falha ao encerrar o app: \((error as? NvHTTPError)?.description ?? error.localizedDescription)")
        }
    }
}

private func withOptionalCString<R>(_ s: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let s = s else { return body(nil) }
    return s.withCString { body($0) }
}
