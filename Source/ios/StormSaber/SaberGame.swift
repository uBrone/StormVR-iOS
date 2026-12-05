import Foundation

/// Relógio de áudio do jogo (implementado pelo player do app; nos testes, por um relógio falso).
public protocol SaberAudioClock: AnyObject {
    /// Pronto para tocar (ou sem áudio: toca em silêncio).
    var ready: Bool { get }
    /// Há áudio de verdade (sem áudio, o fim é decidido pelas notas).
    var hasAudio: Bool { get }
    /// Posição atual (s) enquanto toca; nil parado.
    var position: Double? { get }
    func play()
}

/// Motor do StormSaber (porte de `StormSaberPane.kt`, que porta o OpenSaberVR, MIT © 2019 Daniel Isenmann):
/// surgimento das notas, movimento, corte com direção, pontuação estilo Beat Saber, 10 vidas, paredes e resultado.
/// Cena: x direita, d frente, z cima, em metros, origem nos olhos.
public final class SaberGame {
    // constantes do original
    public static let spawn: Float = 10.5
    public static let speed: Float = 8
    public static let antic: Float = 1.1
    public static let cube: Float = 0.30
    public static let missD: Float = -1.1
    public static let maxLives = 10
    public static let maxCut = 115
    public static let lanes: [Float] = [-0.75, -0.35, 0.35, 0.75]
    public static let layers: [Float] = [-0.70, -0.20, 0.30]       // 0,9 / 1,4 / 1,9 m menos a altura dos olhos (1,6 m)

    public struct Cube { public var d: Float; public let x: Float; public let z: Float; public let color: Int; public let dir: Int }
    public struct Piece { public var x: Float; public let d: Float; public var z: Float; public var vx: Float; public var vz: Float
        public var rot: Float; public let vr: Float; public let color: Int; public var life: Float; public let side: Int; public let ang: Float }
    public struct Flash { public let x: Float; public let d: Float; public let z: Float; public var life: Float; public let color: Int }
    public struct Popup { public let x: Float; public let d: Float; public let z: Float; public var life: Float; public let text: String; public let warn: Bool }

    /// Ajustes do sabre ("Ajustar sabres"): a mão do 3DoF é um ponto fixo escolhido aqui.
    public struct SaberTuning: Equatable {
        public var handD: Float = 0.30, length: Float = 1.80, handX: Float = 0.22, handZ: Float = -0.30, aimGain: Float = 1.7
        public init() {}
        public mutating func clamp() {
            handD = min(max(handD, 0.10), 1.2); length = min(max(length, 0.8), 3.0); handX = min(max(handX, 0.05), 0.7)
            handZ = min(max(handZ, -0.9), 0.3); aimGain = min(max(aimGain, 1.0), 3.0)
        }
    }

    public var tuning = SaberTuning()
    public var twoSabers = true
    public weak var audio: SaberAudioClock?

    public private(set) var playing = false
    public private(set) var notes: [SongLibrary.Note] = []
    public private(set) var walls: [SongLibrary.Wall] = []
    public private(set) var cubes: [Cube] = []
    public private(set) var pieces: [Piece] = []
    public private(set) var flashes: [Flash] = []
    public private(set) var popups: [Popup] = []
    public private(set) var T: Float = 0
    public private(set) var lives = maxLives
    public private(set) var score = 0
    public private(set) var combo = 0
    public private(set) var maxCombo = 0
    public private(set) var hits = 0
    public private(set) var misses = 0
    public private(set) var processed = 0
    public private(set) var maxSoFar = 0
    public private(set) var maxTotal = 0
    public private(set) var totalNotes = 0
    public private(set) var wallHits = 0
    public private(set) var failed = false
    /// Resultado pronto (true = perdeu as vidas); o app mostra a tela de resultado uma vez.
    public private(set) var result: Bool?

    public private(set) var hand = [SIMD3<Float>](repeating: .zero, count: 2)
    public private(set) var tip = [SIMD3<Float>](repeating: .zero, count: 2)
    public private(set) var active = [false, false]
    private var prevTip = [SIMD3<Float>](repeating: .zero, count: 2)
    private var vel = [SIMD3<Float>](repeating: .zero, count: 2)
    private var hasPrev = [false, false]
    public var bodyX: Float = 0, bodyZ: Float = 0

    private var noteI = 0
    private var preload: Float = 0
    private var audioStarted = false
    public private(set) var audioDone = false
    private var doneAt = 0.0
    private var lastWall = -10.0

    public init() {}

    public static func multAt(_ c: Int) -> Int { c < 2 ? 1 : c < 6 ? 2 : c < 14 ? 4 : 8 }
    public var accuracy: Float { maxSoFar <= 0 ? 100 : 100 * Float(score) / Float(maxSoFar) }
    public static func rank(_ pct: Float, fail: Bool) -> String {
        fail ? "F" : pct >= 90 ? "SS" : pct >= 80 ? "S" : pct >= 65 ? "A" : pct >= 50 ? "B" : pct >= 35 ? "C" : pct >= 20 ? "D" : "E"
    }
    /// Precisão final (a da derrota é a das notas já resolvidas).
    public var finalPercent: Float { failed ? accuracy : 100 * Float(score) / Float(max(maxTotal, 1)) }

    /// Remove notas impossíveis: mesma cor perto demais no tempo para o braço alcançar (`fixNotes`).
    public static func fixNotes(_ src: [SongLibrary.Note]) -> [SongLibrary.Note] {
        var out: [SongLibrary.Note] = []
        var last: [SongLibrary.Note?] = [nil, nil]
        for n in src.enumerated().sorted(by: { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }).map({ $0.element }) {
            let c = min(max(n.color, 0), 1)
            if let p = last[c] {
                let dx = lanes[min(max(n.lane, 0), 3)] - lanes[min(max(p.lane, 0), 3)]
                let dz = layers[min(max(n.layer, 0), 2)] - layers[min(max(p.layer, 0), 2)]
                let dist = (dx * dx + dz * dz).squareRoot()
                let need: Float = dist < 0.01 ? 0.07 : 0.09 + dist / 5.0                 // 5 m/s de varredura confortável
                if n.t - p.t < need { continue }
            }
            out.append(n); last[c] = n
        }
        return out
    }

    /// Começa uma partida (`startGame`). Devolve false se o mapa não tem notas.
    @discardableResult
    public func start(notes raw: [SongLibrary.Note], walls w: [SongLibrary.Wall]) -> Bool {
        guard !raw.isEmpty else { return false }
        let n = Self.fixNotes(raw)
        notes = n; noteI = 0
        cubes = []; pieces = []; flashes = []; popups = []; preload = 0; T = -Self.antic; audioStarted = false; audioDone = false
        lives = Self.maxLives; score = 0; combo = 0; maxCombo = 0; hits = 0; misses = 0; processed = 0; maxSoFar = 0; failed = false; result = nil
        totalNotes = n.count
        walls = w; wallHits = 0; lastWall = -10
        maxTotal = (0..<n.count).reduce(0) { $0 + Self.maxCut * Self.multAt($1) }
        playing = true
        return true
    }

    public func stop() { playing = false; cubes = []; pieces = []; popups = []; flashes = [] }

    /// O áudio terminou (callback do player).
    public func audioFinished(now: Double) { if !audioDone { audioDone = true; doneAt = now } }

    /// Direção do controle i (mesmo referencial da cena); `on` false = sabre ausente (`setSaber`).
    public func setSaber(_ i: Int, dx: Float, dy: Float, dz: Float, on: Bool) {
        guard (0...1).contains(i) else { return }
        active[i] = on
        if !on { hasPrev[i] = false; return }
        let t = tuning
        hand[i] = SIMD3(i == 0 ? -t.handX : t.handX, t.handD, t.handZ)
        let n = max((dx * dx + dy * dy + dz * dz).squareRoot(), 1e-4)
        var u = SIMD3(dx / n, dy / n, dz / n)
        if t.aimGain != 1 && u.y > 0.05 {                 // amplifica o ângulo: pequenos giros do pulso alcançam as pistas das pontas
            let yaw = atan2(u.x, u.y), pit = atan2(u.z, (u.x * u.x + u.y * u.y).squareRoot())
            let y2 = min(max(yaw * t.aimGain, -1.45), 1.45), p2 = min(max(pit * t.aimGain, -1.45), 1.45)
            u = SIMD3(sin(y2) * cos(p2), cos(y2) * cos(p2), sin(p2))
        }
        tip[i] = hand[i] + u * t.length
    }

    /// Direção do golpe (x lateral, z vertical).
    public static func swipe(_ d: Int) -> SIMD2<Float> {
        let r: Float = 0.7071
        switch d {
        case 0: return SIMD2(0, 1); case 1: return SIMD2(0, -1); case 2: return SIMD2(-1, 0); case 3: return SIMD2(1, 0)
        case 4: return SIMD2(-r, r); case 5: return SIMD2(r, r); case 6: return SIMD2(-r, -r); case 7: return SIMD2(r, -r)
        default: return .zero
        }
    }

    /// Segmento a→b contra a caixa (centro c, meias medidas h).
    public static func segBox(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ h: SIMD3<Float>) -> Bool {
        var t0: Float = 0, t1: Float = 1
        for k in 0..<3 {
            let d = b[k] - a[k], lo = c[k] - h[k], hi = c[k] + h[k]
            if abs(d) < 1e-6 { if a[k] < lo || a[k] > hi { return false } }
            else {
                var ta = (lo - a[k]) / d, tb = (hi - a[k]) / d
                if ta > tb { swap(&ta, &tb) }
                t0 = max(t0, ta); t1 = min(t1, tb)
                if t0 > t1 { return false }
            }
        }
        return true
    }

    /// Um passo do jogo (`step`); `now` em segundos.
    public func step(dt: Float, now: Double) {
        guard playing else { return }
        for i in 0..<2 {
            vel[i] = active[i] && hasPrev[i] ? (tip[i] - prevTip[i]) / dt : .zero
            if active[i] { prevTip[i] = tip[i]; hasPrev[i] = true }
        }
        // relógio da música (preload de 1,1 s antes do áudio, como o BeatsPreloadTime do original)
        if !audioStarted {
            preload += dt; T = preload - Self.antic
            if preload >= Self.antic && (audio?.ready ?? true) { audioStarted = true; T = 0; audio?.play() }
        } else {
            T += dt
            if let a = audio, a.hasAudio, !audioDone, let p = a.position { T += (Float(p) - T) * 0.2 }
            if !(audio?.hasAudio ?? false) && noteI >= notes.count && T > (notes.last?.t ?? 0) + 2 && !audioDone { audioDone = true; doneAt = now }
        }
        // surgimento: a nota nasce ANTIC segundos antes da batida
        while noteI < notes.count && notes[noteI].t - Self.antic <= T {
            let n = notes[noteI]; noteI += 1
            let late = T - (n.t - Self.antic)
            cubes.append(Cube(d: Self.spawn - Self.speed * late, x: Self.lanes[n.lane], z: Self.layers[n.layer], color: n.color, dir: n.dir))
        }
        // movimento e corte
        let t = tuning
        var keep: [Cube] = []
        for var c in cubes {
            c.d -= Self.speed * dt
            var cut = false
            if c.d < t.handD + t.length + 1.0 && c.d > Self.missD {
                for i in 0..<2 {
                    if !active[i] || (i == 0 && !twoSabers) { continue }
                    if twoSabers && i != c.color { continue }                                   // cor errada: atravessa
                    let hb = Self.cube / 2 + 0.20
                    if !Self.segBox(hand[i], tip[i], SIMD3(c.x, c.d, c.z), SIMD3(hb, 0.75, hb)) { continue }
                    let vx = vel[i].x, vz = vel[i].z, sp = (vx * vx + vz * vz).squareRoot()
                    if sp < 0.25 { continue }                                                    // lâmina parada (tremor) não corta
                    var dirQ: Float = 1
                    if c.dir != 8 {
                        let sw = Self.swipe(c.dir), al = (vx * sw.x + vz * sw.y) / sp
                        if al <= 0.30 { continue }                                               // dentro de ~72° da seta
                        dirQ = min(max((al - 0.30) / 0.70, 0), 1)
                    }
                    cut = true
                    // direção (50) + velocidade (35) + centro (30) = até 115, × multiplicador
                    let hy = hand[i].y, ty = tip[i].y
                    let tt: Float = abs(ty - hy) < 1e-4 ? 1 : min(max((c.d - hy) / (ty - hy), 0), 1)
                    let ex = hand[i].x + (tip[i].x - hand[i].x) * tt - c.x, ez = hand[i].z + (tip[i].z - hand[i].z) * tt - c.z
                    let centerQ = min(max(1 - (ex * ex + ez * ez).squareRoot() / 0.40, 0), 1)
                    let speedQ = min(max((sp - 0.25) / 3.0, 0), 1)
                    registerHit(max(10, Int(50 * dirQ + 35 * speedQ + 30 * centerQ)))
                    let nx = -vz / sp, nz = vx / sp
                    let ang = atan2(vz, vx) * 180 / .pi
                    flashes.append(Flash(x: c.x, d: c.d, z: c.z, life: 0.35, color: c.color))
                    pieces.append(Piece(x: c.x, d: c.d, z: c.z, vx: vx * 0.15 + nx * 0.9, vz: vz * 0.15 + nz * 0.9, rot: 0, vr: 60, color: c.color, life: 2, side: 0, ang: ang))
                    pieces.append(Piece(x: c.x, d: c.d, z: c.z, vx: vx * 0.15 - nx * 0.9, vz: vz * 0.15 - nz * 0.9, rot: 0, vr: -60, color: c.color, life: 2, side: 1, ang: ang))
                    break
                }
            }
            if cut { continue }
            if c.d <= Self.missD {                                                               // passou sem ser cortado: ERROU
                if active[0] || active[1] { registerMiss(c.x, c.z) }
                continue
            }
            keep.append(c)
        }
        cubes = keep
        // paredes: dentro do vão em x e (nas altas) sem abaixar = perde 1 vida, no máximo a cada 0,7 s
        if audioStarted && !walls.isEmpty && lives > 0 {
            for w in walls {
                let front = (w.t - T) * Self.speed, back = front + w.dur * Self.speed
                if front > 0.30 { break }
                if back < -0.30 { continue }
                let x0 = Self.lanes[w.lane] - 0.22, x1 = Self.lanes[min(w.lane + w.width - 1, 3)] + 0.22
                let inX = bodyX > x0 - 0.20 && bodyX < x1 + 0.20
                if inX && (w.type == 0 || bodyZ > -0.28) && now - lastWall > 0.7 {
                    lastWall = now; wallHits += 1
                    combo = 0; lives = max(0, lives - 1)
                    popups.append(Popup(x: 0, d: 1.3, z: 0, life: 0.9, text: w.type == 0 ? "PAREDE" : "ABAIXE", warn: true))
                    if lives <= 0 { failed = true }
                }
            }
        }
        flashes = flashes.compactMap { var q = $0; q.life -= dt; return q.life > 0 ? q : nil }
        pieces = pieces.compactMap { var q = $0; q.life -= dt; q.vz -= 9.8 * dt; q.x += q.vx * dt; q.z += q.vz * dt; q.rot += q.vr * dt; return q.life > 0 ? q : nil }
        popups = popups.compactMap { var q = $0; q.life -= dt; return q.life > 0 ? q : nil }
        // fim: perdeu as vidas, ou a música acabou e não há mais blocos
        if result == nil {
            if failed { result = true }
            else if audioDone && noteI >= notes.count && cubes.isEmpty && now - doneAt > 1.5 { result = false }
            else if audioDone && now - doneAt > 9 { result = false }
        }
    }

    private func registerHit(_ pts: Int) {
        score += pts * Self.multAt(combo); combo += 1; maxCombo = max(maxCombo, combo)
        hits += 1; processed += 1; maxSoFar += Self.maxCut * Self.multAt(processed - 1)
        lives = min(Self.maxLives, lives + 1)                                                    // acertar recupera 1 vida
    }

    private func registerMiss(_ x: Float, _ z: Float) {
        combo = 0; misses += 1; processed += 1; maxSoFar += Self.maxCut * Self.multAt(processed - 1)
        lives = max(0, lives - 1)
        popups.append(Popup(x: x, d: 1.6, z: z, life: 0.9, text: "ERROU", warn: false))
        if lives <= 0 { failed = true }
    }
}

/// Dedos na tela como mira dos sabres (porte de `FingerAim.kt`): metade esquerda = sabre esquerdo, direita = direito.
/// Toque curto = clique; segurar 150 ms e arrastar move a mira de forma relativa. yaw/pitch em graus (+ = direita/cima).
public final class FingerAim {
    public static let holdS = 0.150, tapS = 0.260, clickS = 0.120
    public let yawRange: Float, pitchRange: Float
    public private(set) var yaw: [Float] = [0, 0]
    public private(set) var pitch: [Float] = [0, 0]
    public private(set) var used = [false, false]
    private var pid: [Int?] = [nil, nil]
    private var tDown = [0.0, 0.0]
    private var armed = [false, false], moved = [false, false]
    private var sx: [Float] = [0, 0], sy: [Float] = [0, 0], lx: [Float] = [0, 0], ly: [Float] = [0, 0]
    private var clickUntil = [0.0, 0.0]

    public init(yawRange: Float = 32, pitchRange: Float = 26) { self.yawRange = yawRange; self.pitchRange = pitchRange }

    public func reset() { yaw = [0, 0]; pitch = [0, 0]; used = [false, false]; pid = [nil, nil]; armed = [false, false]; clickUntil = [0, 0] }
    public func showBoth() { used = [true, true] }
    public func click(_ i: Int, now: Double) -> Bool { now < clickUntil[i] }

    public func down(id: Int, x: Float, y: Float, w: Float, h: Float, now: Double) {
        let i = x < w / 2 ? 0 : 1
        guard pid[i] == nil else { return }
        pid[i] = id; tDown[i] = now; armed[i] = false; moved[i] = false; sx[i] = x; sy[i] = y; lx[i] = x; ly[i] = y; used[i] = true
    }

    public func move(id: Int, x: Float, y: Float, w: Float, h: Float, now: Double) {
        let slop = max(w * 0.025, 12)
        for i in 0..<2 where pid[i] == id {
            if !armed[i] {
                if ((x - sx[i]) * (x - sx[i]) + (y - sy[i]) * (y - sy[i])).squareRoot() > slop && now - tDown[i] < Self.holdS { moved[i] = true }
                if !moved[i] && now - tDown[i] >= Self.holdS { armed[i] = true; lx[i] = x; ly[i] = y }
            }
            if armed[i] {
                yaw[i] = min(max(yaw[i] + (x - lx[i]) / (w * 0.25) * yawRange, -yawRange * 1.6), yawRange * 1.6)
                pitch[i] = min(max(pitch[i] - (y - ly[i]) / (h * 0.5) * pitchRange, -pitchRange * 1.6), pitchRange * 1.6)
                lx[i] = x; ly[i] = y
            }
        }
    }

    public func up(id: Int, cancelled: Bool = false, now: Double) {
        for i in 0..<2 where pid[i] == id {
            if !cancelled && !armed[i] && !moved[i] && now - tDown[i] <= Self.tapS { clickUntil[i] = now + Self.clickS }
            pid[i] = nil; armed[i] = false
        }
    }
}
