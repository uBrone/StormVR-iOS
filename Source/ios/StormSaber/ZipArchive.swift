import Compression
import Foundation

/// Leitor mínimo de ZIP (diretório central + entradas "stored" e "deflate") com o framework Compression do iOS:
/// o Foundation não abre .zip. Cobre os pacotes do BeatSaver (Info.dat, mapas, áudio e capa). Sem ZIP64 nem criptografia.
public enum ZipArchive {
    public enum Failure: Error, Equatable { case notZip, unsupported(String), corrupt(String) }

    public struct Entry: Equatable {
        public let name: String
        public let method: UInt16
        public let compressedSize: Int
        public let size: Int
        let localOffset: Int
        public var isDirectory: Bool { name.hasSuffix("/") }
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 { UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> UInt32 { UInt32(u16(d, o)) | UInt32(u16(d, o + 2)) << 16 }

    /// Entradas do diretório central.
    public static func entries(_ d: Data) throws -> [Entry] {
        guard d.count >= 22 else { throw Failure.notZip }
        // fim do diretório central: assinatura 0x06054b50 nos últimos 22 + 65535 bytes (comentário)
        var eocd = -1
        var i = d.count - 22
        let lowest = max(0, d.count - 22 - 65535)
        while i >= lowest { if u32(d, i) == 0x0605_4b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw Failure.notZip }
        let count = Int(u16(d, eocd + 10))
        let cdOffset = Int(u32(d, eocd + 16))
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF { throw Failure.unsupported("ZIP64") }
        var out: [Entry] = []
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x0201_4b50 else { throw Failure.corrupt("diretório central") }
            let flags = u16(d, p + 8)
            if flags & 1 != 0 { throw Failure.unsupported("ZIP com senha") }
            let method = u16(d, p + 10)
            let csize = Int(u32(d, p + 20)), size = Int(u32(d, p + 24))
            let nlen = Int(u16(d, p + 28)), elen = Int(u16(d, p + 30)), clen = Int(u16(d, p + 32))
            let local = Int(u32(d, p + 42))
            guard p + 46 + nlen <= d.count else { throw Failure.corrupt("nome") }
            let raw = d.subdata(in: d.startIndex + p + 46 ..< d.startIndex + p + 46 + nlen)
            let name = String(data: raw, encoding: flags & 0x800 != 0 ? .utf8 : .isoLatin1) ?? String(decoding: raw, as: UTF8.self)
            out.append(Entry(name: name, method: method, compressedSize: csize, size: size, localOffset: local))
            p += 46 + nlen + elen + clen
        }
        return out
    }

    /// Conteúdo descompactado de uma entrada.
    public static func data(of e: Entry, in d: Data) throws -> Data {
        let p = e.localOffset
        guard p + 30 <= d.count, u32(d, p) == 0x0403_4b50 else { throw Failure.corrupt("cabeçalho local") }
        let start = p + 30 + Int(u16(d, p + 26)) + Int(u16(d, p + 28))
        guard start + e.compressedSize <= d.count else { throw Failure.corrupt("tamanho") }
        let comp = d.subdata(in: d.startIndex + start ..< d.startIndex + start + e.compressedSize)
        switch e.method {
        case 0: return comp
        case 8: return try inflate(comp, size: e.size)
        default: throw Failure.unsupported("método \(e.method)")
        }
    }

    /// DEFLATE cru (o `COMPRESSION_ZLIB` da Apple é DEFLATE sem cabeçalho, como dentro do ZIP).
    static func inflate(_ src: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          s.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size else { throw Failure.corrupt("deflate (\(n) de \(size) bytes)") }
        return out
    }

    /// Extrai para `target` (criada), recusando caminhos que saiam dela (zip-slip), como o `extractZips` do Android.
    public static func extract(_ zip: URL, to target: URL) throws {
        let d = try Data(contentsOf: zip, options: .mappedIfSafe)
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let base = target.standardizedFileURL.path + "/"
        for e in try entries(d) {
            if e.name.hasPrefix("__MACOSX/") { continue }
            let dst = target.appendingPathComponent(e.name).standardizedFileURL
            guard dst.path.hasPrefix(base) else { continue }
            if e.isDirectory { try fm.createDirectory(at: dst, withIntermediateDirectories: true); continue }
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data(of: e, in: d).write(to: dst)
        }
    }
}
