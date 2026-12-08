import Foundation
import simd

/// O que um laser/mão está apontando (VrState.Hit).
public enum VRHit: Int { case none = 0, win, toolbar, keyboard, bar, corner, kbBar }

/// Para onde vão as ações da sala (a entrada do Moonlight e o app).
public protocol VRRoomSink: AnyObject {
    /// Ponteiro k (0 = esquerdo, 1 = direito) encostou/moveu/soltou na telona; (u, v) em 0..1 da imagem.
    func pointerDown(_ k: Int, u: Float, v: Float)
    func pointerMove(_ k: Int, u: Float, v: Float)
    func pointerUp(_ k: Int, u: Float, v: Float)
    func hover(u: Float, v: Float)
    func scroll(up: Bool)
    func typeText(_ s: String)
    func virtualKey(_ vk: Int)
    /// Botões que o app trata (6DoF, mãos, câmera, centrar, sair, Home…).
    func toolbar(_ b: VRToolbarLayout.Button)
    /// Grip do controle ESP32/celular sobre a janela = botão direito do mouse (`gripRight`).
    func gripRight(_ k: Int, pressed: Bool, u: Float, v: Float)
}

/// Filtro One Euro de 2 canais (HandTracker.kt:36), para a mira.
struct VROneEuro2 {
    var minCutoff: Float
    let beta: Float, dCutoff: Float
    private var x = SIMD2<Float>(0, 0), dx = SIMD2<Float>(0, 0), t: Float = 0, started = false
    init(minCutoff: Float, beta: Float, dCutoff: Float) { self.minCutoff = minCutoff; self.beta = beta; self.dCutoff = dCutoff }
    mutating func reset() { started = false }
    static func alpha(_ cutoff: Float, _ dt: Float) -> Float { 1 / (1 + (1 / (2 * .pi * cutoff)) / dt) }
    mutating func apply(_ v: SIMD2<Float>, t now: Float) -> SIMD2<Float> {
        if !started { x = v; dx = .zero; t = now; started = true; return v }
        let dt = max(now - t, 1e-3); t = now
        let aD = Self.alpha(dCutoff, dt)
        let raw = (v - x) / dt
        dx = aD * raw + (1 - aD) * dx
        for i in 0..<2 {
            let a = Self.alpha(minCutoff + beta * abs(dx[i]), dt)
            x[i] = a * v[i] + (1 - a) * x[i]
        }
        return x
    }
}

/// Entrada de um quadro.
public struct VRRoomInput {
    public var head = SIMD3<Float>(repeating: 0)
    public var gaze = SIMD3<Float>(0, 1, 0)                // frente da cabeça (unitária)
    public var handsOn = false
    public var handState = 0                               // 0 off, 2 procurando, 3 rastreando (HandTracker.kt)
    public var handValid = [false, false]
    public var handPinch = [false, false]
    public var handClosing = [false, false]
    public var handRatio: [Float] = [1, 1]
    public var handPts: [[Float]] = [[], []]
    public var l2: Float = 0, r2: Float = 0                // gatilhos do gamepad (0..1)
    public var lx: Float = 0, ly: Float = 0, rx: Float = 0, ry: Float = 0
    public var padToPC = false                             // gamepad mandando para o PC: gatilhos não clicam
    /// Controles ESP32/celular (ControllerHub): direção já suavizada no referencial da cena, botões (bits KBT) e analógico.
    public var ctlActive = [false, false]
    public var ctlDir = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: 2)
    public var ctlButtons = [0, 0]
    public var ctlJoyY: [Float] = [0, 0]
    /// Dedos na tela como controles (`FingerAim` / `updateFingerControllers`): lado usado, direção na cena e clique.
    public var fingerUsed = [false, false]
    public var fingerDir = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: 2)
    public var fingerClick = [false, false]
    public var now: Double = 0                             // s
    public var dt: Float = 0.016
    public init() {}
}

/// Estado de cada laser para o desenho.
public struct VRLaser {
    public var ax: Float, az: Float                        // mira na superfície (arco, altura)
    public var hit = SIMD3<Float>(repeating: 0)
    public var origin = SIMD3<Float>(repeating: 0)         // de onde o laser nasce (meio da pinça ou controle)
    public var fromHand = false
    public var pressed = false
    public var hover = VRHit.none
    public var hoverIdx = -1
    public var ball = SIMD3<Float>(repeating: 0)
    public var ballOn = false
}

/// Interação da Sala VR: porte de `VrRoomActivity` (handAimPoint, updateHandsAndTriggers, updateGaze, updateDwell, pick,
/// interact, hoverMouse, updatePoke, pressKey, toolbarAction, padButton) e de `VrState.updateGeom/moveAim`.
/// Referencial da cena: x direita, y frente, z cima.
public final class VRRoomController {
    public weak var sink: VRRoomSink?
    public var screen = VRScreen()
    public let keyboard = VRKeyboardLayout()
    public private(set) var toolbarLayout = VRToolbarLayout()
    // opções (mesmos padrões do Android)
    public var handLasers = true
    public var handAim = 0                 // 0 = olho → pinça, 1 = braço (amplificado)
    public var tolPct: Float = 50
    public var clickFreezeMs: Double = 120
    public var dwell = false
    /// Botões de liga/desliga controlados pelo app (6DoF, Mãos, 2 Mãos, Leve, Câmera): acesos na barra.
    public var toggles: Set<VRToolbarLayout.Button> = []
    // estado visível
    public var kbVisible = false { didSet { if kbVisible && kbFocus < 0 { kbFocus = keyboard.defaultFocus } } }
    public var kbAz: Float = 0, kbEl: Float = 0
    public private(set) var kbGeom = VRGeom()
    public private(set) var kbRot = matrix_identity_float3x3      // colunas: direita, frente, cima do teclado
    public var screenHidden = false { didSet { toolbarLayout.screenHidden = screenHidden; toolbarLayout.layout(menuOpen: toolbarLayout.menuOpen) } }
    public var menuOpen: Bool { toolbarLayout.menuOpen }
    public var urlText: String {
        get { toolbarLayout.urlText }
        set { toolbarLayout.urlText = newValue }
    }
    public var shift = false
    public var kbFocus = -1
    public private(set) var kbFlash = -1
    public private(set) var tbFlash = -1
    public private(set) var kbHover = [-1, -1]
    public private(set) var tbHover: [VRToolbarLayout.Button?] = [nil, nil]
    public private(set) var lasers = [VRLaser(ax: -0.7, az: 0.5), VRLaser(ax: 0.7, az: 0.5)]
    public private(set) var gazeOn = false
    /// Estados da barra (`VrUi`): `editing` (digitando o endereço), `dofState` (0 desligado, 1 procurando, 2 rastreando)
    /// e `handsState` (0 desligado, 2 procurando, 3 rastreando).
    public var urlEditing = false, dofState = 0, handsState = 0
    /// `kbBarHot`: a mira está na alça do teclado.
    public var kbBarHot: Bool { lasers.contains { $0.hover == .kbBar } }
    /// `st.handsOn` do último quadro (o painel de diagnóstico das mãos só aparece com elas ligadas).
    public private(set) var handsOn = false
    public private(set) var dwellProgress: Float = 0
    /// Muda quando algo do desenho dos painéis muda (para redesenhar a textura só quando precisa).
    public var panelSignature: String {
        "\(menuOpen)\(screenHidden)\(kbVisible)\(shift)\(kbFocus)\(kbFlash)\(tbFlash)\(kbHover)\(tbHover.map { $0?.rawValue ?? -1 })\(handLasers)"
    }

    // por mão
    private var aimFilter = [VROneEuro2(minCutoff: 1.2, beta: 3, dCutoff: 1), VROneEuro2(minCutoff: 1.2, beta: 3, dCutoff: 1)]
    private var hState = [0, 0], curInit = [false, false], dragOn = [false, false]
    /// Início do relógio da mira (`t0Ns` do Android): o filtro recebe segundos desde aqui, e não desde o boot (em Float,
    /// o tempo desde o boot perde precisão: com dias de uptime o passo vira dezenas de ms e o filtro trava/pula).
    private var aimT0: Double?
    private var cur = [SIMD2<Float>](repeating: .zero, count: 2), frz = [SIMD2<Float>](repeating: .zero, count: 2)
    private var ref = [SIMD2<Float>](repeating: .zero, count: 2), off = [SIMD2<Float>](repeating: .zero, count: 2)
    private var lastMove = [0.0, 0.0]
    private var hubPrevBtn = [0, 0]
    private var gripHeld = [false, false]
    private var hubScrollNext = 0.0
    private var rayOrigin = [SIMD3<Float>](repeating: .zero, count: 2)
    private var prevPressed = [false, false]
    private enum Drag { case none, mouse, resize, move, kbMove }
    private var drag = [Drag.none, .none]
    private var dStartW: [Float] = [0, 0], dStartAx: [Float] = [0, 0], dSide: [Float] = [0, 0]
    private var dRay0 = [SIMD2<Float>](repeating: .zero, count: 2), dOrb0 = [SIMD2<Float>](repeating: .zero, count: 2)
    private var tDown = [false, false], downAt = [0.0, 0.0], downXY = [SIMD2<Float>](repeating: .zero, count: 2)
    private var tXY = [SIMD2<Float>](repeating: .zero, count: 2)
    private var mouseLaser = -1
    private var lastM = SIMD2<Float>(-1, -1)
    private var pokeDown = [false, false], pokeFront: [Float] = [1, 1]
    private var dwellKey = -1, dwellStart = 0.0, dwellFired = false, dwellHoldUntil = 0.0
    private var flashUntil = 0.0, tbFlashUntil = 0.0
    private let clickMovePx: Float = 22
    private let texW = VRScreen.texW, texH = VRScreen.texH

    public init() {}

    public func setMenu(_ open: Bool) { toolbarLayout.layout(menuOpen: open) }

    // MARK: quadro

    /// Um quadro (Choreographer.doFrame do Android, na mesma ordem).
    public func update(_ inp: VRRoomInput) {
        handsOn = inp.handsOn
        moveAim(inp)
        updateHands(inp)
        updateControllers(inp)
        updateFingers(inp)
        updateGaze(inp)
        updateGeom(inp)
        for i in 0..<2 { pick(i, inp) }
        updateDwell(inp)
        updatePoke(inp)
        for i in 0..<2 { interact(i, inp) }
        updateGeom(inp)
        hoverMouse()
        if kbFlash != -1 && inp.now > flashUntil { kbFlash = -1 }
        if tbFlash != -1 && inp.now > tbFlashUntil { tbFlash = -1 }
    }

    static func stickCurve(_ x: Float) -> Float {
        if abs(x) < 0.12 { return 0 }
        let d = (x < 0 ? -1 : 1) * (abs(x) - 0.12) / 0.88
        return d * abs(d)
    }

    /// O analógico move o laser (velocidade proporcional ao tamanho da tela).
    private func moveAim(_ inp: VRRoomInput) {
        let speed = 0.55 * screen.width
        for i in 0..<2 {
            let sx = Self.stickCurve(i == 0 ? inp.lx : inp.rx), sy = Self.stickCurve(i == 0 ? inp.ly : inp.ry)
            if sx != 0 || sy != 0 { lastMove[i] = inp.now }
            lasers[i].ax = min(max(lasers[i].ax + sx * speed * inp.dt, -7), 7)
            lasers[i].az = min(max(lasers[i].az - sy * speed * inp.dt, -3), 3.6)
        }
    }

    /// Ponto da superfície que a mão aponta: olho → meio da pinça, ou ombro → mão amplificado (handAim 1).
    func handAimPoint(_ i: Int, _ p: SIMD3<Float>, head e: SIMD3<Float>) -> SIMD2<Float>? {
        var d: SIMD3<Float>
        if handAim == 0 {
            d = p - e
        } else {
            let side: Float = i == 0 ? -1 : 1
            let sh = SIMD3(e.x + side * 0.17, e.y - 0.05, e.z - 0.27)
            let v = p - sh
            let yaw = atan2(v.x, v.y), pitch = atan2(v.z, (v.x * v.x + v.y * v.y).squareRoot())
            let nv = SIMD3(e.x, e.y + 0.45, e.z - 0.10) - sh
            let yawN = atan2(nv.x, nv.y), pitchN = atan2(nv.z, (nv.x * nv.x + nv.y * nv.y).squareRoot())
            let sc = screen.center - e
            let yawS = atan2(sc.x, sc.y), pitchS = atan2(sc.z, (sc.x * sc.x + sc.y * sc.y).squareRoot())
            let g: Float = 2.2
            let yw = yawS + g * (yaw - yawN), pt = pitchS + g * (pitch - pitchN)
            d = SIMD3(sin(yw) * cos(pt), cos(yw) * cos(pt), sin(pt))
        }
        let l = simd_length(d)
        if l < 0.05 { return nil }
        return screen.intersect(origin: e, direction: d / l)
    }

    private func updateHands(_ inp: VRRoomInput) {
        let e = inp.head
        for i in 0..<2 {
            lasers[i].fromHand = false
            lasers[i].ballOn = false
            let o = SIMD3(e.x + (i == 0 ? -0.28 : 0.28), e.y + 0.45, e.z - 0.40)
            lasers[i].origin = o; rayOrigin[i] = o
            let trig = !inp.padToPC && (i == 0 ? inp.l2 : inp.r2) > 0.5

            var has = false, pinch = false, closing = false
            var p = SIMD3<Float>(repeating: 0)
            if inp.handsOn, inp.handValid[i], inp.handPts[i].count >= 63 {
                has = true; pinch = inp.handPinch[i]; closing = inp.handClosing[i]
                let q = inp.handPts[i]
                p = SIMD3((q[12] + q[24]) * 0.5, (q[13] + q[25]) * 0.5, (q[14] + q[26]) * 0.5)
            }
            var handPressed = false
            if has && handLasers, let hit = handAimPoint(i, p, head: e) {
                aimFilter[i].minCutoff = 2.2 - 1.4 * tolPct / 100
                let t0 = aimT0 ?? inp.now; aimT0 = t0
                let aim = aimFilter[i].apply(hit, t: Float(inp.now - t0))
                let tolM = (8 + tolPct * 0.7) / texW * screen.width
                if !curInit[i] { curInit[i] = true; cur[i] = aim; off[i] = .zero; hState[i] = 0 }
                switch hState[i] {
                case 0:
                    if pinch { hState[i] = 2; dragOn[i] = false; frz[i] = cur[i]; ref[i] = aim }
                    else if closing { hState[i] = 1; frz[i] = cur[i] }
                    else { off[i] *= 0.8; cur[i] = aim + off[i] }
                case 1:
                    if pinch { hState[i] = 2; dragOn[i] = false; ref[i] = aim }
                    else if !closing { hState[i] = 0; off[i] = frz[i] - aim }
                    cur[i] = frz[i]
                default:
                    if !pinch {
                        if closing { hState[i] = 1; frz[i] = cur[i] } else { hState[i] = 0; off[i] = cur[i] - aim }
                    } else if !dragOn[i] {
                        if simd_length(aim - ref[i]) > tolM { dragOn[i] = true; ref[i] = aim }
                        cur[i] = frz[i]
                    } else {
                        cur[i] = frz[i] + (aim - ref[i])
                    }
                }
                let ns = min(max(cur[i].x, -7), 7), nz = min(max(cur[i].y, -3), 3.6)
                if abs(ns - lasers[i].ax) + abs(nz - lasers[i].az) > 0.002 { lastMove[i] = inp.now }
                lasers[i].ax = ns; lasers[i].az = nz
                lasers[i].origin = p
                rayOrigin[i] = e
                lasers[i].fromHand = true
                // bolinha = cursor: na linha olho → alvo, na distância da mão
                let bp = screen.point(s: ns, z: nz)
                let bd = bp - e, hd = simd_length(p - e)
                lasers[i].ball = e + bd / max(simd_length(bd), 1e-4) * hd
                lasers[i].ballOn = true
                handPressed = hState[i] == 2
            } else {
                hState[i] = 0; curInit[i] = false; aimFilter[i].reset(); dragOn[i] = false; off[i] = .zero
                handPressed = has && pinch
            }
            lasers[i].pressed = trig || handPressed
        }
    }

    /// Dedos na tela como os controles que não estão conectados (`VrRoomActivity.updateFingerControllers`): controle
    /// real e laser da mão têm prioridade; nasce no mesmo lugar do controle; toque curto = gatilho.
    private func updateFingers(_ inp: VRRoomInput) {
        let e = inp.head
        for i in 0..<2 {
            guard inp.fingerUsed[i], !inp.ctlActive[i], !lasers[i].fromHand else { continue }
            let o = SIMD3(e.x + (i == 0 ? -0.22 : 0.22), e.y + 0.40, e.z - 0.35)
            lasers[i].origin = o; rayOrigin[i] = o
            let d = inp.fingerDir[i]
            if let h = screen.intersect(origin: o, direction: d / max(simd_length(d), 1e-4)) {
                lasers[i].ax = min(max(h.x, -7), 7); lasers[i].az = min(max(h.y, -3), 3.6)
            }
            if inp.fingerClick[i] { lasers[i].pressed = true }
        }
    }

    /// Controles ESP32/celular como lasers (`updateHubControllers`): nascem ao lado da cabeça, gatilho/R2 clicam,
    /// grip = botão direito na janela, A/B/X/Y/Start/L3 pela tabela do gamepad, analógico rola a página.
    private func updateControllers(_ inp: VRRoomInput) {
        let e = inp.head
        for i in 0..<2 {
            guard inp.ctlActive[i] else { hubPrevBtn[i] = 0; if gripHeld[i] { gripHeld[i] = false; let m = mousePos(i); sink?.gripRight(i, pressed: false, u: m.x / texW, v: m.y / texH) }; continue }
            let o = SIMD3(e.x + (i == 0 ? -0.22 : 0.22), e.y + 0.40, e.z - 0.35)
            lasers[i].fromHand = false; lasers[i].ballOn = false
            lasers[i].origin = o; rayOrigin[i] = o
            let d = inp.ctlDir[i]
            if let h = screen.intersect(origin: o, direction: d / max(simd_length(d), 1e-4)) {
                let ns = min(max(h.x, -7), 7), nz = min(max(h.y, -3), 3.6)
                if abs(ns - lasers[i].ax) + abs(nz - lasers[i].az) > 0.002 { lastMove[i] = inp.now }
                lasers[i].ax = ns; lasers[i].az = nz
            }
            let b = inp.ctlButtons[i]
            if b & (Self.btnTrigger | Self.btnR2) != 0 { lasers[i].pressed = true }
            let gripNow = b & Self.btnGrip != 0 && lasers[i].hover == .win
            if gripNow != gripHeld[i] { gripHeld[i] = gripNow; let m = mousePos(i); sink?.gripRight(i, pressed: gripNow, u: m.x / texW, v: m.y / texH) }
            let down = b & ~hubPrevBtn[i]
            hubPrevBtn[i] = b
            if down != 0 {                                                   // mesma tabela do gamepad (padButton)
                if down & Self.btnA != 0 { padButton(.a, down: true, first: true, now: inp.now) }
                if down & Self.btnB != 0 { padButton(.b, down: true, first: true, now: inp.now) }
                if down & Self.btnX != 0 { padButton(.x, down: true, first: true, now: inp.now) }
                if down & Self.btnY != 0 { padButton(.y, down: true, first: true, now: inp.now) }
                if down & Self.btnStart != 0 { padButton(.start, down: true, first: true, now: inp.now) }
                if down & Self.btnL3 != 0 { padButton(.thumb, down: true, first: true, now: inp.now) }
            }
            if !kbVisible && inp.now >= hubScrollNext && abs(inp.ctlJoyY[i]) > 0.6 {   // analógico = rolar a página
                sink?.scroll(up: inp.ctlJoyY[i] > 0)
                hubScrollNext = inp.now + 0.16
            }
        }
    }

    // bits dos botões do KbtPacket (os mesmos de Kbt.Button / protocol.h)
    static let btnGrip = 1 << 0, btnTrigger = 1 << 1, btnA = 1 << 2, btnB = 1 << 3, btnX = 1 << 4, btnY = 1 << 5
    static let btnStart = 1 << 6, btnL3 = 1 << 7, btnR2 = 1 << 8

    private func updateGaze(_ inp: VRRoomInput) {
        gazeOn = dwell && !inp.ctlActive[1] && !(inp.handsOn && inp.handState >= 3)
        guard gazeOn else { return }
        let e = inp.head
        lasers[1].fromHand = false
        lasers[1].origin = SIMD3(e.x, e.y + 0.05, e.z - 0.12)
        rayOrigin[1] = e
        if let h = screen.intersect(origin: e, direction: inp.gaze) {
            lasers[1].ax = min(max(h.x, -7), 7); lasers[1].az = min(max(h.y, -3), 3.6)
        }
    }

    private func updateGeom(_ inp: VRRoomInput) {
        let ky = max(screen.distance - 0.8, 1.0)
        var k: SIMD3<Float>, kw: Float, pv = SIMD3<Float>(repeating: 0)
        if inp.handsOn && inp.handState >= 2 {
            k = SIMD3(inp.head.x, inp.head.y + 0.62, inp.head.z - 0.12); kw = 0.70; pv = inp.head     // ao alcance das mãos
        } else {
            k = SIMD3(screen.wx, ky, -0.85); kw = VRKeyboardLayout.meters
        }
        let d = Float.pi / 180
        let o = VRScreen.rz(-kbAz * d) * VRScreen.rx(kbEl * d)
        kbRot = o
        k = pv + o * (k - pv)
        kbGeom = VRGeom(cx: k.x, cy: k.y, cz: k.z, w: kw, h: kw * Float(VRKeyboardLayout.height / VRKeyboardLayout.width))
    }

    private func pick(_ i: Int, _ inp: VRRoomInput) {
        let o = rayOrigin[i]
        let sA = lasers[i].ax, zA = lasers[i].az
        let pt = screen.point(s: sA, z: zA)
        var kind = VRHit.none, idx = -1, t: Float = 1
        if kbVisible {
            let g = kbGeom, right = kbRot.columns.0, front = kbRot.columns.1, up = kbRot.columns.2
            let n = -front
            let d = pt - o
            let den = simd_dot(d, n)
            if abs(den) > 1e-4 {
                let tt = simd_dot(SIMD3(g.cx, g.cy, g.cz) - o, n) / den
                if tt > 0 && tt < 1 {
                    let r = o + tt * d - SIMD3(g.cx, g.cy, g.cz)
                    let u = simd_dot(r, right) / g.w + 0.5, v = 0.5 - simd_dot(r, up) / g.h
                    if (0...1).contains(u) && (0...1).contains(v) {
                        if keyboard.inBar(u: u, v: v) { kind = .kbBar } else { kind = .keyboard; idx = keyboard.keyAt(u: u, v: v) }
                        t = tt
                    }
                }
            }
        }
        if kind == .none {
            let hs = screen.handle * 0.9
            if !screenHidden {
                for c in 0..<4 where abs(sA - screen.cornerS(c)) < hs && abs(zA - screen.cornerZ(c)) < hs { kind = .corner; idx = c; break }
            }
            let tb = screen.tb
            if kind == .none && tb.contains(s: sA, z: zA) {
                kind = .toolbar
                idx = toolbarLayout.at(u: (sA - (tb.cx - tb.w / 2)) / tb.w, v: ((tb.cz + tb.h / 2) - zA) / tb.h)?.rawValue ?? -1
            }
            if kind == .none && screen.bar.contains(s: sA, z: zA) { kind = .bar }
            if kind == .none && !screenHidden && screen.win.contains(s: sA, z: zA) { kind = .win }
        }
        lasers[i].hit = (kind == .keyboard || kind == .kbBar) ? o + t * (pt - o) : screen.point(s: sA, z: zA, depth: 0.012)
        lasers[i].hover = kind
        lasers[i].hoverIdx = idx
        tbHover[i] = kind == .toolbar ? VRToolbarLayout.Button(rawValue: idx) : nil
        kbHover[i] = kind == .keyboard ? idx : -1
    }

    private func updateDwell(_ inp: VRRoomInput) {
        guard gazeOn else { dwellKey = -1; dwellProgress = 0; return }
        let kind = lasers[1].hover
        let ui = [VRHit.toolbar, .keyboard, .corner, .bar, .kbBar].contains(kind)
        let key = ui ? kind.rawValue * 1000 + lasers[1].hoverIdx : -1
        if key != dwellKey { dwellKey = key; dwellStart = inp.now; dwellFired = false }
        else if key >= 0 && !dwellFired && inp.now - dwellStart >= 1.2 { dwellFired = true; dwellHoldUntil = inp.now + 0.18 }
        dwellProgress = key >= 0 && !dwellFired ? Float(min((inp.now - dwellStart) / 1.2, 1)) : 0
        if inp.now < dwellHoldUntil { lasers[1].pressed = true }
    }

    /// Com o teclado perto das mãos: a ponta do indicador que "afunda" no plano do teclado digita a tecla.
    private func updatePoke(_ inp: VRRoomInput) {
        let g = kbGeom
        if !kbVisible || !inp.handsOn || inp.handState < 2 || g.cy - inp.head.y > 1.2 {
            pokeDown = [false, false]; pokeFront = [1, 1]; return
        }
        for i in 0..<2 {
            guard inp.handValid[i], inp.handPts[i].count >= 27 else { pokeDown[i] = false; pokeFront[i] = 1; continue }
            let q = inp.handPts[i]
            let tx = q[24], ty = q[25], tz = q[26]                 // ponta do indicador (ponto 8)
            let front = g.cy - ty
            let u = (tx - (g.cx - g.w / 2)) / g.w, v = ((g.cz + g.h / 2) - tz) / g.h
            let inside = (0...1).contains(u) && (0...1).contains(v)
            let idx = inside ? keyboard.keyAt(u: u, v: v) : -1
            if inside && idx >= 0 && front > -0.05 && front < 0.12 { kbHover[i] = idx }
            if !pokeDown[i] {
                if idx >= 0 && front < 0.015 && front > -0.06 && pokeFront[i] > 0.03 { pokeDown[i] = true; pressKey(idx, now: inp.now) }
            } else if front > 0.045 || !inside {
                pokeDown[i] = false
            }
            pokeFront[i] = front
        }
    }

    private func mousePos(_ i: Int) -> SIMD2<Float> {
        let g = screen.win
        let u = min(max((lasers[i].ax - (g.cx - g.w / 2)) / g.w, 0), 1)
        let v = min(max(((g.cz + g.h / 2) - lasers[i].az) / g.h, 0), 1)
        return SIMD2(u * (texW - 1), v * (texH - 1))
    }

    private func rayAngles(_ i: Int) -> SIMD2<Float> {
        let d = lasers[i].hit - rayOrigin[i]
        return SIMD2(atan2(d.x, d.y) * 180 / .pi, atan2(d.z, (d.x * d.x + d.y * d.y).squareRoot()) * 180 / .pi)
    }

    static func wrap180(_ a: Float) -> Float { var x = (a + 540).truncatingRemainder(dividingBy: 360); if x < 0 { x += 360 }; return x - 180 }

    private func interact(_ i: Int, _ inp: VRRoomInput) {
        let pressed = lasers[i].pressed
        let rising = pressed && !prevPressed[i], falling = !pressed && prevPressed[i]
        let kind = lasers[i].hover, idx = lasers[i].hoverIdx
        if rising {
            switch kind {
            case .keyboard: if idx >= 0 { pressKey(idx, now: inp.now) }
            case .toolbar: if let b = VRToolbarLayout.Button(rawValue: idx) { toolbarAction(b, now: inp.now) }
            case .corner:
                drag[i] = .resize; dStartW[i] = screen.width; dStartAx[i] = lasers[i].ax; dSide[i] = idx % 2 == 0 ? -1 : 1
            case .bar:
                drag[i] = .move; dRay0[i] = rayAngles(i); dOrb0[i] = SIMD2(screen.az, screen.el)
            case .kbBar:
                drag[i] = .kbMove; dRay0[i] = rayAngles(i); dOrb0[i] = SIMD2(kbAz, kbEl)
            case .win:
                if !tDown[i] {
                    if mouseLaser == -1 { mouseLaser = i }
                    drag[i] = .mouse
                    let m = mousePos(i)
                    lastM = m; tXY[i] = m; tDown[i] = true; downAt[i] = inp.now; downXY[i] = m
                    sink?.pointerDown(i, u: m.x / texW, v: m.y / texH)
                }
            case .none: break
            }
        } else if pressed {
            switch drag[i] {
            case .resize:
                screen.width = min(max(dStartW[i] + 2 * dSide[i] * (lasers[i].ax - dStartAx[i]), 1.2), 7.5)
            case .move:
                let r = rayAngles(i)
                screen.az = Self.wrap180(dOrb0[i].x + Self.wrap180(r.x - dRay0[i].x))
                screen.el = min(max(dOrb0[i].y + (r.y - dRay0[i].y), -60), 60)
            case .kbMove:
                let r = rayAngles(i)
                kbAz = min(max(dOrb0[i].x + Self.wrap180(r.x - dRay0[i].x), -80), 80)
                kbEl = min(max(dOrb0[i].y + (r.y - dRay0[i].y), -45), 45)
                updateGeom(inp)
            case .mouse:
                let m = mousePos(i)
                let freeze = clickFreezeMs / 1000
                if inp.now - downAt[i] < freeze, simd_length(m - downXY[i]) > clickMovePx { downAt[i] = 0 }
                if inp.now - downAt[i] >= freeze && m != tXY[i] {
                    lastM = m; tXY[i] = m
                    sink?.pointerMove(i, u: m.x / texW, v: m.y / texH)
                }
            case .none: break
            }
        }
        if falling {
            if drag[i] == .mouse && tDown[i] {
                sink?.pointerUp(i, u: tXY[i].x / texW, v: tXY[i].y / texH)
                tDown[i] = false
                mouseLaser = tDown[1 - i] ? 1 - i : -1
            }
            drag[i] = .none
        }
        prevPressed[i] = pressed
    }

    private func hoverMouse() {
        if mouseLaser != -1 && !tDown[mouseLaser] { mouseLaser = -1 }
        if mouseLaser != -1 { return }
        var cl = -1
        for i in 0..<2 where lasers[i].hover == .win && (cl == -1 || lastMove[i] > lastMove[cl]) { cl = i }
        if cl == -1 { return }
        let m = mousePos(cl)
        if m != lastM { lastM = m; sink?.hover(u: m.x / texW, v: m.y / texH) }
    }

    /// Solta os toques ativos (tela escondida, fim da sessão).
    public func releaseTouches() {
        for k in 0..<2 where tDown[k] { sink?.pointerUp(k, u: tXY[k].x / texW, v: tXY[k].y / texH); tDown[k] = false }
        mouseLaser = -1
    }

    // MARK: teclado e barra

    public func pressKey(_ idx: Int, now: Double) {
        guard idx >= 0, idx < keyboard.keys.count else { return }
        let k = keyboard.keys[idx]
        kbFlash = idx; flashUntil = now + 0.13
        switch k.kind {
        case .char: sink?.typeText(shift ? k.upper : k.lower); shift = false
        case .space: sink?.typeText(" ")
        case .dotCom: sink?.typeText(".com")
        case .backspace: sink?.virtualKey(0x08)
        case .enter: sink?.virtualKey(0x0D)
        case .shift: shift.toggle()
        case .close: kbVisible = false
        case .fn: sink?.virtualKey(k.vk)
        }
    }

    public func toolbarAction(_ b: VRToolbarLayout.Button, now: Double) {
        tbFlash = b.rawValue; tbFlashUntil = now + 0.13
        switch b {
        case .keyboard: kbVisible.toggle()
        case .menu: setMenu(!menuOpen)
        case .hide:
            screenHidden.toggle()
            if screenHidden { releaseTouches() }
        case .curve: screen.curved.toggle()
        case .laser: handLasers.toggle(); sink?.toolbar(b)
        case .tvHome: screenHidden = false; sink?.toolbar(b)
        default: sink?.toolbar(b)
        }
    }

    // MARK: gamepad (tabela única do Android: padButton)

    public enum PadButton { case a, b, x, y, start, select, l1, r1, thumb }
    /// Botões que o app trata sem o teclado aberto.
    public var onPadAction: ((PadButton) -> Void)?

    public func padButton(_ b: PadButton, down: Bool, first: Bool, now: Double) {
        let kb = kbVisible
        switch b {
        case .a: if first && kb { if kbFocus >= 0 { pressKey(kbFocus, now: now) } else { sink?.virtualKey(0x0D) } }
        case .x: if kb { if down { sink?.virtualKey(0x08) } } else if first { onPadAction?(.x) }
        case .y: if first { if kb { sink?.typeText(" ") } else { onPadAction?(.y) } }
        case .b: if first { if kb { kbVisible = false } else { onPadAction?(.b) } }
        case .start: if first { if kb { sink?.virtualKey(0x0D) } else { onPadAction?(.start) } }
        case .select: if first { if kb { kbVisible = false } else { onPadAction?(.select) } }
        case .l1: if down { sink?.scroll(up: true) }
        case .r1: if down { sink?.scroll(up: false) }
        case .thumb: if first { toolbarAction(.keyboard, now: now) }
        }
    }

    /// D-pad: com o teclado aberto navega nas teclas; fechado, muda tamanho (cima/baixo) e distância (lados) da tela.
    public func dpad(dx: Float, dy: Float, dt: Float, step: Bool) {
        if kbVisible {
            if step && (dx != 0 || dy != 0) { kbFocus = keyboard.navigate(from: kbFocus, dx: Int(dx), dy: Int(dy)) }
        } else {
            if dy != 0 { screen.width = min(max(screen.width - dy * 1.5 * dt, 1.2), 7.5) }
            if dx != 0 { screen.distance = min(max(screen.distance + dx * 1.5 * dt, 1.5), 4.5) }
        }
    }
}
