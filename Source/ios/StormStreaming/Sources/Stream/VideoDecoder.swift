import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Codec do stream (`videoFormat` do moonlight-common-c).
public enum StreamCodec: Equatable {
    case h264, hevc, av1

    public init?(videoFormat: Int32) {
        if videoFormat & 0x000F != 0 { self = .h264 }          // VIDEO_FORMAT_MASK_H264
        else if videoFormat & 0x0F00 != 0 { self = .hevc }     // VIDEO_FORMAT_MASK_H265
        else if videoFormat & 0xF000 != 0 { self = .av1 }      // VIDEO_FORMAT_MASK_AV1
        else { return nil }
    }

    public var name: String { self == .h264 ? "H.264" : (self == .hevc ? "HEVC" : "AV1") }
}

/// Utilitários Annex B (puros, testáveis): separa as NAL units pelos códigos de início e classifica.
public enum AnnexB {
    /// Faixas (sem o código de início) de cada NAL unit.
    public static func units(_ p: UnsafeRawBufferPointer) -> [Range<Int>] {
        let n = p.count
        var starts: [(code: Int, payload: Int)] = []
        var i = 0
        while i + 2 < n {
            if p[i] == 0 && p[i + 1] == 0 {
                if p[i + 2] == 1 { starts.append((i, i + 3)); i += 3; continue }
                if i + 3 < n && p[i + 2] == 0 && p[i + 3] == 1 { starts.append((i, i + 4)); i += 4; continue }
            }
            i += 1
        }
        var out: [Range<Int>] = []
        for (k, s) in starts.enumerated() {
            let end = k + 1 < starts.count ? starts[k + 1].code : n
            if end > s.payload { out.append(s.payload..<end) }
        }
        return out
    }

    public enum Kind: Equatable { case vps, sps, pps, picture }

    public static func kind(_ firstByte: UInt8, codec: StreamCodec) -> Kind {
        switch codec {
        case .h264:
            switch firstByte & 0x1F { case 7: return .sps; case 8: return .pps; default: return .picture }
        case .hevc, .av1:
            switch (firstByte >> 1) & 0x3F { case 32: return .vps; case 33: return .sps; case 34: return .pps; default: return .picture }
        }
    }

    /// NAL units de imagem em formato AVCC/HVCC (tamanho de 4 bytes big-endian + NAL).
    public static func lengthPrefixed(_ p: UnsafeRawBufferPointer, _ ranges: [Range<Int>]) -> Data {
        var d = Data(capacity: ranges.reduce(0) { $0 + $1.count + 4 })
        for r in ranges {
            var be = UInt32(r.count).bigEndian
            withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
            d.append(contentsOf: UnsafeRawBufferPointer(rebasing: p[r]))
        }
        return d
    }
}

/// Decodificador por hardware (VideoToolbox) dos quadros do stream, no lugar do `MediaCodecDecoderRenderer`.
/// Entrada: quadros inteiros em Annex B (vindos de `submitDecodeUnit`). Saída: `CVPixelBuffer` 4:2:0 compatível com
/// Metal (para a tela cheia agora e para a textura da Sala VR na Fase 7).
public final class StreamVideoDecoder {
    public struct Stats: Equatable {
        public var codec = "—"
        public var size = "—"
        public var received: UInt64 = 0
        public var decoded: UInt64 = 0
        public var errors: UInt64 = 0
        public var idrRequests: UInt64 = 0
        public var lastDecodeMs = 0.0
        public var avgDecodeMs = 0.0
        public var lastError: String?
    }

    /// Chamado na thread do VideoToolbox com cada imagem decodificada.
    public var onFrame: ((CVPixelBuffer, _ frameNumber: Int32) -> Void)?

    private let lock = NSLock()
    private var codec: StreamCodec = .h264
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var params: [AnnexB.Kind: Data] = [:]
    private var st = Stats()

    public init() {}
    deinit { teardown() }

    public var stats: Stats { lock.lock(); defer { lock.unlock() }; return st }

    public static var hevcSupported: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) }
    public static var av1Supported: Bool {
        if #available(iOS 17.0, *) { return VTIsHardwareDecodeSupported(0x6176_3031)        // 'av01' }
        return false
    }

    /// `setup` do moonlight-common-c. 0 = ok.
    public func setup(videoFormat: Int32, width: Int32, height: Int32) -> Int32 {
        guard let c = StreamCodec(videoFormat: videoFormat), c != .av1 else {
            lock.lock(); st.lastError = "formato de vídeo sem suporte (0x\(String(videoFormat, radix: 16)))"; lock.unlock()
            return -1
        }
        teardown()
        lock.lock()
        codec = c
        st = Stats(); st.codec = c.name; st.size = "\(width)×\(height)"
        lock.unlock()
        return 0
    }

    public func teardown() {
        lock.lock(); let s = session; session = nil; format = nil; params = [:]; lock.unlock()
        if let s = s { VTDecompressionSessionWaitForAsynchronousFrames(s); VTDecompressionSessionInvalidate(s) }
    }

    /// `submitDecodeUnit`. Devolve 0 (DR_OK) ou -1 (DR_NEED_IDR).
    public func submit(_ data: UnsafeRawBufferPointer, frameNumber: Int32) -> Int32 {
        lock.lock(); st.received &+= 1; let codec = self.codec; lock.unlock()
        let units = AnnexB.units(data)
        var picture: [Range<Int>] = []
        var newParams: [AnnexB.Kind: Data] = [:]
        for r in units {
            let k = AnnexB.kind(data[r.lowerBound], codec: codec)
            if k == .picture { picture.append(r) } else { newParams[k] = Data(UnsafeRawBufferPointer(rebasing: data[r])) }
        }
        if !newParams.isEmpty && !updateFormat(newParams, codec: codec) { return needIdr("parâmetros de vídeo inválidos") }
        lock.lock(); let fmt = format; let sess = session; lock.unlock()
        guard let f = fmt, let s = sess else { return picture.isEmpty ? 0 : needIdr("sem parâmetros (aguardando IDR)") }
        if picture.isEmpty { return 0 }

        var block: CMBlockBuffer?
        let payload = AnnexB.lengthPrefixed(data, picture)
        let len = payload.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: len,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: len, flags: 0, blockBufferOut: &block) == noErr, let bb = block
        else { return needIdr("memória") }
        let copied = payload.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: len) }
        guard copied == noErr else { return needIdr("memória") }
        var sample: CMSampleBuffer?
        var size = len
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: f, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sb = sample
        else { return needIdr("amostra") }

        let t0 = ProcessInfo.processInfo.systemUptime
        var info = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(s, sampleBuffer: sb, flags: [], infoFlagsOut: &info) { [weak self] st, _, image, _, _ in
            guard let self = self else { return }
            let ms = (ProcessInfo.processInfo.systemUptime - t0) * 1000
            guard st == noErr, let img = image else {
                self.lock.lock(); self.st.errors &+= 1; self.st.lastError = "VideoToolbox \(st)"; self.lock.unlock()
                return
            }
            self.lock.lock()
            self.st.decoded &+= 1; self.st.lastDecodeMs = ms
            self.st.avgDecodeMs = self.st.decoded == 1 ? ms : self.st.avgDecodeMs * 0.95 + ms * 0.05
            self.lock.unlock()
            self.onFrame?(img, frameNumber)
        }
        if status != noErr {
            if status == kVTInvalidSessionErr {           // app voltou do segundo plano: recria a sessão no próximo IDR
                lock.lock(); session = nil; format = nil; lock.unlock()
            }
            return needIdr("VideoToolbox \(status)")
        }
        return 0
    }

    private func needIdr(_ why: String) -> Int32 {
        lock.lock(); st.errors &+= 1; st.idrRequests &+= 1; st.lastError = why; lock.unlock()
        return -1
    }

    private func updateFormat(_ np: [AnnexB.Kind: Data], codec: StreamCodec) -> Bool {
        lock.lock()
        var merged = params
        for (k, v) in np { merged[k] = v }
        let unchanged = merged == params && format != nil
        lock.unlock()
        if unchanged { return true }
        let order: [AnnexB.Kind] = codec == .h264 ? [.sps, .pps] : [.vps, .sps, .pps]
        let sets = order.compactMap { merged[$0] }
        guard sets.count == order.count else { lock.lock(); params = merged; lock.unlock(); return true }   // espera o resto

        var fmt: CMFormatDescription?
        let status: OSStatus = Self.withPointers(sets) { ptrs, sizes in
            if codec == .h264 {
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                    parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fmt)
            }
            return CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fmt)
        }
        guard status == noErr, let f = fmt else { return false }

        lock.lock()
        let old = session
        let reuse = old.map { VTDecompressionSessionCanAcceptFormatDescription($0, formatDescription: f) } ?? false
        lock.unlock()
        var sess = reuse ? old : nil
        if !reuse {
            if let o = old { VTDecompressionSessionWaitForAsynchronousFrames(o); VTDecompressionSessionInvalidate(o) }
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var s: VTDecompressionSession?
            let spec: [String: Any] = [:]
            guard VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: f,
                                               decoderSpecification: spec as CFDictionary,
                                               imageBufferAttributes: attrs as CFDictionary,
                                               outputCallback: nil, decompressionSessionOut: &s) == noErr, let ns = s
            else { return false }
            VTSessionSetProperty(ns, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
            sess = ns
        }
        lock.lock(); params = merged; format = f; session = sess; lock.unlock()
        return true
    }

    private static func withPointers<R>(_ sets: [Data], _ body: ([UnsafePointer<UInt8>], [Int]) -> R) -> R {
        let copies = sets.map { d -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: max(d.count, 1))
            d.copyBytes(to: p, count: d.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        return body(copies.map { UnsafePointer($0) }, sets.map { $0.count })
    }
}
