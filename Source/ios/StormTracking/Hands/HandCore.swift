import Foundation
import StormCore
import simd

// Núcleo do rastreamento das mãos, independente de plataforma e do MediaPipe (testável no CI).
// Port 1:1 de Source/android/.../vrroom/HandTracker.kt (OneEuro, process), HandPrior.kt, VrRenderer.updateHands e da
// parte de mãos de PcLink.handLoop. Mesmas constantes e mesma ordem de operações, em Float como no original.
// Referencial da CENA: x direita, y frente, z cima, em metros (VrState.kt:38).

/// Filtro One Euro (HandTracker.kt:36-70): tira o tremor parado e quase não atrasa em movimento.
public struct OneEuro {
    public let n: Int
    public var minCutoff: Float
    public let beta: Float
    public let dCutoff: Float
    private var xPrev: [Float]
    private var dxPrev: [Float]
    private var tPrev: Float = 0
    private var started = false

    public init(n: Int, minCutoff: Float, beta: Float, dCutoff: Float) {
        self.n = n; self.minCutoff = minCutoff; self.beta = beta; self.dCutoff = dCutoff
        xPrev = [Float](repeating: 0, count: n); dxPrev = [Float](repeating: 0, count: n)
    }

    public mutating func reset() { started = false }

    static func alpha(_ cutoff: Float, _ dt: Float) -> Float {
        let tau = 1 / (2 * Float.pi * cutoff)
        return 1 / (1 + tau / dt)
    }

    public mutating func apply(_ x: inout [Float], t: Float) {
        if !started {
            for i in 0..<n { xPrev[i] = x[i]; dxPrev[i] = 0 }
            tPrev = t
            started = true
            return
        }
        let dt = max(t - tPrev, 1e-3)
        tPrev = t
        let aD = Self.alpha(dCutoff, dt)
        for i in 0..<n {
            let dx = (x[i] - xPrev[i]) / dt
            let dxh = aD * dx + (1 - aD) * dxPrev[i]
            dxPrev[i] = dxh
            let a = Self.alpha(minCutoff + beta * abs(dxh), dt)
            let xh = a * x[i] + (1 - a) * xPrev[i]
            xPrev[i] = xh
            x[i] = xh
        }
    }
}

/// Modelo anatômico leve (HandPrior.kt): aprende o comprimento dos ossos com a mão aberta e bem vista, depois mantém
/// esse comprimento e limita a dobra das articulações (105°, polegar 85°). Não inventa pose; altera os pontos no lugar.
public struct HandPrior {
    static let chains: [[Int]] = [[0, 1, 2, 3, 4], [0, 5, 6, 7, 8], [0, 9, 10, 11, 12], [0, 13, 14, 15, 16], [0, 17, 18, 19, 20]]
    public private(set) var len = [[Float]](repeating: [0, 0, 0, 0], count: 5)
    public private(set) var learned = 0
    private var d0: (Float, Float, Float) = (0, 0, 0)
    private var d1: (Float, Float, Float) = (0, 0, 0)

    public init() {}

    public mutating func reset() { learned = 0; len = [[Float]](repeating: [0, 0, 0, 0], count: 5) }

    static func dist(_ p: [Float], _ a: Int, _ b: Int) -> Float {
        let x = p[a * 3] - p[b * 3], y = p[a * 3 + 1] - p[b * 3 + 1], z = p[a * 3 + 2] - p[b * 3 + 2]
        return (x * x + y * y + z * z).squareRoot()
    }

    public mutating func enforce(_ p: inout [Float], reliable: Bool) {
        if reliable {
            for c in 0..<5 {
                for k in 0..<4 {
                    let l = Self.dist(p, Self.chains[c][k], Self.chains[c][k + 1])
                    if l < 0.005 || l > 0.15 { continue }
                    len[c][k] = len[c][k] == 0 ? l : len[c][k] + (l - len[c][k]) * 0.05
                }
            }
            if learned < 1000 { learned += 1 }
        }
        if learned < 8 { return }
        for c in 0..<5 {
            let maxA: Float = c == 0 ? 85 : 105
            var prevDirOk = false
            for k in 0..<4 {
                let a = Self.chains[c][k], b = Self.chains[c][k + 1]
                let l = len[c][k]
                if l <= 0 { prevDirOk = false; continue }
                var dx = p[b * 3] - p[a * 3], dy = p[b * 3 + 1] - p[a * 3 + 1], dz = p[b * 3 + 2] - p[a * 3 + 2]
                var n = (dx * dx + dy * dy + dz * dz).squareRoot()
                if n < 1e-5 { dx = d1.0; dy = d1.1; dz = d1.2; n = 1 }
                dx /= n; dy /= n; dz /= n
                if prevDirOk && k >= 2 {
                    let cs = min(max(d0.0 * dx + d0.1 * dy + d0.2 * dz, -1), 1)
                    let ang = Float(Double(acos(cs)) * 180 / .pi)
                    if ang > maxA {
                        var px = dx - d0.0 * cs, py = dy - d0.1 * cs, pz = dz - d0.2 * cs
                        let pn = (px * px + py * py + pz * pz).squareRoot()
                        if pn > 1e-5 {
                            px /= pn; py /= pn; pz /= pn
                            let ma = Float(Double(maxA) * .pi / 180), co = cos(ma), si = sin(ma)
                            dx = d0.0 * co + px * si; dy = d0.1 * co + py * si; dz = d0.2 * co + pz * si
                        }
                    }
                }
                p[b * 3] = p[a * 3] + dx * l; p[b * 3 + 1] = p[a * 3 + 1] + dy * l; p[b * 3 + 2] = p[a * 3 + 2] + dz * l
                d0 = (dx, dy, dz); d1 = (dx, dy, dz)
                prevDirOk = true
            }
        }
    }
}

/// Uma mão como o MediaPipe devolve (já em Swift puro): 21 pontos normalizados na imagem (x, y em 0..1; z relativo),
/// 21 pontos "world" em metros, rótulo ("Left"/"Right") e confiança.
public struct HandLandmarks: Equatable {
    public var image: [SIMD3<Float>]
    public var world: [SIMD3<Float>]
    public var label: String
    public var score: Float

    public init(image: [SIMD3<Float>], world: [SIMD3<Float>], label: String, score: Float) {
        self.image = image; self.world = world; self.label = label; self.score = score
    }
}

/// Intrínsecos (pixels) e a transformação para a imagem girada "em pé" e reduzida (HandTracker.process 658-669).
public struct HandCameraModel: Equatable {
    public var fx: Float, fy: Float, cx: Float, cy: Float

    public init(fx: Float, fy: Float, cx: Float, cy: Float) { self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy }

    /// `rot` = rotação horária (0/90/180/270) aplicada à imagem; `w`, `h` = tamanho da imagem ANTES da rotação.
    public func rotated(_ rot: Int, w: Float, h: Float) -> HandCameraModel {
        switch rot {
        case 90: return HandCameraModel(fx: fy, fy: fx, cx: h - cy, cy: cx)
        case 180: return HandCameraModel(fx: fx, fy: fy, cx: w - cx, cy: h - cy)
        case 270: return HandCameraModel(fx: fy, fy: fx, cx: cy, cy: w - cx)
        default: return self
        }
    }

    public func scaled(_ s: Float) -> HandCameraModel { HandCameraModel(fx: fx * s, fy: fy * s, cx: cx * s, cy: cy * s) }
}

/// Pose olho → cena no instante do quadro (matriz 3×3 + translação). O "olho" é a câmera da imagem girada em pé, em
/// eixos OpenGL (x direita, y cima, −z frente), como `Job.pose` do Android.
public struct ScenePose: Equatable {
    public var rotation: Mat3
    public var translation: Vec3

    public init(rotation: Mat3, translation: Vec3) { self.rotation = rotation; self.translation = translation }
    public static let identity = ScenePose(rotation: Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1]), translation: .zero)

    @inline(__always) func apply(_ x: Float, _ y: Float, _ z: Float) -> (Float, Float, Float) {
        let r = rotation, t = translation
        let ex = Double(x), ey = Double(y), ez = Double(z)
        return (Float(r[0, 0] * ex + r[0, 1] * ey + r[0, 2] * ez + t.x),
                Float(r[1, 0] * ex + r[1, 1] * ey + r[1, 2] * ez + t.y),
                Float(r[2, 0] * ex + r[2, 1] * ey + r[2, 2] * ez + t.z))
    }
}

/// Geometria de um quadro processado: tamanho da imagem enviada ao MediaPipe e intrínsecos dela.
public struct HandFrameGeometry: Equatable {
    public var width: Int
    public var height: Int
    public var camera: HandCameraModel
    /// Fator do limiar de "mão minúscula" (Android: 1 na resolução cheia, 0,5 na meia).
    public var ghostScale: Float

    public init(width: Int, height: Int, camera: HandCameraModel, ghostScale: Float) {
        self.width = width; self.height = height; self.camera = camera; self.ghostScale = ghostScale
    }
}

/// Resultado publicado (HandsFrame do Android). Pontos na cena (m): 21 × (x, y, z) por mão; [0] = esquerda, [1] = direita.
public struct HandsFrame {
    public var valid: [Bool]
    public var pts: [[Float]]
    public var vel: [[Float]]
    public var pinch: [Bool]
    public var ratio: [Float]
    public var closing: [Bool]
    /// Atraso entre a entrega do quadro e a publicação (s): conversão + detecção + fila. Android `latNs`.
    public var latency: Double
    /// Instante da publicação (s, `systemUptime`). Android `arrivalNs`.
    public var arrival: Double
    /// Mãos aceitas neste quadro (pontos 2D e números), só para o diagnóstico.
    public var overlay: [HandOverlay]
    /// Mudanças deste quadro (mão apareceu/perdida, pinça, rótulo), para o registro.
    public var events: [String] = []
}

/// Diagnóstico de uma mão aceita num quadro.
public struct HandOverlay: Equatable {
    public var slot: Int                    // 0 = esquerda, 1 = direita (já corrigido)
    public var points: [SIMD2<Float>]       // imagem em pé, 0..1
    public var label: String                // rótulo cru do MediaPipe ("Left"/"Right")
    public var score: Float                 // confiança do rótulo
    public var depth: Float                 // distância estimada pela escala (m)
    public var ratio: Float                 // razão da pinça deste quadro (antes do filtro)
}

/// Constantes do original (HandTracker.kt companion e process).
public enum HandConstants {
    public static let pinchOn: Float = 0.40
    public static let pinchRelMin: Float = 0.46
    public static let pinchRelMax: Float = 0.58
    public static let depthMin: Float = 0.10
    public static let depthMax: Float = 1.4
    public static let newHandMaxDepth: Float = 0.80
    public static let continuityRadius: Float = 0.25
    public static let scalePairs: [(Int, Int)] = [(0, 5), (0, 9), (0, 13), (0, 17), (5, 9), (9, 13), (13, 17)]
}

/// Estimativa 3D, filtros, lateralidade e pinça de cada quadro (HandTracker.process 680-876).
public struct HandProcessor {
    struct Det {
        var pts: [Float]
        var wristU: Float
        var ratio: Float
        var label: String
        var score: Float
        var x0: Float, y0: Float, x1: Float, y1: Float
        var depth: Float
        var image: [SIMD2<Float>]
        var cx: Float { (x0 + x1) * 0.5 }
        var cy: Float { (y0 + y1) * 0.5 }
    }

    private var filters = [OneEuro](repeating: OneEuro(n: 63, minCutoff: 2.2, beta: 28, dCutoff: 1.0), count: 2)
    private var priors = [HandPrior(), HandPrior()]
    public private(set) var active = [false, false]
    private var pinchState = [false, false]
    public private(set) var prevPts = [[Float]](repeating: [Float](repeating: 0, count: 63), count: 2)
    private var prevT: [Float] = [0, 0]
    private var vel = [[Float]](repeating: [0, 0, 0], count: 2)
    private var ratioOut: [Float] = [1, 1]
    private var lastSeen = 0.0
    private var closingS = [false, false]
    private var rvF: [Float] = [0, 0]
    private var offCount = [0, 0]
    private var pinchMin: [Float] = [0, 0]
    private var conf = [0, 0]
    /// ≥ 0: o rótulo do MediaPipe vem invertido (imagem não espelhada). Começa em 3, como no Android.
    public private(set) var swapVotes = 3

    public init() {}

    /// Esquece as mãos (troca de 1/2 mãos ou de delegate: `rebuild` do Android).
    public mutating func resetHands() {
        for h in 0..<2 { filters[h].reset(); active[h] = false; conf[h] = 0; pinchState[h] = false }
    }

    // MARK: geometria (funções puras, testadas)

    /// Profundidade da mão (m) pela escala: tamanho em metros (world) ÷ tamanho em pixels × focal (HandTracker 694-707).
    /// nil quando a mão é pequena demais para medir.
    public static func depth(_ hand: HandLandmarks, width: Int, height: Int, camera: HandCameraModel, handScale: Float) -> Float? {
        let ow = Float(width), oh = Float(height)
        var sumW: Float = 0, sumP: Float = 0
        for (a, b) in HandConstants.scalePairs {
            let dwx = hand.world[a].x - hand.world[b].x, dwy = hand.world[a].y - hand.world[b].y
            let dpx = (hand.image[a].x - hand.image[b].x) * ow, dpy = (hand.image[a].y - hand.image[b].y) * oh
            sumW += (dwx * dwx + dwy * dwy).squareRoot()
            sumP += (dpx * dpx + dpy * dpy).squareRoot()
        }
        if sumP < 4 || sumW < 1e-4 { return nil }
        return min(max(((camera.fx + camera.fy) * 0.5) * (sumW / sumP) * handScale, HandConstants.depthMin), HandConstants.depthMax)
    }

    /// Retroprojeção de um ponto (HandTracker 718-729): pixel + profundidade → olho OpenGL → cena.
    public static func backProject(u: Float, v: Float, z: Float, camera c: HandCameraModel, pose: ScenePose) -> (Float, Float, Float) {
        let xc = (u - c.cx) / c.fx * z
        let yc = (v - c.cy) / c.fy * z
        return pose.apply(xc, -yc, -z)          // câmera (x dir, y baixo, z frente) → olho GL (x dir, y cima, −z frente)
    }

    /// Razão da pinça (HandTracker 731-742): média da razão 3D (world) e 2D (pixels, maior entre comprimento e largura
    /// da palma). nil = detecção minúscula (provável fantasma).
    public static func pinchRatio(_ hand: HandLandmarks, width: Int, height: Int, ghostScale: Float) -> Float? {
        func d3(_ a: Int, _ b: Int) -> Float { simd_length(hand.world[a] - hand.world[b]) }
        let ow = Float(width), oh = Float(height)
        func d2(_ a: Int, _ b: Int) -> Float {
            let ddx = (hand.image[a].x - hand.image[b].x) * ow, ddy = (hand.image[a].y - hand.image[b].y) * oh
            return (ddx * ddx + ddy * ddy).squareRoot()
        }
        let size = max(d3(0, 9), 1e-4)
        let r3 = d3(4, 8) / size
        let size2 = max(max(d2(0, 9), d2(5, 17)), 1e-3)
        if d2(0, 9) < 12 * ghostScale { return nil }
        let r2 = d2(4, 8) / size2
        return 0.5 * (r2 + r3)
    }

    static func iou(_ a: Det, _ b: Det) -> Float {
        let ix = max(min(a.x1, b.x1) - max(a.x0, b.x0), 0), iy = max(min(a.y1, b.y1) - max(a.y0, b.y0), 0)
        let inter = ix * iy
        let ua = (a.x1 - a.x0) * (a.y1 - a.y0) + (b.x1 - b.x0) * (b.y1 - b.y0) - inter
        return ua <= 1e-6 ? 0 : inter / ua
    }

    static func overlapMin(_ a: Det, _ b: Det) -> Float {
        let ix = max(min(a.x1, b.x1) - max(a.x0, b.x0), 0), iy = max(min(a.y1, b.y1) - max(a.y0, b.y0), 0)
        let m = min((a.x1 - a.x0) * (a.y1 - a.y0), (b.x1 - b.x0) * (b.y1 - b.y0))
        return m <= 1e-6 ? 0 : ix * iy / m
    }

    func contSlot(_ d: Det) -> Int {
        var best = -1
        var bd = HandConstants.continuityRadius
        for h in 0..<2 where active[h] {
            let dx = d.pts[0] - prevPts[h][0], dy = d.pts[1] - prevPts[h][1], dz = d.pts[2] - prevPts[h][2]
            let dd = (dx * dx + dy * dy + dz * dz).squareRoot()
            if dd < bd { bd = dd; best = h }
        }
        return best
    }

    func labelSlot(_ d: Det) -> Int {
        if d.label.isEmpty { return -1 }
        let labelRight = d.label == "Right"
        let realRight = swapVotes >= 0 ? !labelRight : labelRight
        return realRight ? 1 : 0
    }

    // MARK: quadro

    /// Processa as mãos de um quadro. `now` = instante da publicação (s, monotônico); `t0` = início do rastreador
    /// (o tempo dos filtros é relativo a ele, como `startNs`); `submitted` = instante em que o quadro foi entregue.
    public mutating func process(_ hands: [HandLandmarks], geometry g: HandFrameGeometry, pose: ScenePose, handScale: Float,
                                 wantHands: Int, now: Double, t0: Double, submitted: Double) -> HandsFrame {
        let tSec = Float(now - t0)
        let c = g.camera
        var raw: [Det] = []
        for hand in hands {
            guard hand.image.count >= 21, hand.world.count >= 21 else { continue }
            guard let zc = Self.depth(hand, width: g.width, height: g.height, camera: c, handScale: handScale) else { continue }
            var out = [Float](repeating: 0, count: 63)
            var bx0: Float = 1, by0: Float = 1, bx1: Float = 0, by1: Float = 0
            for i in 0..<21 {
                let nx = hand.image[i].x, ny = hand.image[i].y
                if nx < bx0 { bx0 = nx }
                if ny < by0 { by0 = ny }
                if nx > bx1 { bx1 = nx }
                if ny > by1 { by1 = ny }
                let zi = max(zc + hand.world[i].z, 0.05)
                let p = Self.backProject(u: nx * Float(g.width), v: ny * Float(g.height), z: zi, camera: c, pose: pose)
                out[i * 3] = p.0; out[i * 3 + 1] = p.1; out[i * 3 + 2] = p.2
            }
            guard let ratio = Self.pinchRatio(hand, width: g.width, height: g.height, ghostScale: g.ghostScale) else { continue }
            raw.append(Det(pts: out, wristU: hand.image[0].x, ratio: ratio, label: hand.label, score: hand.score,
                           x0: bx0, y0: by0, x1: bx1, y1: by1, depth: zc,
                           image: hand.image.map { SIMD2($0.x, $0.y) }))
        }

        // duplicatas (a mesma mão duas vezes): sobreposição alta ou centros muito próximos
        var dets: [Det] = []
        for d in raw.sorted(by: { $0.score > $1.score }) {
            var dup = false
            for e in dets {
                let cd = abs(d.cx - e.cx) + abs(d.cy - e.cy)
                if Self.iou(d, e) > 0.30 || Self.overlapMin(d, e) > 0.5 || cd < 0.08 { dup = true; break }
            }
            if !dup && dets.count < wantHands { dets.append(d) }
        }
        // mão NOVA além de 0,8 m não é a do usuário (uma já seguida pode ir mais longe)
        dets.removeAll { $0.depth > HandConstants.newHandMaxDepth && contSlot($0) < 0 }

        // identidade esquerda/direita: continuidade > rótulo (corrigido) > posição na imagem
        let swapBefore = swapVotes >= 0                 // antes da votação abaixo (para registrar a mudança)
        var slot = [Int](repeating: -1, count: dets.count)
        if dets.count == 2 {
            let a = dets[0], b = dets[1]
            let ca = contSlot(a), cb = contSlot(b)
            var sa: Int, sb: Int
            if ca >= 0 && cb >= 0 && ca != cb { sa = ca; sb = cb }
            else if ca >= 0 && cb < 0 { sa = ca; sb = 1 - ca }
            else if cb >= 0 && ca < 0 { sb = cb; sa = 1 - cb }
            else { sa = a.wristU <= b.wristU ? 0 : 1; sb = 1 - sa }
            slot[0] = sa; slot[1] = sb
            if abs(a.wristU - b.wristU) > 0.2 {
                let leftDet = a.wristU <= b.wristU ? a : b
                if !leftDet.label.isEmpty {
                    swapVotes = min(max(swapVotes + (leftDet.label == "Right" ? 1 : -1), -20), 20)
                }
            }
        } else if dets.count == 1 {
            let d = dets[0]
            let cs = contSlot(d)
            if cs >= 0 { slot[0] = cs } else {
                let ls = labelSlot(d)
                slot[0] = ls >= 0 ? ls : (d.wristU < 0.5 ? 0 : 1)
            }
        }

        var seen = [false, false]
        var overlay: [HandOverlay] = []
        var events: [String] = []
        let wasValid = (0..<2).map { active[$0] && conf[$0] >= 2 }
        let wasPinch = (0..<2).map { wasValid[$0] && pinchState[$0] }        // pinça "publicada" (mão válida)
        for i in dets.indices {
            let h = slot[i]
            if h < 0 { continue }
            seen[h] = true
            var d = dets[i]
            overlay.append(HandOverlay(slot: h, points: d.image, label: d.label, score: d.score, depth: d.depth, ratio: d.ratio))
            if !active[h] {
                filters[h].reset(); pinchState[h] = false; vel[h] = [0, 0, 0]
                ratioOut[h] = 1; closingS[h] = false; rvF[h] = 0
                conf[h] = 0; offCount[h] = 0
            }
            if conf[h] < 10 { conf[h] += 1 }
            let dtH = max(tSec - prevT[h], 1e-3)
            priors[h].enforce(&d.pts, reliable: d.score > 0.6 && d.ratio > 0.55)
            filters[h].apply(&d.pts, t: tSec)
            if active[h] {
                for k in 0..<3 {
                    let nv = (d.pts[k] - prevPts[h][k]) / dtH
                    vel[h][k] = min(max(0.5 * vel[h][k] + 0.5 * nv, -3), 3)
                }
            }
            prevPts[h] = d.pts
            prevT[h] = tSec

            let oldR = ratioOut[h]
            ratioOut[h] = 0.7 * d.ratio + 0.3 * oldR
            if active[h] { rvF[h] = 0.5 * rvF[h] + 0.5 * ((ratioOut[h] - oldR) / dtH) }
            let rr = ratioOut[h]
            if pinchState[h] {
                if rr < pinchMin[h] { pinchMin[h] = rr }
                let thr = min(max(pinchMin[h] + 0.15, HandConstants.pinchRelMin), HandConstants.pinchRelMax)
                if rr > thr {
                    offCount[h] += 1
                    let need = rvF[h] > 0.4 ? 1 : 2      // abrindo de propósito: solta no 1º quadro
                    if offCount[h] >= need { pinchState[h] = false }
                } else {
                    offCount[h] = 0
                }
            } else {
                offCount[h] = 0
                if rr < HandConstants.pinchOn { pinchState[h] = true; pinchMin[h] = rr }
            }
            if !closingS[h] {
                if ratioOut[h] < 0.95 && rvF[h] < -0.9 { closingS[h] = true }
            } else if ratioOut[h] > 0.9 || rvF[h] > 0.8 {
                closingS[h] = false
            }
            active[h] = true
        }

        if seen[0] || seen[1] { lastSeen = now }
        for h in 0..<2 {
            // mão fechada some do detector por instantes: segura a pose um pouco mais
            let hold = (pinchState[h] || ratioOut[h] < 0.55) ? 0.450 : 0.200
            if !seen[h] && active[h] && now - lastSeen > hold {
                active[h] = false; conf[h] = 0; pinchState[h] = false; closingS[h] = false
                vel[h] = [0, 0, 0]; ratioOut[h] = 1
            }
        }

        let valid = (0..<2).map { active[$0] && conf[$0] >= 2 }
        let names = ["esquerda", "direita"]
        for h in 0..<2 {
            if valid[h] != wasValid[h] { events.append("mão \(names[h]) \(valid[h] ? "apareceu" : "perdida")") }
            if valid[h] && pinchState[h] != wasPinch[h] {           // só a pinça publicada (como `pinch` do HandsFrame)
                events.append("mão \(names[h]): pinça \(pinchState[h] ? "LIGOU" : "soltou") (razão " + String(format: "%.2f", ratioOut[h]) + ")")
            }
        }
        if (swapVotes >= 0) != swapBefore {
            events.append("rótulo do MediaPipe agora considerado \(swapVotes >= 0 ? "invertido" : "direto") (votos \(swapVotes))")
        }
        return HandsFrame(valid: valid, pts: prevPts, vel: vel,
                          pinch: (0..<2).map { valid[$0] && pinchState[$0] }, ratio: ratioOut,
                          closing: (0..<2).map { valid[$0] && closingS[$0] },
                          latency: min(max(now - submitted, 0), 0.4), arrival: now, overlay: overlay, events: events)
    }
}

/// Mãos prontas para uso (render/envio) num instante: previsão pela velocidade + suavização (VrRenderer.updateHands).
public struct HandsOutput: Equatable {
    public var valid: [Bool] = [false, false]
    public var pinch: [Bool] = [false, false]
    public var ratio: [Float] = [1, 1]
    public var closing: [Bool] = [false, false]
    public var pts = [[Float]](repeating: [Float](repeating: 0, count: 63), count: 2)
    public init() {}
}

/// `VrRenderer.updateHands` (534-569): prevê o atraso (processamento + câmera) e suaviza a cada chamada.
public struct HandRenderPredictor {
    /// A mão é descartada depois disto sem quadro novo (300 ms).
    public static let maxAge = 0.300
    private var render = [[Float]](repeating: [Float](repeating: 0, count: 63), count: 2)
    private var started = [false, false]
    private var last = 0.0
    public private(set) var output = HandsOutput()

    public init() {}

    /// `cameraLatency` = atraso da câmera medido (s; Android `arLatNs`, 0 no modo câmera).
    public mutating func update(_ f: HandsFrame?, now: Double, cameraLatency: Double) -> HandsOutput {
        let dt = last == 0 ? 0.016 : min(max(now - last, 0.001), 0.1)
        last = now
        let a = Float(1 - exp(-dt * 38))
        var o = HandsOutput()
        for h in 0..<2 {
            guard let f = f, f.valid[h], now - f.arrival < Self.maxAge else { started[h] = false; continue }
            o.valid[h] = true
            o.pinch[h] = f.pinch[h]
            o.ratio[h] = f.ratio[h]
            o.closing[h] = f.closing[h]
            let age = Float(min(max(((now - f.arrival) + f.latency + cameraLatency) * 0.8, 0), 0.14))
            for i in 0..<21 {
                for c in 0..<3 {
                    let k = i * 3 + c
                    let t = f.pts[h][k] + f.vel[h][c] * age
                    if !started[h] { render[h][k] = t } else { render[h][k] += (t - render[h][k]) * a }
                }
            }
            o.pts[h] = render[h]
            started[h] = true
        }
        output = o
        return o
    }
}

/// Monta o lado de cada mão do pacote KBH1 (PcLink.handLoop 126-175): relativo à cabeça e alinhado só ao giro dela
/// (x direita, y cima, z para trás).
public struct HandPacketBuilder {
    private var fx: Float = 0
    private var fy: Float = 1
    // Só iOS (divergência aprovada em 2026-12-08): clique firme no SteamVR. Por mão: última direção, direção congelada,
    // até quando vale o congelamento, pinça enviada e desde quando a pinça crua está solta.
    private var lastAim: [KbtVec3?] = [nil, nil]
    private var frozenAim: [KbtVec3?] = [nil, nil]
    private var freezeUntil = [0.0, 0.0]
    private var pinchOut = [false, false]
    private var releaseSince: [Double?] = [nil, nil]
    private var closingSince: [Double?] = [nil, nil]
    /// "Fechando" só desliga com a mão bem aberta; sem limite, dedos meio fechados congelavam a mira para sempre.
    public static let closingFreezeMax = 0.3
    /// Pinça que some por menos que isto (uma falha de detecção) não solta o gatilho: evita clique duplo.
    public static let releaseDebounce = 0.05

    public init() {}

    /// `gaze` = para onde a cabeça aponta na cena; `head` = posição da cabeça na cena.
    /// `now` (s) e `clickFreeze` (s) ligam o clique firme: a direção fica parada enquanto os dedos fecham e por
    /// `clickFreeze` depois de a pinça apertar ou soltar (como "Estabilizar o clique" da Sala). `clickFreeze` 0 = original.
    public mutating func build(_ o: HandsOutput, gaze: Vec3, head: Vec3, sendPos: Bool = true, sendPinch: Bool = true,
                               now: Double = 0, clickFreeze: Double = 0)
        -> (flags: UInt16, left: KbtHandSide, right: KbtHandSide) {
        let gx = Float(gaze.x), gy = Float(gaze.y)
        let gn = (gx * gx + gy * gy).squareRoot()
        if gn > 0.25 { fx = gx / gn; fy = gy / gn }
        let rx = fy, ry = -fx                       // direita = frente girada −90°
        let hx = Float(head.x), hy = Float(head.y), hz = Float(head.z)
        var fl: UInt16 = 0
        if sendPos { fl |= Kbt.HandFlag.pos }
        if sendPinch { fl |= Kbt.HandFlag.pinch }
        var sides: [KbtHandSide] = []
        for i in 0..<2 {
            guard o.valid[i] else {
                frozenAim[i] = nil; lastAim[i] = nil; pinchOut[i] = false; releaseSince[i] = nil; closingSince[i] = nil
                sides.append(KbtHandSide(ratio: o.ratio[i])); continue
            }
            let firm = clickFreeze > 0
            var pinchNow = o.pinch[i]
            if firm {                                        // solta só depois de `releaseDebounce` sem pinça
                if pinchNow { releaseSince[i] = nil }
                else if pinchOut[i] {
                    let since = releaseSince[i] ?? now
                    releaseSince[i] = since
                    if now - since < Self.releaseDebounce { pinchNow = true }
                }
            }
            let edge = pinchNow != pinchOut[i]
            pinchOut[i] = pinchNow
            var sf = Kbt.HandSideFlag.tracked
            if pinchNow { sf |= Kbt.HandSideFlag.pinch }
            let p = o.pts[i]
            // centro da palma: pulso (0) e bases do indicador, médio, anelar e mindinho (5, 9, 13, 17)
            let cx = (p[0] + p[15] + p[27] + p[39] + p[51]) / 5
            let cy = (p[1] + p[16] + p[28] + p[40] + p[52]) / 5
            let cz = (p[2] + p[17] + p[29] + p[41] + p[53]) / 5
            let dx = cx - hx, dy = cy - hy, dz = cz - hz
            let pos = KbtVec3(dx * rx + dy * ry, dz, -(dx * fx + dy * fy))
            // Divergência aprovada pelo usuário (2026-12-08): a direção é a linha cabeça → ponto da pinça (meio entre as
            // pontas do polegar e do indicador, 4 e 8), como o laser das mãos na Sala (`handAimPoint`, handAim = 0). No
            // original é pulso → base do dedo médio (0 → 9), que ignora o indicador e gira ao pinçar.
            var vx = (p[12] + p[24]) / 2 - hx, vy = (p[13] + p[25]) / 2 - hy, vz = (p[14] + p[26]) / 2 - hz
            let vn = max((vx * vx + vy * vy + vz * vz).squareRoot(), 1e-5)
            vx /= vn; vy /= vn; vz /= vn
            var aim = KbtVec3(vx * rx + vy * ry, vz, -(vx * fx + vy * fy))
            if firm {
                if o.closing[i] && !pinchNow { closingSince[i] = closingSince[i] ?? now } else { closingSince[i] = nil }
                let closingNow = closingSince[i].map { now - $0 < Self.closingFreezeMax } ?? false
                if closingNow && frozenAim[i] == nil { frozenAim[i] = lastAim[i] ?? aim }          // dedos fechando (no máx. 0,3 s)
                if edge { frozenAim[i] = frozenAim[i] ?? lastAim[i] ?? aim; freezeUntil[i] = now + clickFreeze }
                if let f = frozenAim[i] {
                    if closingNow || now < freezeUntil[i] { aim = f } else { frozenAim[i] = nil }
                }
                if frozenAim[i] == nil { lastAim[i] = aim }
            }
            sides.append(KbtHandSide(flags: sf, pos: pos, aim: aim, ratio: o.ratio[i]))
        }
        return (fl, sides[0], sides[1])
    }
}
