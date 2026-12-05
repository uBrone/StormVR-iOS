import CoreMotion
import StormCore
import StormInput
import StormSaber
import StormTracking
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Preferências do StormSaber (SharedPreferences "stormvr_saber" do Android: mesmas chaves).
struct SaberPrefs {
    private let d = UserDefaults(suiteName: "stormvr_saber") ?? .standard
    func tuning() -> SaberGame.SaberTuning {
        var t = SaberGame.SaberTuning()
        func f(_ k: String, _ v: Float) -> Float { d.object(forKey: k) == nil ? v : d.float(forKey: k) }
        t.handD = f("hand_d", 0.30); t.length = f("len", 1.80); t.handX = f("hand_x", 0.22); t.handZ = f("hand_z", -0.30); t.aimGain = f("aim_gain", 1.7)
        t.clamp()
        return t
    }
    func save(_ t: SaberGame.SaberTuning) {
        d.set(t.handD, forKey: "hand_d"); d.set(t.length, forKey: "len"); d.set(t.handX, forKey: "hand_x"); d.set(t.handZ, forKey: "hand_z"); d.set(t.aimGain, forKey: "aim_gain")
    }
    func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
    func set(_ v: Bool, _ k: String) { d.set(v, forKey: k) }
}

/// Uma sessão do StormSaber: jogo, áudio, cabeça (3DoF + extras), dedos como sabres e menus (tudo na thread principal).
final class SaberSession: ObservableObject {
    enum Screen: Equatable { case title, options, adjust, songs, result, playing }

    @Published var screen: Screen = .title
    @Published var stereo = false
    @Published var twoSabers = true { didSet { game.twoSabers = twoSabers } }
    @Published var fingerSabers: Bool { didSet { prefs.set(fingerSabers, "finger") } }
    @Published var wallsOn: Bool { didSet { prefs.set(wallsOn, "walls") } }
    @Published var tuning: SaberGame.SaberTuning { didSet { game.tuning = tuning; prefs.save(tuning) } }
    @Published var songs: [SongLibrary.Song] = []
    @Published var songIdx = 0
    @Published var diffIdx = 0
    @Published var status = ""
    @Published var importing = false

    /// Na telona da Sala os sabres vêm dos controles e dedos da Sala (`handleTouch = false` do StormSaberPane).
    var drivenExternally = false

    let game = SaberGame()
    let audio = SaberAudio()
    let aim = FingerAim(yawRange: 32, pitchRange: 26)
    private let prefs = SaberPrefs()
    private let engine: HeadTrackingEngine
    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let settings = StormSettings()
    let landscape: HeadsetLandscape
    private var yawRef: Float?
    private(set) var headYaw: Float = 0, headPitch: Float = 0
    private var yaw0: [Float] = [0, 0], sy: [Float] = [0, 0], sp: [Float] = [0, 0], have = [false, false]
    private(set) var curSong: SongLibrary.Song?
    private(set) var curDiff: SongLibrary.Diff?

    init() {
        landscape = HeadsetLandscape(rawValue: StormSettings().orientation) ?? .default
        engine = HeadTrackingEngine(mode: .threeDoF, landscape: landscape)
        let p = SaberPrefs()
        fingerSabers = p.bool("finger", true)
        wallsOn = p.bool("walls", true)
        tuning = p.tuning()
        game.tuning = tuning
        game.audio = audio
        audio.onFinished = { [weak self] in self?.game.audioFinished(now: ProcessInfo.processInfo.systemUptime) }
        audio.onError = { [weak self] m in self?.status = m }
        rescan()
    }

    func rescan() { songs = SongLibrary.scan() }

    // MARK: cabeça

    func start() {
        ControllerHub.shared.start()
        yawRef = nil
        engine.setExtras(leanOn: settings.leanOn, leanCm: settings.leanCm, baroOn: settings.baroOn, baroGain: settings.baroGain, send: false)
        engine.requestRecenter()
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1 / 100
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] dm, _ in
                guard let self = self, let dm = dm else { return }
                let q = dm.attitude.quaternion
                let s = MotionSample(attitude: Quat(w: q.w, x: q.x, y: q.y, z: q.z), gravity: Vec3(dm.gravity.x, dm.gravity.y, dm.gravity.z),
                                     rotationRate: Vec3(dm.rotationRate.x, dm.rotationRate.y, dm.rotationRate.z), timestamp: dm.timestamp)
                if let p = self.engine.ingest(s, now: ProcessInfo.processInfo.systemUptime) { self.head(p.quat) }
            }
        }
        if settings.baroOn && CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] d, _ in
                if let d = d { self?.engine.ingestAltitude(d.relativeAltitude.doubleValue) }
            }
        }
    }

    /// Quatérnio no referencial do SteamVR → yaw/pitch da cena (StormSaberActivity.tick).
    private func head(_ q: Quat) {
        let w = Float(q.w), x = Float(q.x), y = Float(q.y), z = Float(q.z)
        let fx = -2 * (x * z + w * y), fy = -2 * (y * z - w * x), fz = -(1 - 2 * (x * x + y * y))
        let yaw = atan2(-fx, -fz) * 180 / .pi
        let pitch = asin(min(max(fy, -1), 1)) * 180 / .pi
        if yawRef == nil { yawRef = yaw }
        var dy = yaw - (yawRef ?? 0)
        while dy > 180 { dy -= 360 }
        while dy < -180 { dy += 360 }
        headYaw = dy; headPitch = pitch
        let e = engine.extrasValue
        game.bodyX = settings.leanOn ? e.lean : 0
        game.bodyZ = settings.baroOn ? e.drop : 0
    }

    func recenter() { yawRef = nil; engine.requestRecenter() }

    func stop() {
        ControllerHub.shared.stop()
        motion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        game.stop()
        audio.stop()
    }

    // MARK: fluxo

    func showTitle() { audio.stop(); game.stop(); status = ""; screen = .title }

    func showSongs() {
        game.stop()
        screen = .songs
        guard !songs.isEmpty else { audio.stop(); return }
        songIdx = min(max(songIdx, 0), songs.count - 1)
        let s = songs[songIdx]
        diffIdx = min(max(diffIdx, 0), s.diffs.count - 1)
        curSong = s
        audio.volume = 0.6
        audio.load(s.audio) { [weak self] ok in                       // prévia a partir dos 40 s (MainMenu.cs)
            guard ok, let self = self, self.screen == .songs, self.curSong == s else { return }
            self.audio.play(from: self.audio.duration > 45 ? 40 : 0)
        }
    }

    func nextSong(_ k: Int) { guard !songs.isEmpty else { return }; songIdx = (songIdx + k + songs.count) % songs.count; diffIdx = 0; showSongs() }

    func play() {
        guard songs.indices.contains(songIdx) else { return }
        let s = songs[songIdx], d = s.diffs[min(max(diffIdx, 0), s.diffs.count - 1)]
        start(s, d)
    }

    func retry() { if let s = curSong, let d = curDiff { start(s, d) } else { showSongs() } }

    private func start(_ s: SongLibrary.Song, _ d: SongLibrary.Diff) {
        audio.stop()
        let notes = SongLibrary.notes(s, d)
        let walls = wallsOn ? SongLibrary.walls(s, d) : []
        game.twoSabers = twoSabers
        guard game.start(notes: notes, walls: walls) else { status = "Mapa sem notas ou formato não suportado"; showSongs(); return }
        curSong = s; curDiff = d
        aim.reset()
        if fingerSabers { aim.showBoth() }
        audio.volume = 1
        audio.load(s.audio)
        status = ""
        screen = .playing
    }

    /// Um quadro do jogo (chamado pelo desenho).
    func tick(dt: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        if screen == .playing {
            for i in 0..<2 where !drivenExternally {
                let c = ControllerHub.shared.hand(left: i == 0)
                if c.active(now: now) {
                    // controle real (ESP32 ou celular): yaw relativo ao primeiro pacote, com a suavização adaptativa da Sala 3D
                    if !have[i] { have[i] = true; yaw0[i] = c.yaw; sy[i] = 0; sp[i] = c.pitch }
                    var ey = c.yaw - yaw0[i] - sy[i]
                    while ey > 180 { ey -= 360 }
                    while ey < -180 { ey += 360 }
                    let ep = c.pitch - sp[i], err = (ey * ey + ep * ep).squareRoot()
                    let al = 1 - exp(-dt / (0.05 / (1 + err / 6)))
                    sy[i] += ey * al; sp[i] += ep * al
                    let yr = sy[i] * .pi / 180, pr = sp[i] * .pi / 180
                    game.setSaber(i, dx: -sin(yr) * cos(pr), dy: cos(yr) * cos(pr), dz: sin(pr), on: true)
                    continue
                }
                have[i] = false
                if fingerSabers && aim.used[i] {
                    let yr = aim.yaw[i] * .pi / 180, pr = aim.pitch[i] * .pi / 180
                    game.setSaber(i, dx: sin(yr) * cos(pr), dy: cos(yr) * cos(pr), dz: sin(pr), on: true)
                } else { game.setSaber(i, dx: 0, dy: 1, dz: 0, on: false) }
            }
            game.step(dt: dt, now: now)
            if let r = game.result { _ = r; audio.stop(); screen = .result }
        }
    }

    func endGame() { audio.stop(); game.stop(); showSongs() }

    // MARK: importação (app Arquivos)

    func importItems(_ urls: [URL]) {
        var ok = 0, errs: [String] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            do { try SongLibrary.importItem(u); ok += 1 } catch { errs.append("\(u.lastPathComponent): \(error)") }
        }
        rescan()
        status = "\(ok) música(s) importada(s)" + (errs.isEmpty ? "" : " · falhas: " + errs.joined(separator: "; "))
        showSongs()
    }
}

/// Tela do jogo avulso: toque → sabres e desenho pela `SaberScene`.
final class SaberCanvas: UIView {
    weak var session: SaberSession?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let scene = SaberScene()
    private var touchIds: [ObjectIdentifier: Int] = [:]
    private var nextId = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 8 / 255, green: 6 / 255, blue: 14 / 255, alpha: 1)
        isMultipleTouchEnabled = true
        contentScaleFactor = min(UIScreen.main.nativeScale, 1.5)          // desenho na CPU: resolução moderada
        isOpaque = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(frameTick))
        l.add(to: .main, forMode: .common)
        link = l
        last = 0
    }

    @objc private func frameTick(_ l: CADisplayLink) {
        let dt = last == 0 ? 0.016 : min(max(Float(l.timestamp - last), 0.001), 0.05)
        last = l.timestamp
        guard let s = session else { return }
        s.tick(dt: dt)
        scene.advance(dt: dt, playing: s.screen == .playing)
        setNeedsDisplay()
    }

    // MARK: toque → sabres (metade esquerda/direita)

    private func touchesUpdate(_ touches: Set<UITouch>, phase: Int) {
        guard let s = session, s.screen == .playing, s.fingerSabers else { return }
        do {
            let now = ProcessInfo.processInfo.systemUptime
            let w = Float(bounds.width), h = Float(bounds.height)
            for t in touches {
                let p = t.location(in: self)
                let key = ObjectIdentifier(t)
                switch phase {
                case 0: let id = nextId; nextId += 1; touchIds[key] = id; s.aim.down(id: id, x: Float(p.x), y: Float(p.y), w: w, h: h, now: now)
                case 1: if let id = touchIds[key] { s.aim.move(id: id, x: Float(p.x), y: Float(p.y), w: w, h: h, now: now) }
                default: if let id = touchIds.removeValue(forKey: key) { s.aim.up(id: id, cancelled: phase == 3, now: now) }
                }
            }
        }
    }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { touchesUpdate(t, phase: 0) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { touchesUpdate(t, phase: 1) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { touchesUpdate(t, phase: 2) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { touchesUpdate(t, phase: 3) }

    override func draw(_ rect: CGRect) {
        guard let s = session, let c = UIGraphicsGetCurrentContext() else { return }
        scene.draw(c, s, w: bounds.width, h: bounds.height)
    }
}

/// Cena do StormSaber desenhada com Core Graphics (mesma projeção e desenho do `StormSaberPane.drawScene`). Usada pela
/// tela avulsa e pela telona da Sala (contexto com origem em cima; o texto usa o contexto atual do UIKit).
final class SaberScene {
    private var scroll: Float = 0
    private var gF: CGFloat = 1, gCx: CGFloat = 0, gCy: CGFloat = 0, gEye: Float = 0
    private var hCy: Float = 1, hSy: Float = 0, hCp: Float = 1, hSp: Float = 0
    private var bg: CGImage?
    private let ipd: Float = 0.064
    private let uiD: Float = 2.2
    /// Aviso "sem sabres" dentro da cena (jogo avulso). Na telona o aviso é o texto de baixo do painel (`hud`).
    var hudInScene = true

    static let red = UIColor(red: 1, green: 28 / 255, blue: 40 / 255, alpha: 1)
    static let blue = UIColor(red: 0, green: 144 / 255, blue: 1, alpha: 1)
    static func color(_ c: Int) -> UIColor { c == 0 ? red : blue }

    /// `scroll += dt * (PLAY ? SPEED : 1.5)` do `onDraw`.
    func advance(dt: Float, playing: Bool) { scroll += dt * (playing ? SaberGame.speed : 1.5) }

    func draw(_ c: CGContext, _ s: SaberSession, w: CGFloat, h: CGFloat, head: Bool = true) {
        let y = head ? s.headYaw * .pi / 180 : 0, p = head ? s.headPitch * .pi / 180 : 0
        hCy = cos(y); hSy = sin(y); hCp = cos(p); hSp = sin(p)
        if s.stereo {
            c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: w / 2, height: h)); scene(c, s, ox: 0, w: w / 2, h: h, eye: -ipd / 2); c.restoreGState()
            c.saveGState(); c.clip(to: CGRect(x: w / 2, y: 0, width: w / 2, height: h)); scene(c, s, ox: w / 2, w: w / 2, h: h, eye: ipd / 2); c.restoreGState()
        } else { scene(c, s, ox: 0, w: w, h: h, eye: 0) }
    }

    /// mundo (x direita, d frente, z cima) → câmera
    private func toCam(_ x: Float, _ d: Float, _ z: Float) -> SIMD3<Float> {
        let x1 = x * hCy + d * hSy, d1 = -x * hSy + d * hCy
        return SIMD3(x1, d1 * hCp + z * hSp, -d1 * hSp + z * hCp)
    }
    private func px(_ x: Float, _ d: Float) -> CGFloat { gCx + gF * CGFloat((x - gEye) / d) }
    private func py(_ z: Float, _ d: Float) -> CGFloat { gCy - gF * CGFloat(z / d) }

    private func background(_ c: CGContext, _ r: CGRect) {
        if bg == nil {
            let bw = 256, bh = 144
            if let ctx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                let cs = CGColorSpaceCreateDeviceRGB()
                let g1 = CGGradient(colorsSpace: cs, colors: [UIColor(red: 120 / 255, green: 22 / 255, blue: 46 / 255, alpha: 1).cgColor,
                                                             UIColor(red: 84 / 255, green: 40 / 255, blue: 124 / 255, alpha: 1).cgColor,
                                                             UIColor(red: 8 / 255, green: 72 / 255, blue: 156 / 255, alpha: 1).cgColor] as CFArray, locations: [0, 0.5, 1])!
                ctx.drawLinearGradient(g1, start: .zero, end: CGPoint(x: bw, y: 0), options: [])
                let g2 = CGGradient(colorsSpace: cs, colors: [UIColor(white: 0, alpha: 150 / 255).cgColor, UIColor(white: 0, alpha: 0).cgColor,
                                                             UIColor(white: 0, alpha: 175 / 255).cgColor] as CFArray, locations: [0, 0.5, 1])!
                ctx.drawLinearGradient(g2, start: CGPoint(x: 0, y: bh), end: .zero, options: [])
                let g3 = CGGradient(colorsSpace: cs, colors: [UIColor(red: 1, green: 205 / 255, blue: 1, alpha: 160 / 255).cgColor,
                                                             UIColor(red: 1, green: 205 / 255, blue: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
                let cc = CGPoint(x: CGFloat(bw) / 2, y: CGFloat(bh) * 0.54)
                ctx.drawRadialGradient(g3, startCenter: cc, startRadius: 0, endCenter: cc, endRadius: CGFloat(bh) * 0.62, options: [])
                bg = ctx.makeImage()
            }
        }
        if let b = bg { c.draw(b, in: r) }
    }

    private func halo(_ c: CGContext, _ col: UIColor, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ alpha: CGFloat) {
        guard r > 0.5, alpha > 0 else { return }
        var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
        col.getRed(&rr, green: &gg, blue: &bb, alpha: &aa)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let g = CGGradient(colorsSpace: cs, colors: [UIColor(red: rr, green: gg, blue: bb, alpha: alpha).cgColor,
                                                         UIColor(red: rr, green: gg, blue: bb, alpha: alpha * 90 / 255).cgColor,
                                                         UIColor(red: rr, green: gg, blue: bb, alpha: 0).cgColor] as CFArray, locations: [0, 0.35, 1]) else { return }
        c.saveGState(); c.setBlendMode(.plusLighter)
        c.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
        c.restoreGState()
    }

    private func shade(_ col: UIColor, _ k: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        col.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: min(r * k, 1), green: min(g * k, 1), blue: min(b * k, 1), alpha: 1)
    }
    private func lighten(_ col: UIColor, _ t: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        col.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r + (1 - r) * t, green: g + (1 - g) * t, blue: b + (1 - b) * t, alpha: 1)
    }

    private func poly(_ c: CGContext, _ pts: [CGPoint], fill: UIColor? = nil, stroke: UIColor? = nil, width: CGFloat = 1) {
        guard let f = pts.first else { return }
        c.beginPath(); c.move(to: f); for p in pts.dropFirst() { c.addLine(to: p) }; c.closePath()
        if let fl = fill { c.setFillColor(fl.cgColor); c.fillPath() }
        if let st = stroke {
            c.beginPath(); c.move(to: f); for p in pts.dropFirst() { c.addLine(to: p) }; c.closePath()
            c.setStrokeColor(st.cgColor); c.setLineWidth(width); c.strokePath()
        }
    }

    private func strip(_ c: CGContext, _ a: CGPoint, _ aw: CGFloat, _ b: CGPoint, _ bw: CGFloat, _ col: UIColor, add: Bool = false) {
        let dx = b.x - a.x, dy = b.y - a.y, len = max(hypot(dx, dy), 1e-3), nx = -dy / len, ny = dx / len
        if add { c.saveGState(); c.setBlendMode(.plusLighter) }
        poly(c, [CGPoint(x: a.x + nx * aw, y: a.y + ny * aw), CGPoint(x: b.x + nx * bw, y: b.y + ny * bw),
                 CGPoint(x: b.x - nx * bw, y: b.y - ny * bw), CGPoint(x: a.x - nx * aw, y: a.y - ny * aw)], fill: col)
        if add { c.restoreGState() }
    }

    private static let rails: [Float] = [-1.9, -0.9, -2.8, 0.6, -3.6, -0.2, -4.8, 1.4, -2.3, 1.8, -1.3, -1.5,
                                         1.9, -0.9, 2.8, 0.6, 3.6, -0.2, 4.8, 1.4, 2.3, 1.8, 1.3, -1.5]

    private func drawRails(_ c: CGContext) {
        let cycle: Float = 24
        c.saveGState(); c.setBlendMode(.plusLighter); c.setLineCap(.round)
        for r in 0..<(Self.rails.count / 2) {
            let x = Self.rails[r * 2], z = Self.rails[r * 2 + 1]
            let col = x < 0 ? Self.red : Self.blue
            for k in 0..<3 {
                var d0 = (((Float(r) * 3.7 + Float(k) * 8 - scroll).truncatingRemainder(dividingBy: cycle)) + cycle).truncatingRemainder(dividingBy: cycle) + 0.5
                let d1 = d0 + 3.4
                if d0 < 0.5 { d0 = 0.5 }
                let a = CGFloat(min(max(0.25 + 0.75 * (1 - d0 / cycle), 0), 1))
                let c0 = toCam(x, d0, z), c1 = toCam(x, d1, z)
                if c0.y < 0.2 && c1.y < 0.2 { continue }
                let dd0 = max(c0.y, 0.2), dd1 = max(c1.y, 0.2)
                let p0 = CGPoint(x: px(c0.x, dd0), y: py(c0.z, dd0)), p1 = CGPoint(x: px(c1.x, dd1), y: py(c1.z, dd1))
                let wd = min(max(gF * 0.07 / CGFloat((dd0 + dd1) / 2), 1.5), 40)
                for (mul, al, cc) in [(3.2, 60.0, col), (1.6, 120.0, col), (0.6, 230.0, lighten(col, 0.7))] {
                    c.setStrokeColor(cc.withAlphaComponent(CGFloat(al / 255) * a).cgColor); c.setLineWidth(wd * CGFloat(mul))
                    c.beginPath(); c.move(to: p0); c.addLine(to: p1); c.strokePath()
                }
            }
        }
        c.restoreGState()
    }

    private func drawCube(_ c: CGContext, _ b0: SaberGame.Cube) {
        let cam = toCam(b0.x, b0.d, b0.z)
        let bx = cam.x, bd = cam.y, bz = cam.z
        let hh = SaberGame.cube / 2
        let df = bd - hh, db = bd + hh
        if df < 0.12 { return }
        let col = Self.color(b0.color)
        let phi: Float = b0.dir == 8 ? 0 : { let sw = SaberGame.swipe(b0.dir); return atan2(sw.x, -sw.y) }()
        let cs = cos(phi), sn = sin(phi)
        let lx: [Float] = [-hh, hh, hh, -hh], lz: [Float] = [-hh, -hh, hh, hh]
        var q = [CGPoint](repeating: .zero, count: 8)
        for k in 0..<4 {
            let wx = bx + lx[k] * cs - lz[k] * sn, wz = bz + lx[k] * sn + lz[k] * cs
            q[k] = CGPoint(x: px(wx, df), y: py(wz, df)); q[k + 4] = CGPoint(x: px(wx, db), y: py(wz, db))
        }
        let s = gF * CGFloat(SaberGame.cube / bd)
        halo(c, col, px(bx, bd), py(bz, bd), s * 2, 150 / 255)
        let nxl: [Float] = [0, 1, 0, -1], nzl: [Float] = [-1, 0, 1, 0]
        for e in 0..<4 {
            let i = e, j = (e + 1) % 4
            let nx = nxl[e] * cs - nzl[e] * sn, nz = nxl[e] * sn + nzl[e] * cs
            let fx = bx + (lx[i] + lx[j]) / 2 * cs - (lz[i] + lz[j]) / 2 * sn, fz = bz + (lx[i] + lx[j]) / 2 * sn + (lz[i] + lz[j]) / 2 * cs
            if nx * (gEye - fx) + nz * (0 - fz) <= 0 { continue }
            let lit = min(max(-0.45 * nx + 0.85 * nz, -1), 1)
            poly(c, [q[i], q[j], q[j + 4], q[i + 4]], fill: shade(lighten(col, 0.12), CGFloat(min(max(0.62 + 0.38 * lit, 0.25), 1))))
        }
        poly(c, [q[0], q[1], q[2], q[3]], fill: shade(col, 0.5), stroke: lighten(col, 0.35), width: max(2, s * 0.07))
        let bxs: [Float], bzs: [Float]
        if b0.dir == 8 { bxs = [-0.28 * hh, 0.28 * hh, 0.28 * hh, -0.28 * hh]; bzs = [-0.28 * hh, -0.28 * hh, 0.28 * hh, 0.28 * hh] }
        else { bxs = [-0.70 * hh, 0.70 * hh, 0.70 * hh, -0.70 * hh]; bzs = [-0.82 * hh, -0.82 * hh, -0.42 * hh, -0.42 * hh] }
        let arrow = (0..<4).map { k -> CGPoint in
            let wx = bx + bxs[k] * cs - bzs[k] * sn, wz = bz + bxs[k] * sn + bzs[k] * cs
            return CGPoint(x: px(wx, df), y: py(wz, df))
        }
        poly(c, arrow, fill: lighten(col, 0.88))
    }

    private func drawSaber(_ c: CGContext, _ g: SaberGame, _ i: Int) {
        let col = Self.color(i)
        let h = toCam(g.hand[i].x, g.hand[i].y, g.hand[i].z), t = toCam(g.tip[i].x, g.tip[i].y, g.tip[i].z)
        let d = t - h, ht: Float = 0.16
        let d0 = max(h.y, 0.12), d1 = max(h.y + d.y * ht, 0.12), d2 = max(t.y, 0.12)
        let p0 = CGPoint(x: px(h.x, d0), y: py(h.z, d0))
        let p1 = CGPoint(x: px(h.x + d.x * ht, d1), y: py(h.z + d.z * ht, d1))
        let p2 = CGPoint(x: px(t.x, d2), y: py(t.z, d2))
        let w0 = gF * 0.030 / CGFloat(d0), w1 = gF * 0.027 / CGFloat(d1), w2 = gF * 0.027 / CGFloat(d2)
        strip(c, p0, w0, p1, w1, UIColor(red: 46 / 255, green: 46 / 255, blue: 58 / 255, alpha: 1))
        strip(c, p0, w0 * 0.55, p1, w1 * 0.55, UIColor(red: 120 / 255, green: 120 / 255, blue: 140 / 255, alpha: 1))
        halo(c, col, (p1.x + p2.x) / 2, (p1.y + p2.y) / 2, hypot(p2.x - p1.x, p2.y - p1.y) * 0.75, 70 / 255)
        strip(c, p1, w1 * 3.4, p2, w2 * 3.4, col.withAlphaComponent(55 / 255), add: true)
        strip(c, p1, w1 * 1.9, p2, w2 * 1.9, col.withAlphaComponent(120 / 255), add: true)
        strip(c, p1, w1, p2, w2, col)
        strip(c, p1, w1 * 0.45, p2, w2 * 0.45, .white, add: true)
        halo(c, .white, p2.x, p2.y, w2 * 5, 120 / 255)
    }

    private func drawWall(_ c: CGContext, _ w: SongLibrary.Wall, T: Float) {
        let front = (w.t - T) * SaberGame.speed, back = front + w.dur * SaberGame.speed
        if back < 0.25 || front > SaberGame.spawn { return }
        let df = max(front, 0.25), db = min(back, SaberGame.spawn)
        let x0 = SaberGame.lanes[w.lane] - 0.22, x1 = SaberGame.lanes[min(w.lane + w.width - 1, 3)] + 0.22
        let z0: Float = w.type == 0 ? -1.6 : -0.12, z1: Float = 1.0
        let cx = [x0, x1, x1, x0], cz = [z0, z0, z1, z1]
        func pt(_ x: Float, _ z: Float, _ d: Float) -> CGPoint { let p = toCam(x, d, z); let dd = max(p.y, 0.12); return CGPoint(x: px(p.x, dd), y: py(p.z, dd)) }
        let fill = UIColor(red: 1, green: 40 / 255, blue: 70 / 255, alpha: 70 / 255)
        for k in 0..<4 {
            let j = (k + 1) % 4
            poly(c, [pt(cx[k], cz[k], df), pt(cx[j], cz[j], df), pt(cx[j], cz[j], db), pt(cx[k], cz[k], db)], fill: fill)
        }
        poly(c, [pt(x0, z0, df), pt(x1, z0, df), pt(x1, z1, df), pt(x0, z1, df)], fill: fill.withAlphaComponent(110 / 255),
             stroke: UIColor(red: 1, green: 110 / 255, blue: 130 / 255, alpha: 230 / 255), width: max(2, gF * 0.012 / CGFloat(df)))
    }

    private func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, color: UIColor) {
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
        let sz = (s as NSString).size(withAttributes: a)
        (s as NSString).draw(at: CGPoint(x: x - sz.width / 2, y: y - sz.height), withAttributes: a)
    }

    private func scene(_ c: CGContext, _ s: SaberSession, ox: CGFloat, w: CGFloat, h: CGFloat, eye: Float) {
        gF = h * 1.05; gCx = ox + w / 2; gCy = h * 0.46; gEye = eye
        background(c, CGRect(x: ox, y: 0, width: w, height: h))
        drawRails(c)
        guard s.screen == .playing || s.screen == .result else { return }
        let g = s.game
        for wl in g.walls { drawWall(c, wl, T: g.T) }
        for b in g.cubes.sorted(by: { $0.d > $1.d }) { drawCube(c, b) }
        for q in g.flashes {
            let p = toCam(q.x, q.d, q.z); if p.y < 0.15 { continue }
            let a = CGFloat(min(max(q.life / 0.35, 0), 1)), dd = max(p.y, 0.3)
            let base = gF * CGFloat(SaberGame.cube / dd)
            halo(c, .white, px(p.x, dd), py(p.z, dd), base * (1.2 + (1 - a) * 3), a * 220 / 255)
            halo(c, Self.color(q.color), px(p.x, dd), py(p.z, dd), base * (2 + (1 - a) * 4), a * 160 / 255)
        }
        for q in g.pieces {
            let p = toCam(q.x, q.d, q.z); if p.y < 0.15 { continue }
            let dd = max(p.y, 0.3), sz = gF * CGFloat(SaberGame.cube / dd)
            let x = px(p.x, dd), y = py(p.z, dd), a = CGFloat(min(max(q.life / 2, 0), 1))
            halo(c, Self.color(q.color), x, y, sz * 1.6, a * 120 / 255)
            c.saveGState(); c.translateBy(x: x, y: y); c.rotate(by: CGFloat((-q.ang + q.rot) * .pi / 180))
            c.clip(to: q.side == 0 ? CGRect(x: -sz, y: -sz, width: 2 * sz, height: sz) : CGRect(x: -sz, y: 0, width: 2 * sz, height: sz))
            c.setFillColor(lighten(Self.color(q.color), 0.2).withAlphaComponent(a).cgColor)
            c.addPath(UIBezierPath(roundedRect: CGRect(x: -sz / 2, y: -sz / 2, width: sz, height: sz), cornerRadius: sz * 0.1).cgPath); c.fillPath()
            c.restoreGState()
        }
        if s.screen == .playing {
            for i in 0..<2 where g.active[i] && !(i == 0 && !g.twoSabers) { drawSaber(c, g, i) }
        }
        for q in g.popups {
            let a = CGFloat(min(max(q.life / 0.9, 0), 1)), rise = Float(1 - a) * 0.25, d = max(q.d, 0.4)
            let col = q.warn ? UIColor(red: 1, green: 150 / 255, blue: 40 / 255, alpha: 1) : UIColor(red: 1, green: 70 / 255, blue: 80 / 255, alpha: 1)
            text(q.text, px(q.x, d), py(q.z + rise, d), size: gF * 0.085 / CGFloat(d), color: col.withAlphaComponent(a))
        }
        // HUD a 2,2 m, igual nos dois olhos: vidas, pontos, precisão, multiplicador e combo
        let d = uiD, pip: Float = 0.058, gap: Float = 0.016, total = Float(SaberGame.maxLives) * pip + Float(SaberGame.maxLives - 1) * gap
        for k in 0..<SaberGame.maxLives {
            let x0 = -total / 2 + Float(k) * (pip + gap), z0: Float = 0.66
            let r = CGRect(x: px(x0, d), y: py(z0, d), width: px(x0 + pip, d) - px(x0, d), height: py(z0 - pip * 0.55, d) - py(z0, d))
            let on = k < g.lives, low = g.lives <= 3
            let col = on ? (low ? UIColor(red: 1, green: 80 / 255, blue: 90 / 255, alpha: 1) : UIColor(red: 176 / 255, green: 96 / 255, blue: 1, alpha: 1))
                         : UIColor(red: 120 / 255, green: 100 / 255, blue: 150 / 255, alpha: 90 / 255)
            c.setFillColor(col.cgColor); c.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height * 0.45).cgPath); c.fillPath()
        }
        text(SaberFormat.points(g.score), px(0, d), py(-0.50, d), size: gF * 0.062 / CGFloat(d), color: .white)
        text(String(format: "%.1f%%   ·   x%d   ·   combo %d", g.accuracy, SaberGame.multAt(g.combo), g.combo), px(0, d), py(-0.60, d),
             size: gF * 0.040 / CGFloat(d), color: UIColor(red: 1, green: 214 / 255, blue: 90 / 255, alpha: 235 / 255))
        if hudInScene && s.screen == .playing && !g.active[0] && !g.active[1] {
            // `onDraw` do StormSaberPane: sem dedos como sabres, pede os controles
            text(s.fingerSabers ? "Arraste os dedos na tela para mover os sabres" : "Ligue os controles (ESP32/celular) para jogar",
                 px(0, d), py(-0.75, d), size: gF * 0.035 / CGFloat(d), color: .white)
        }
    }
}

enum SaberFormat {
    static func points(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = "."; f.locale = Locale(identifier: "pt_BR")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    static func diff(_ s: String) -> String { s.replacingOccurrences(of: "ExpertPlus", with: "Expert+") }
    static func diffColor(_ name: String) -> Color {
        switch name.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "+", with: "plus") {
        case "easy": return Color(red: 76 / 255, green: 175 / 255, blue: 80 / 255)
        case "normal": return Color(red: 33 / 255, green: 150 / 255, blue: 243 / 255)
        case "hard": return Color(red: 1, green: 152 / 255, blue: 0)
        case "expert": return Color(red: 244 / 255, green: 67 / 255, blue: 54 / 255)
        case "expertplus": return Color(red: 186 / 255, green: 85 / 255, blue: 1)
        default: return Color(red: 168 / 255, green: 85 / 255, blue: 247 / 255)
        }
    }
}

struct SaberCanvasView: UIViewRepresentable {
    let session: SaberSession
    func makeUIView(context: Context) -> SaberCanvas { let v = SaberCanvas(frame: .zero); v.session = session; return v }
    func updateUIView(_ v: SaberCanvas, context: Context) {}
}

/// Seletor de pastas/ZIP no app Arquivos.
struct SaberImporter: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    func makeCoordinator() -> Coord { Coord(onPick) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.zip, .folder], asCopy: false)
        p.allowsMultipleSelection = true
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ c: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(_ f: @escaping ([URL]) -> Void) { onPick = f }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}

/// Tela do StormSaber (StormSaberActivity + menus do StormSaberPane). Em estéreo, o menu aparece em cada olho.
struct StormSaberScreen: View {
    @StateObject private var s = SaberSession()
    @Environment(\.presentationMode) private var presentation
    private let purple = Color(red: 168 / 255, green: 85 / 255, blue: 247 / 255)

    var body: some View {
        ZStack {
            SaberCanvasView(session: s).ignoresSafeArea()
            if s.screen != .playing {
                if s.stereo {
                    HStack(spacing: 0) {
                        menuPanel.scaleEffect(0.5).frame(maxWidth: .infinity, maxHeight: .infinity)
                        menuPanel.scaleEffect(0.5).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.ignoresSafeArea()
                } else { menuPanel }
            }
            if s.screen == .playing {
                VStack {
                    HStack {
                        Spacer()
                        chip("Menu") { s.endGame() }
                    }
                    Spacer()
                }.padding(12)
            }
        }
        .statusBar(hidden: true)
        .navigationBarHidden(true)
        .sheet(isPresented: $s.importing) { SaberImporter { s.importItems($0) } }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            OrientationLock.set(OrientationLock.mask(for: s.landscape))
            s.start()
        }
        .onDisappear {
            s.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationLock.set(.portrait)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in s.audio.pause() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in s.audio.resume() }
    }

    private func chip(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: 14, weight: .semibold)).foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(Color(red: 30 / 255, green: 16 / 255, blue: 56 / 255).opacity(0.75)))
                .overlay(Capsule().stroke(purple, lineWidth: 1))
        }
    }

    private func btn(_ t: String, primary: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: primary ? 18 : 15, weight: .semibold)).foregroundColor(.white)
                .padding(.horizontal, 22).padding(.vertical, 9)
                .background(Capsule().fill(primary ? AnyShapeStyle(LinearGradient(colors: [Color(red: 104 / 255, green: 36 / 255, blue: 206 / 255),
                                                                                             Color(red: 176 / 255, green: 96 / 255, blue: 1)],
                                                                                    startPoint: .leading, endPoint: .trailing))
                                           : AnyShapeStyle(Color(red: 34 / 255, green: 18 / 255, blue: 62 / 255).opacity(0.85))))
                .overlay(Capsule().stroke(purple.opacity(0.7), lineWidth: 1))
        }
    }

    private var menuPanel: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                switch s.screen {
                case .title: title
                case .options: options
                case .adjust: adjust
                case .songs: songsView
                case .result: result
                case .playing: EmptyView()
                }
                if !s.status.isEmpty { Text(s.status).font(.footnote).foregroundColor(.orange).multilineTextAlignment(.center) }
            }
            .padding(20)
            .frame(minWidth: 380)
            .background(RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [Color(red: 30 / 255, green: 14 / 255, blue: 62 / 255).opacity(0.92),
                                                                                         Color(red: 12 / 255, green: 6 / 255, blue: 26 / 255).opacity(0.92)],
                                                                                startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(purple.opacity(0.8), lineWidth: 1.5))
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 560)
    }

    private var title: some View {
        VStack(spacing: 10) {
            Text("STORMSABER").font(.system(size: 40, weight: .heavy)).foregroundColor(purple)
            Text("Corte os blocos no ritmo da música").font(.subheadline).foregroundColor(Color(red: 220 / 255, green: 200 / 255, blue: 1))
            btn("▶   Jogar", primary: true) { s.showSongs() }
            btn("⚙   Opções") { s.screen = .options }
            btn("Sair") { presentation.wrappedValue.dismiss() }
            Text("Porte do OpenSaberVR (MIT © 2019 Daniel Isenmann)").font(.caption2).foregroundColor(.gray)
        }
    }

    private func toggleBtn(_ label: String, _ on: Bool, _ a: @escaping () -> Void) -> some View {
        btn((on ? "●  " : "○  ") + label + (on ? ": LIGADO" : ": DESLIGADO"), a)
    }

    private var options: some View {
        VStack(spacing: 8) {
            Text("Opções").font(.title2.bold()).foregroundColor(purple)
            btn(s.stereo ? "Visão: ESTÉREO SBS" : "Visão: MONO") { s.stereo.toggle() }
            btn("Sabres: " + (s.twoSabers ? "2" : "1")) { s.twoSabers.toggle() }
            toggleBtn("Dedos movem os sabres", s.fingerSabers) { s.fingerSabers.toggle() }
            toggleBtn("Obstáculos (paredes)", s.wallsOn) { s.wallsOn.toggle() }
            Text("Metade esquerda da tela = sabre esquerdo · metade direita = sabre direito. Segure um instante e arraste para mirar; toque curto = gatilho.")
                .font(.caption).foregroundColor(Color(red: 210 / 255, green: 190 / 255, blue: 240 / 255)).multilineTextAlignment(.center)
            btn("Ajustar sabres (tamanho e posição)") { s.screen = .adjust }
            btn("Recentralizar a cabeça") { s.recenter() }
            btn("‹  Voltar") { s.screen = .title }
        }
    }

    private func row(_ name: String, _ v: Float, unit: String = " m", _ minus: @escaping () -> Void, _ plus: @escaping () -> Void) -> some View {
        HStack {
            btn("−", minus)
            Text("\(name): \(String(format: "%.2f", v))\(unit)").foregroundColor(.white).frame(width: 230)
            btn("+", plus)
        }
    }

    private var adjust: some View {
        VStack(spacing: 6) {
            Text("Ajustar sabres").font(.title2.bold()).foregroundColor(purple)
            row("Comprimento", s.tuning.length, { s.tuning.length -= 0.1; s.tuning.clamp() }, { s.tuning.length += 0.1; s.tuning.clamp() })
            row("Afastamento lateral", s.tuning.handX, { s.tuning.handX -= 0.03; s.tuning.clamp() }, { s.tuning.handX += 0.03; s.tuning.clamp() })
            row("Altura da mão", s.tuning.handZ, { s.tuning.handZ -= 0.05; s.tuning.clamp() }, { s.tuning.handZ += 0.05; s.tuning.clamp() })
            row("Distância da mão", s.tuning.handD, { s.tuning.handD -= 0.05; s.tuning.clamp() }, { s.tuning.handD += 0.05; s.tuning.clamp() })
            row("Alcance (ângulo ×)", s.tuning.aimGain, unit: " ×", { s.tuning.aimGain -= 0.1; s.tuning.clamp() }, { s.tuning.aimGain += 0.1; s.tuning.clamp() })
            HStack { btn("Restaurar") { s.tuning = SaberGame.SaberTuning() }; btn("‹  Voltar") { s.screen = .options } }
        }
    }

    @ViewBuilder private var songsView: some View {
        if s.songs.isEmpty {
            Text("Nenhuma música encontrada").font(.title2.bold()).foregroundColor(purple)
            Text("Baixe músicas do BeatSaver / BeastSaber e importe o .zip (ou a pasta) aqui, ou coloque em Arquivos › No meu iPhone › StormVR › Playlists.")
                .font(.footnote).foregroundColor(.white).multilineTextAlignment(.center)
            HStack { btn("Importar…", primary: true) { s.importing = true }; btn("Atualizar lista") { s.rescan(); s.showSongs() }; btn("‹  Voltar") { s.showTitle() } }
        } else {
            let song = s.songs[min(max(s.songIdx, 0), s.songs.count - 1)]
            Text("ESCOLHA A MÚSICA").font(.caption).foregroundColor(Color(red: 200 / 255, green: 170 / 255, blue: 250 / 255))
            HStack(spacing: 14) {
                btn("◀") { s.nextSong(-1) }
                cover(song).frame(width: 130, height: 130).clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(purple, lineWidth: 2))
                btn("▶") { s.nextSong(1) }
            }
            Text(song.name).font(.title3.bold()).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.center)
            Text(song.artist).font(.subheadline).foregroundColor(purple).lineLimit(1)
            Text("♪ \(Int(song.bpm)) BPM    ·    \(s.songIdx + 1) / \(s.songs.count)").font(.caption).foregroundColor(Color(red: 220 / 255, green: 200 / 255, blue: 1))
            HStack(spacing: 6) {
                ForEach(Array(song.diffs.enumerated()), id: \.offset) { k, d in
                    let sel = k == s.diffIdx, c = SaberFormat.diffColor(d.name)
                    Button { s.diffIdx = k } label: {
                        Text(SaberFormat.diff(d.name)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(sel ? c : Color(red: 24 / 255, green: 12 / 255, blue: 44 / 255).opacity(0.6)))
                            .overlay(Capsule().stroke(c, lineWidth: sel ? 2 : 1))
                    }
                }
            }
            HStack { btn("▶   Jogar", primary: true) { s.play() }; btn("Importar…") { s.importing = true }; btn("‹  Voltar") { s.showTitle() } }
        }
    }

    @ViewBuilder private func cover(_ song: SongLibrary.Song) -> some View {
        if let u = song.cover, let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFill()
        } else { Color(red: 30 / 255, green: 16 / 255, blue: 56 / 255) }
    }

    private func stat(_ k: String, _ v: String, _ c: Color = .white) -> some View {
        HStack { Text(k).foregroundColor(Color(red: 200 / 255, green: 180 / 255, blue: 240 / 255)); Spacer(); Text(v).bold().foregroundColor(c) }.frame(width: 320)
    }

    private var result: some View {
        let g = s.game, fail = g.failed, pct = g.finalPercent
        let green = Color(red: 120 / 255, green: 230 / 255, blue: 140 / 255), redc = Color(red: 1, green: 110 / 255, blue: 120 / 255)
        return VStack(spacing: 6) {
            Text(fail ? "VOCÊ PERDEU" : "MÚSICA CONCLUÍDA").font(.title2.bold()).foregroundColor(fail ? Color(red: 1, green: 90 / 255, blue: 100 / 255) : purple)
            Text((s.curSong?.name ?? "") + "  ·  " + SaberFormat.diff(s.curDiff?.name ?? "")).font(.caption).foregroundColor(.white).lineLimit(1)
            Text(SaberGame.rank(pct, fail: fail)).font(.system(size: 64, weight: .heavy))
                .foregroundColor(fail ? Color(red: 1, green: 90 / 255, blue: 100 / 255) : Color(red: 1, green: 214 / 255, blue: 90 / 255))
            stat("Pontuação", SaberFormat.points(g.score))
            stat("Precisão", String(format: "%.1f %%", pct), Color(red: 1, green: 214 / 255, blue: 90 / 255))
            stat("Acertos", "\(g.hits) / \(g.totalNotes)", green)
            stat("Erros", "\(g.misses)", g.misses == 0 ? green : redc)
            stat("Melhor combo", "\(g.maxCombo)")
            if !g.walls.isEmpty { stat("Paredes batidas", "\(g.wallHits)", g.wallHits == 0 ? green : .orange) }
            if fail { stat("Notas restantes", "\(max(g.totalNotes - g.processed, 0))") }
            HStack { btn("↻   Tentar de novo", primary: true) { s.retry() }; btn("Músicas") { s.showSongs() } }
        }
    }
}
