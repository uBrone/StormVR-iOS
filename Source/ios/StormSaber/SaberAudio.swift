import AVFoundation
import Foundation
import StormNative

/// Áudio do StormSaber (no lugar do MediaPlayer do Android): .ogg/.egg (Ogg Vorbis, o formato do BeatSaver) pelo
/// stb_vorbis; .wav/.mp3/.m4a/.aac/.caf pelo AVAudioFile. Decodifica em segundo plano e toca com AVAudioEngine.
public final class SaberAudio: SaberAudioClock {
    public enum Failure: Error { case decode(String) }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var buffer: AVAudioPCMBuffer?
    private var startFrame: AVAudioFramePosition = 0
    private var token = 0
    private let lock = NSLock()
    private var _ready = false
    private var _hasAudio = false
    private var started = false
    private var loadedURL: URL?
    public var onFinished: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var volume: Float = 1 { didSet { node.volume = volume } }

    public init() {
        engine.attach(node)
    }

    public var ready: Bool { lock.lock(); defer { lock.unlock() }; return _ready }
    public var hasAudio: Bool { lock.lock(); defer { lock.unlock() }; return _hasAudio }

    /// Duração (s) do áudio carregado.
    public var duration: Double { buffer.map { Double($0.frameLength) / $0.format.sampleRate } ?? 0 }

    /// Posição atual (s) enquanto toca.
    public var position: Double? {
        guard started, node.isPlaying, let b = buffer, let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt) else { return nil }
        return Double(startFrame + pt.sampleTime) / b.format.sampleRate
    }

    /// Carrega (em segundo plano). Sem arquivo: fica pronto sem áudio (o jogo toca em silêncio, como no Android).
    public func load(_ url: URL?, then: ((Bool) -> Void)? = nil) {
        stop()
        if let url = url, url == loadedURL, buffer != nil {                    // mesma música (prévia → jogo): sem decodificar de novo
            lock.lock(); _ready = true; _hasAudio = true; lock.unlock(); then?(true); return
        }
        loadedURL = nil
        lock.lock(); token += 1; let my = token; _ready = false; _hasAudio = false; lock.unlock()
        guard let url = url else { lock.lock(); _ready = true; lock.unlock(); then?(false); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Result { try Self.decode(url) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.lock.lock(); let current = self.token == my; self.lock.unlock()
                guard current else { return }
                switch r {
                case .success(let b): self.buffer = b; self.loadedURL = url; self.lock.lock(); self._ready = true; self._hasAudio = true; self.lock.unlock(); then?(true)
                case .failure(let e):
                    self.buffer = nil
                    self.lock.lock(); self._ready = true; self.lock.unlock()                  // erro: toca em silêncio
                    self.onError?("Áudio: \(e)"); then?(false)
                }
            }
        }
    }

    static func decode(_ url: URL) throws -> AVAudioPCMBuffer {
        let ext = url.pathExtension.lowercased()
        if ext == "ogg" || ext == "egg" { return try decodeVorbis(url) }
        let f = try AVAudioFile(forReading: url)
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw Failure.decode("memória") }
        try f.read(into: b)
        return b
    }

    static func decodeVorbis(_ url: URL) throws -> AVAudioPCMBuffer {
        var ch: Int32 = 0, rate: Int32 = 0
        var pcm: UnsafeMutablePointer<Int16>?
        let n = url.withUnsafeFileSystemRepresentation { p in storm_vorbis_decode_file(p, &ch, &rate, &pcm) }
        defer { if let p = pcm { storm_vorbis_free(p) } }
        guard n > 0, ch > 0, rate > 0, let src = pcm,
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: AVAudioChannelCount(ch), interleaved: false),
              let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)), let out = b.floatChannelData
        else { throw Failure.decode("Ogg Vorbis inválido (\(url.lastPathComponent))") }
        b.frameLength = AVAudioFrameCount(n)
        let c = Int(ch)
        for k in 0..<c {
            let dst = out[k]
            for i in 0..<Int(n) { dst[i] = Float(src[i * c + k]) / 32768 }
        }
        return b
    }

    /// Toca do começo (jogo).
    public func play() { play(from: 0) }

    /// Toca a partir de `seconds` (a prévia do menu começa aos 40 s, como o MainMenu.cs).
    public func play(from seconds: Double) {
        guard let b = buffer else { return }
        stopNode()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { onError?("Sessão de áudio: \(error.localizedDescription)") }
        engine.connect(node, to: engine.mainMixerNode, format: b.format)
        let sr = b.format.sampleRate
        let start = AVAudioFramePosition(min(max(seconds, 0) * sr, Double(b.frameLength)))
        startFrame = start
        let count = AVAudioFrameCount(AVAudioFramePosition(b.frameLength) - start)
        guard count > 0 else { onFinished?(); return }
        let seg: AVAudioPCMBuffer
        if start == 0 { seg = b }
        else {
            guard let s = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: count), let si = s.floatChannelData, let bi = b.floatChannelData else { return }
            s.frameLength = count
            for k in 0..<Int(b.format.channelCount) { si[k].update(from: bi[k] + Int(start), count: Int(count)) }
            seg = s
        }
        lock.lock(); let my = token; lock.unlock()
        node.scheduleBuffer(seg, at: nil, options: []) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.lock.lock(); let current = self.token == my && self.started; self.lock.unlock()
                if current { self.started = false; self.onFinished?() }
            }
        }
        do { try engine.start() } catch { onError?("AVAudioEngine: \(error.localizedDescription)"); return }
        node.volume = volume
        node.play()
        started = true
    }

    public func pause() { if started { node.pause() } }
    public func resume() { if started { node.play() } }

    private func stopNode() {
        started = false
        lock.lock(); token += 1; lock.unlock()
        node.stop()
    }

    public func stop() {
        stopNode()
        engine.stop()
    }
}
