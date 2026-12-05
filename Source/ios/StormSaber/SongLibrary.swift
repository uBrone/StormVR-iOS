import Foundation

/// Músicas no formato BeatSaver/BeastSaber (porte de `SongLibrary.kt`): pasta com Info.dat + .dat da dificuldade + áudio.
/// Pasta no iPhone: Documentos/Playlists/<música>/ (visível no app Arquivos; .zip colocados nela são extraídos).
/// Mapas v2 (_notes), v3 (colorNotes) e v4 (colorNotes + colorNotesData); bombas ignoradas; obstáculos v2/v3.
public enum SongLibrary {
    public struct Diff: Equatable { public let name: String; public let file: String }
    public struct Song: Equatable {
        public let dir: URL
        public let name: String
        public let artist: String
        public let bpm: Float
        public let audio: URL?
        public let cover: URL?
        public let diffs: [Diff]
    }
    /// t em segundos; lane 0..3; layer 0..2; color 0 = esquerda/vermelho, 1 = direita/azul; dir 0..7 ou 8 (qualquer).
    public struct Note: Equatable { public let t: Float; public let lane: Int; public let layer: Int; public let color: Int; public let dir: Int
        public init(t: Float, lane: Int, layer: Int, color: Int, dir: Int) { self.t = t; self.lane = lane; self.layer = layer; self.color = color; self.dir = dir }
    }
    /// type 0 = do chão ao teto (desviar para o lado), 1 = só em cima (abaixar). t e dur em segundos.
    public struct Wall: Equatable { public let t: Float; public let dur: Float; public let lane: Int; public let width: Int; public let type: Int
        public init(t: Float, dur: Float, lane: Int, width: Int, type: Int) { self.t = t; self.dur = dur; self.lane = lane; self.width = width; self.type = type }
    }

    static let order = ["easy", "normal", "hard", "expert", "expertplus"]

    public static func root() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let r = docs.appendingPathComponent("Playlists", isDirectory: true)
        try? FileManager.default.createDirectory(at: r, withIntermediateDirectories: true)
        return r
    }

    public static func scan(_ r: URL = root()) -> [Song] {
        extractZips(r)
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(at: r, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        return dirs.compactMap { try? load($0) }
    }

    static func extractZips(_ r: URL) {
        let fm = FileManager.default
        for z in (try? fm.contentsOfDirectory(at: r, includingPropertiesForKeys: nil)) ?? [] where z.pathExtension.lowercased() == "zip" {
            let target = r.appendingPathComponent(z.deletingPathExtension().lastPathComponent, isDirectory: true)
            if fm.fileExists(atPath: target.path) { continue }
            do { try ZipArchive.extract(z, to: target) } catch { try? fm.removeItem(at: target) }
        }
    }

    /// Importa um .zip ou uma pasta escolhidos no app Arquivos para a pasta Playlists. Devolve a pasta criada.
    @discardableResult
    public static func importItem(_ src: URL, into r: URL = root()) throws -> URL {
        let fm = FileManager.default
        let name = src.deletingPathExtension().lastPathComponent
        var target = r.appendingPathComponent(name, isDirectory: true)
        var k = 2
        while fm.fileExists(atPath: target.path) { target = r.appendingPathComponent("\(name) (\(k))", isDirectory: true); k += 1 }
        var isDir: ObjCBool = false
        fm.fileExists(atPath: src.path, isDirectory: &isDir)
        if isDir.boolValue { try fm.copyItem(at: src, to: target) }
        else if src.pathExtension.lowercased() == "zip" { try ZipArchive.extract(src, to: target) }
        else { throw ZipArchive.Failure.notZip }
        // ZIP com uma pasta só dentro: usa a pasta de dentro
        if find(target, "info.dat") == nil,
           let inner = try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil).filter({ find($0, "info.dat") != nil }).first {
            let tmp = r.appendingPathComponent(".tmp-\(UUID().uuidString)")
            try fm.moveItem(at: inner, to: tmp); try fm.removeItem(at: target); try fm.moveItem(at: tmp, to: target)
        }
        guard (try? load(target)) != nil else { try? fm.removeItem(at: target); throw ZipArchive.Failure.corrupt("sem Info.dat com dificuldade Standard") }
        return target
    }

    static func find(_ dir: URL, _ name: String) -> URL? {
        guard !name.isEmpty else { return nil }
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .first { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
    }

    private static func json(_ u: URL) throws -> [String: Any] {
        guard let o = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as? [String: Any] else { throw ZipArchive.Failure.corrupt(u.lastPathComponent) }
        return o
    }
    private static func dbl(_ v: Any?, _ d: Double) -> Double { (v as? NSNumber)?.doubleValue ?? d }
    private static func int(_ v: Any?, _ d: Int) -> Int { (v as? NSNumber)?.intValue ?? d }
    private static func str(_ v: Any?, _ d: String) -> String { v as? String ?? d }

    public static func load(_ dir: URL) throws -> Song? {
        guard let info = find(dir, "info.dat") else { return nil }
        let o = try json(info)
        var diffs: [Diff] = []
        let name, audioName, artist, coverName: String
        let bpm: Float
        if o["_songName"] != nil {                                                           // v2
            name = str(o["_songName"], dir.lastPathComponent); bpm = Float(dbl(o["_beatsPerMinute"], 120)); audioName = str(o["_songFilename"], "")
            artist = str(o["_songAuthorName"], ""); coverName = str(o["_coverImageFilename"], "")
            for s in o["_difficultyBeatmapSets"] as? [[String: Any]] ?? [] where str(s["_beatmapCharacteristicName"], "Standard") == "Standard" {
                for d in s["_difficultyBeatmaps"] as? [[String: Any]] ?? [] { diffs.append(Diff(name: str(d["_difficulty"], ""), file: str(d["_beatmapFilename"], ""))) }
            }
        } else {                                                                             // v4
            let song = o["song"] as? [String: Any], au = o["audio"] as? [String: Any]
            name = str(song?["title"], dir.lastPathComponent); bpm = Float(dbl(au?["bpm"], 120)); audioName = str(au?["songFilename"], "")
            artist = str(song?["author"], ""); coverName = str(o["coverImageFilename"], "")
            for d in o["difficultyBeatmaps"] as? [[String: Any]] ?? [] where str(d["characteristic"], "Standard") == "Standard" {
                diffs.append(Diff(name: str(d["difficulty"], ""), file: str(d["beatmapDataFilename"], "")))
            }
        }
        if diffs.isEmpty { return nil }
        diffs.sort { (order.firstIndex(of: $0.name.lowercased()) ?? 99) < (order.firstIndex(of: $1.name.lowercased()) ?? 99) }
        return Song(dir: dir, name: name, artist: artist, bpm: bpm > 0 ? bpm : 120, audio: find(dir, audioName), cover: find(dir, coverName), diffs: diffs)
    }

    public static func notes(_ song: Song, _ diff: Diff) -> [Note] {
        guard let f = find(song.dir, diff.file), let o = try? json(f) else { return [] }
        var out: [Note] = []
        let k = 60 / Double(song.bpm)
        func add(_ beat: Double, _ x: Int, _ y: Int, _ c: Int, _ d: Int) {
            guard c == 0 || c == 1 else { return }                                            // bomba (3) e outros: ignorados
            out.append(Note(t: Float(beat * k), lane: min(max(x, 0), 3), layer: min(max(y, 0), 2), color: c, dir: (0...7).contains(d) ? d : 8))
        }
        if let a = o["_notes"] as? [[String: Any]] {
            for n in a { add(dbl(n["_time"], 0), int(n["_lineIndex"], 0), int(n["_lineLayer"], 0), int(n["_type"], -1), int(n["_cutDirection"], 8)) }
        } else if let a = o["colorNotes"] as? [[String: Any]], let dt = o["colorNotesData"] as? [[String: Any]] {
            for n in a { let i = int(n["i"], -1); guard dt.indices.contains(i) else { continue }; let m = dt[i]
                add(dbl(n["b"], 0), int(m["x"], 0), int(m["y"], 0), int(m["c"], -1), int(m["d"], 8)) }
        } else if let a = o["colorNotes"] as? [[String: Any]] {
            for n in a { add(dbl(n["b"], 0), int(n["x"], 0), int(n["y"], 0), int(n["c"], -1), int(n["d"], 8)) }
        }
        return out.enumerated().sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }.map { $0.element }
    }

    public static func walls(_ song: Song, _ diff: Diff) -> [Wall] {
        guard let f = find(song.dir, diff.file), let o = try? json(f) else { return [] }
        let k = 60 / Double(song.bpm)
        var out: [Wall] = []
        func dur(_ v: Double) -> Float { min(max(Float(v * k), 0.05), 8) }
        if let a = o["_obstacles"] as? [[String: Any]] {
            for n in a {
                let type = int(n["_type"], 0)
                guard type == 0 || type == 1 else { continue }                                 // altura livre: de fora
                out.append(Wall(t: Float(dbl(n["_time"], 0) * k), dur: dur(dbl(n["_duration"], 1)),
                                lane: min(max(int(n["_lineIndex"], 0), 0), 3), width: min(max(int(n["_width"], 1), 1), 4), type: type))
            }
        } else if let a = o["obstacles"] as? [[String: Any]] {
            for n in a {
                let y = int(n["y"], 0), h = int(n["h"], 5)
                out.append(Wall(t: Float(dbl(n["b"], 0) * k), dur: dur(dbl(n["d"], 1)), lane: min(max(int(n["x"], 0), 0), 3),
                                width: min(max(int(n["w"], 1), 1), 4), type: y >= 2 || h <= 3 ? 1 : 0))
            }
        }
        return out.enumerated().sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }.map { $0.element }
    }
}
