import AVFoundation
import Foundation

/// Anel de PCM (Float intercalado) entre a thread de áudio do moonlight-common-c e a do Core Audio. Puro e testável.
/// Limita a latência: se acumular mais que `maxFrames`, descarta o mais antigo até `targetFrames` (como o
/// AudioTrack do Android, que roda com buffer pequeno e não deixa o atraso crescer).
public final class PCMRing {
    public let channels: Int
    public let capacity: Int            // em quadros (amostras por canal)
    public var maxFrames: Int
    public var targetFrames: Int
    /// Reserva antes de tocar (e de novo depois de esvaziar): evita tocar aos pedaços quando a rede oscila.
    public var primeFrames: Int
    private var primed = false
    private var buf: [Float]
    private var head = 0                // índice de leitura, em quadros
    private var count = 0
    private let lock = NSLock()
    public private(set) var dropped: UInt64 = 0          // quadros descartados por excesso
    public private(set) var underruns: UInt64 = 0        // leituras com falta (completadas com silêncio)

    public init(channels: Int, capacity: Int, maxFrames: Int, targetFrames: Int, primeFrames: Int = 0) {
        self.channels = channels; self.capacity = capacity; self.primeFrames = primeFrames
        self.maxFrames = min(maxFrames, capacity); self.targetFrames = min(targetFrames, maxFrames)
        buf = [Float](repeating: 0, count: channels * capacity)
    }

    public var available: Int { lock.lock(); defer { lock.unlock() }; return count }

    public func write(_ pcm: UnsafePointer<Int16>, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        let n = min(frames, capacity)
        let src = pcm + (frames - n) * channels
        if count + n > capacity { let drop = count + n - capacity; head = (head + drop) % capacity; count -= drop; dropped &+= UInt64(drop) }
        var w = (head + count) % capacity
        for f in 0..<n {
            for c in 0..<channels { buf[w * channels + c] = Float(src[f * channels + c]) / 32768 }
            w = (w + 1) % capacity
        }
        count += n
        if count > maxFrames {
            let drop = count - targetFrames
            head = (head + drop) % capacity; count -= drop; dropped &+= UInt64(drop)
        }
    }

    /// Lê `frames` quadros em canais separados (`out[c]`); o que faltar vira silêncio. Devolve quantos eram reais.
    @discardableResult
    public func read(into out: [UnsafeMutablePointer<Float>], frames: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        if !primed && count >= max(primeFrames, 1) { primed = true }
        let n = primed ? min(frames, count) : 0
        if primed && count <= frames { primed = primeFrames == 0 }     // esvaziou: volta a juntar a reserva
        for f in 0..<n {
            let r = (head + f) % capacity
            for c in 0..<min(channels, out.count) { out[c][f] = buf[r * channels + c] }
        }
        if n < frames {
            for c in 0..<out.count { for f in n..<frames { out[c][f] = 0 } }
            underruns &+= 1
        }
        head = (head + n) % capacity; count -= n
        return n
    }
}

/// Toca o áudio do stream (Opus já decodificado na ponte C) pelo AVAudioEngine, no lugar do `AndroidAudioRenderer`.
public final class StreamAudioPlayer {
    private var engine: AVAudioEngine?
    private var ring: PCMRing?
    public private(set) var sampleRate = 48000
    public private(set) var channels = 2
    public private(set) var failure: String?

    public init() {}

    /// `init` do renderizador de áudio. 0 = ok.
    public func start(sampleRate: Int, channels: Int, samplesPerFrame: Int) -> Int32 {
        stop()
        self.sampleRate = sampleRate; self.channels = channels
        // reserva de ~40 ms antes de tocar (e depois de esvaziar), alvo ~40 ms, teto ~120 ms; capacidade de 0,5 s
        let r = PCMRing(channels: channels, capacity: sampleRate / 2, maxFrames: sampleRate * 120 / 1000,
                        targetFrames: max(samplesPerFrame * 4, sampleRate * 40 / 1000),
                        primeFrames: max(samplesPerFrame * 4, sampleRate * 40 / 1000))
        ring = r
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? s.setPreferredIOBufferDuration(0.01)
            try s.setActive(true)
            let e = AVAudioEngine()
            guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                          channels: AVAudioChannelCount(channels), interleaved: false) else { throw Failure.format }
            let node = AVAudioSourceNode(format: fmt) { _, _, frames, abl -> OSStatus in
                let list = UnsafeMutableAudioBufferListPointer(abl)
                let outs = list.compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
                r.read(into: outs, frames: Int(frames))
                return noErr
            }
            e.attach(node)
            e.connect(node, to: e.mainMixerNode, format: fmt)
            try e.start()
            engine = e
            failure = nil
            return 0
        } catch {
            failure = "áudio: \(error.localizedDescription)"
            return -1
        }
    }

    public func play(_ pcm: UnsafePointer<Int16>, frames: Int) { ring?.write(pcm, frames: frames) }

    public func stop() {
        engine?.stop(); engine = nil; ring = nil
    }

    public var stats: (bufferedMs: Double, dropped: UInt64, underruns: UInt64) {
        guard let r = ring else { return (0, 0, 0) }
        return (Double(r.available) * 1000 / Double(max(sampleRate, 1)), r.dropped, r.underruns)
    }

    enum Failure: Error { case format }
}
