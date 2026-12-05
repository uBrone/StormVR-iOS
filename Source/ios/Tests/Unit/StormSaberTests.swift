import Compression
@testable import StormSaber
import XCTest

/// Fase 8: StormSaber (porte de SongLibrary.kt, StormSaberPane.kt e FingerAim.kt). ZIPs montados byte a byte no teste;
/// mapas escritos à mão nos formatos v2/v3 do BeatSaver; esperados pelas regras do original.
final class ZipArchiveTests: XCTestCase {
    /// ZIP mínimo: (nome, dados, comprimir?) → bytes. CRC fica 0 (o leitor não confere, como o ZipInputStream não precisa).
    static func makeZip(_ files: [(String, Data, Bool)]) -> Data {
        var out = Data(), central = Data()
        func u16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ d: inout Data, _ v: Int) { u16(&d, v & 0xFFFF); u16(&d, (v >> 16) & 0xFFFF) }
        for (name, data, deflate) in files {
            var payload = data
            if deflate {
                var buf = [UInt8](repeating: 0, count: data.count + 1024)
                let n: Int = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                    compression_encode_buffer(&buf, buf.count, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
                }
                payload = Data(buf[0..<n])
            }
            let nm = Data(name.utf8)
            let off = out.count
            let method = deflate ? 8 : 0
            // cabeçalho local
            u32(&out, 0x0403_4b50); u16(&out, 20); u16(&out, 0x800); u16(&out, method); u32(&out, 0); u32(&out, 0)
            u32(&out, payload.count); u32(&out, data.count); u16(&out, nm.count); u16(&out, 0)
            out.append(nm); out.append(payload)
            // diretório central
            u32(&central, 0x0201_4b50); u16(&central, 20); u16(&central, 20); u16(&central, 0x800); u16(&central, method)
            u32(&central, 0); u32(&central, 0); u32(&central, payload.count); u32(&central, data.count)
            u16(&central, nm.count); u16(&central, 0); u16(&central, 0); u16(&central, 0); u16(&central, 0); u32(&central, 0); u32(&central, off)
            central.append(nm)
        }
        let cd = out.count
        out.append(central)
        u32(&out, 0x0605_4b50); u16(&out, 0); u16(&out, 0); u16(&out, files.count); u16(&out, files.count)
        u32(&out, central.count); u32(&out, cd); u16(&out, 0)
        return out
    }

    func testStoredAndDeflatedEntries() throws {
        let text = Data(String(repeating: "StormSaber ", count: 200).utf8)
        let z = Self.makeZip([("a/b.txt", Data("oi".utf8), false), ("c.txt", text, true)])
        let es = try ZipArchive.entries(z)
        XCTAssertEqual(es.map(\.name), ["a/b.txt", "c.txt"])
        XCTAssertEqual(es[1].method, 8)
        XCTAssertLessThan(es[1].compressedSize, text.count)
        XCTAssertEqual(try ZipArchive.data(of: es[0], in: z), Data("oi".utf8))
        XCTAssertEqual(try ZipArchive.data(of: es[1], in: z), text)
    }

    func testExtractRefusesZipSlip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let zip = tmp.appendingPathComponent("x.zip")
        try Self.makeZip([("../fora.txt", Data("x".utf8), false), ("dentro.txt", Data("y".utf8), false)]).write(to: zip)
        let out = tmp.appendingPathComponent("out")
        try ZipArchive.extract(zip, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("dentro.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("fora.txt").path))
    }

    func testNotAZip() { XCTAssertThrowsError(try ZipArchive.entries(Data("isto não é zip, só texto comum aqui".utf8))) }
}

final class SongLibraryTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func write(_ dir: String, _ files: [String: String]) throws -> URL {
        let d = root.appendingPathComponent(dir)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        for (n, c) in files { try Data(c.utf8).write(to: d.appendingPathComponent(n)) }
        return d
    }

    private let v2Info = """
    {"_songName":"Teste","_songAuthorName":"Autor","_beatsPerMinute":120,"_songFilename":"song.egg","_coverImageFilename":"cover.jpg",
     "_difficultyBeatmapSets":[
       {"_beatmapCharacteristicName":"Standard","_difficultyBeatmaps":[
          {"_difficulty":"Hard","_beatmapFilename":"Hard.dat"},{"_difficulty":"Easy","_beatmapFilename":"Easy.dat"}]},
       {"_beatmapCharacteristicName":"Lawless","_difficultyBeatmaps":[{"_difficulty":"Expert","_beatmapFilename":"L.dat"}]}]}
    """

    func testV2InfoNotesAndWalls() throws {
        let hard = """
        {"_notes":[{"_time":4,"_lineIndex":1,"_lineLayer":0,"_type":0,"_cutDirection":1},
                   {"_time":2,"_lineIndex":9,"_lineLayer":5,"_type":1,"_cutDirection":12},
                   {"_time":3,"_lineIndex":0,"_lineLayer":0,"_type":3,"_cutDirection":0}],
         "_obstacles":[{"_time":8,"_lineIndex":0,"_type":1,"_duration":2,"_width":9},{"_time":6,"_lineIndex":2,"_type":2,"_duration":1,"_width":1}]}
        """
        let d = try write("musica", ["INFO.DAT": v2Info, "Hard.dat": hard, "Easy.dat": "{\"_notes\":[]}", "song.egg": "x", "cover.jpg": "y"])
        let s = try XCTUnwrap(try SongLibrary.load(d))
        XCTAssertEqual(s.name, "Teste"); XCTAssertEqual(s.artist, "Autor"); XCTAssertEqual(s.bpm, 120)
        XCTAssertEqual(s.diffs.map(\.name), ["Easy", "Hard"])                        // ordem easy → expertplus; Lawless fora
        XCTAssertEqual(s.audio?.lastPathComponent, "song.egg")
        XCTAssertEqual(s.cover?.lastPathComponent, "cover.jpg")
        let n = SongLibrary.notes(s, s.diffs[1])
        // 120 BPM: batida 2 = 1 s, batida 4 = 2 s; a bomba (tipo 3) some; índices fora da faixa são limitados; direção 12 vira 8
        XCTAssertEqual(n, [SongLibrary.Note(t: 1, lane: 3, layer: 2, color: 1, dir: 8), SongLibrary.Note(t: 2, lane: 1, layer: 0, color: 0, dir: 1)])
        let w = SongLibrary.walls(s, s.diffs[1])
        XCTAssertEqual(w, [SongLibrary.Wall(t: 4, dur: 1, lane: 0, width: 4, type: 1)])   // tipo 2 (altura livre) fica de fora
    }

    func testV3ColorNotesAndObstacles() throws {
        let map = """
        {"colorNotes":[{"b":1,"x":2,"y":1,"c":1,"d":3},{"b":0.5,"x":0,"y":2,"c":0,"d":8}],
         "obstacles":[{"b":2,"x":1,"y":0,"d":1,"w":2,"h":5},{"b":3,"x":0,"y":2,"d":0.5,"w":1,"h":3}]}
        """
        let d = try write("v3", ["Info.dat": v2Info.replacingOccurrences(of: "Hard.dat", with: "Map.dat"), "Map.dat": map])
        let s = try XCTUnwrap(try SongLibrary.load(d))
        let hard = s.diffs.first { $0.name == "Hard" }!
        XCTAssertEqual(SongLibrary.notes(s, hard).map(\.t), [0.25, 0.5])
        XCTAssertEqual(SongLibrary.walls(s, hard).map(\.type), [0, 1])                   // do chão ao teto = desviar; alta = abaixar
        XCTAssertNil(s.audio)                                                             // song.egg não existe nesta pasta
    }

    func testScanExtractsZipsAndImports() throws {
        let z = ZipArchiveTests.makeZip([("Pacote/Info.dat", Data(v2Info.utf8), true), ("Pacote/Hard.dat", Data("{\"_notes\":[]}".utf8), false)])
        try z.write(to: root.appendingPathComponent("pacote.zip"))
        let songs = SongLibrary.scan(root)
        XCTAssertEqual(songs.count, 0)                                                    // a pasta de dentro tem o Info.dat
        let zip2 = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        try z.write(to: zip2)
        defer { try? FileManager.default.removeItem(at: zip2) }
        let dst = try SongLibrary.importItem(zip2, into: root)                           // importar sobe a pasta única de dentro
        XCTAssertNotNil(try SongLibrary.load(dst))
        XCTAssertEqual(SongLibrary.scan(root).map(\.name), ["Teste"])
    }
}

final class SaberGameTests: XCTestCase {
    func testMultiplierRankAndFixNotes() {
        XCTAssertEqual([0, 1, 2, 5, 6, 13, 14, 100].map(SaberGame.multAt), [1, 1, 2, 2, 4, 4, 8, 8])
        XCTAssertEqual(SaberGame.rank(95, fail: false), "SS"); XCTAssertEqual(SaberGame.rank(66, fail: false), "A")
        XCTAssertEqual(SaberGame.rank(99, fail: true), "F"); XCTAssertEqual(SaberGame.rank(10, fail: false), "E")
        let n = [SongLibrary.Note(t: 1, lane: 0, layer: 0, color: 0, dir: 1),
                 SongLibrary.Note(t: 1.05, lane: 0, layer: 0, color: 0, dir: 1),     // mesma casa em 50 ms < 70 ms: sai
                 SongLibrary.Note(t: 1.05, lane: 3, layer: 0, color: 1, dir: 1),     // outra cor: fica
                 SongLibrary.Note(t: 1.2, lane: 3, layer: 2, color: 0, dir: 1)]      // 1,7 m de distância em 0,2 s < 0,43 s: sai
        XCTAssertEqual(SaberGame.fixNotes(n).map(\.t), [1, 1.05])
    }

    func testSegBox() {
        XCTAssertTrue(SaberGame.segBox(SIMD3(0, 0, 0), SIMD3(0, 2, 0), SIMD3(0, 1, 0), SIMD3(0.1, 0.1, 0.1)))
        XCTAssertFalse(SaberGame.segBox(SIMD3(0.5, 0, 0), SIMD3(0.5, 2, 0), SIMD3(0, 1, 0), SIMD3(0.1, 0.1, 0.1)))
    }

    /// Uma nota azul para baixo; o sabre direito varre de cima para baixo (dente de serra) ou só de lado.
    private func run(swingDown: Bool) -> SaberGame {
        let g = SaberGame()
        XCTAssertTrue(g.start(notes: [SongLibrary.Note(t: 1, lane: 2, layer: 1, color: 1, dir: 1)], walls: []))
        var now = 0.0
        for f in 0..<700 {
            let k = Float(f % 20) / 19
            let a = (30 - 60 * k) * .pi / 180
            if swingDown { g.setSaber(1, dx: 0, dy: cos(a), dz: sin(a), on: true) }          // para baixo (o retorno é para cima)
            else { g.setSaber(1, dx: sin(a), dy: cos(a), dz: 0, on: true) }                  // só para os lados: perpendicular à seta
            g.setSaber(0, dx: 0, dy: 1, dz: 0, on: false)
            g.step(dt: 0.01, now: now); now += 0.01
        }
        return g
    }

    func testCuttingInTheArrowDirectionScoresAndEndsTheSong() {
        let g = run(swingDown: true)
        XCTAssertEqual(g.hits, 1); XCTAssertEqual(g.misses, 0)
        XCTAssertGreaterThanOrEqual(g.score, 10); XCTAssertLessThanOrEqual(g.score, 115)
        XCTAssertEqual(g.lives, SaberGame.maxLives)
        XCTAssertEqual(g.result, false)                                                   // sem áudio: termina 2 s depois da última nota
    }

    func testWrongDirectionMissesAndCostsALife() {
        let g = run(swingDown: false)
        XCTAssertEqual(g.hits, 0); XCTAssertEqual(g.misses, 1)
        XCTAssertEqual(g.lives, SaberGame.maxLives - 1)
        XCTAssertEqual(g.combo, 0)
    }

    func testNoteReachesThePlayerOnTheBeat() {
        let g = SaberGame()
        g.start(notes: [SongLibrary.Note(t: 0.5, lane: 0, layer: 0, color: 0, dir: 8)], walls: [])
        var now = 0.0
        // passo de 1 ms: como no original, a nota nasce e já anda no mesmo passo e o relógio volta a 0 quando o áudio
        // começa, o que dá até 2 passos de diferença (2 × 8 mm aqui; com 10 ms seriam 0,16 m)
        while g.T < 0.5 - 1e-5 { g.step(dt: 0.001, now: now); now += 0.001 }
        // surge a 10,5 m 1,1 s antes e anda 8 m/s: na batida está a 10,5 − 8,8 = 1,7 m
        XCTAssertEqual(g.cubes.first?.d ?? 0, 1.7, accuracy: 0.1)
    }

    func testFullHeightWallCostsALifeUnlessYouLean() {
        func play(bodyX: Float) -> Int {
            let g = SaberGame()
            g.start(notes: [SongLibrary.Note(t: 3, lane: 0, layer: 0, color: 0, dir: 8)], walls: [SongLibrary.Wall(t: 1, dur: 0.2, lane: 1, width: 2, type: 0)])
            g.bodyX = bodyX
            var now = 0.0
            for _ in 0..<300 { g.step(dt: 0.01, now: now); now += 0.01 }
            return g.wallHits
        }
        XCTAssertEqual(play(bodyX: 0), 1)          // pistas 1–2 cobrem x = −0,57..0,57
        XCTAssertEqual(play(bodyX: 0.9), 0)        // inclinou para fora do vão
    }
}

final class FingerAimTests: XCTestCase {
    func testTapClicksAndHoldDragAims() {
        let a = FingerAim(yawRange: 32, pitchRange: 26)
        a.down(id: 1, x: 900, y: 500, w: 1000, h: 1000, now: 0)
        a.up(id: 1, now: 0.1)
        XCTAssertTrue(a.click(1, now: 0.15)); XCTAssertFalse(a.click(1, now: 0.25)); XCTAssertFalse(a.click(0, now: 0.15))
        a.down(id: 2, x: 100, y: 500, w: 1000, h: 1000, now: 1)
        a.move(id: 2, x: 100, y: 500, w: 1000, h: 1000, now: 1.2)                       // segurou 200 ms: arma
        a.move(id: 2, x: 350, y: 250, w: 1000, h: 1000, now: 1.3)                       // ¼ da largura e ¼ da altura
        XCTAssertEqual(a.yaw[0], 32, accuracy: 1e-4); XCTAssertEqual(a.pitch[0], 13, accuracy: 1e-4)
        a.up(id: 2, now: 1.4)
        XCTAssertFalse(a.click(0, now: 1.45))                                             // arrasto não é clique
    }

    func testQuickDragDoesNotMove() {
        let a = FingerAim()
        a.down(id: 1, x: 100, y: 100, w: 1000, h: 1000, now: 0)
        a.move(id: 1, x: 300, y: 100, w: 1000, h: 1000, now: 0.05)                     // arrastou antes de segurar
        a.move(id: 1, x: 500, y: 100, w: 1000, h: 1000, now: 0.3)
        XCTAssertEqual(a.yaw[0], 0)
    }
}
