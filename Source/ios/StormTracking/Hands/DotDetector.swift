import Foundation
import StormCore

/// "Controle 6DoF com bolinhas" (`DotDetector.kt`, PRÉVIA para os ESP32 com 6DoF): o celular-controle mostra bolinhas
/// BRANCAS num padrão fixo (`DotPattern`) e o celular do HEADSET as procura na imagem da câmera (a mesma das mãos).
///
/// Como acha mesmo com bolinhas escondidas: (1) acha as manchas brancas pequenas e redondas; (2) para cada par de
/// manchas e cada par do padrão, supõe "estas duas são estas duas" e calcula escala + giro + deslocamento; (3) conta
/// quantas OUTRAS bolinhas do padrão caem em cima de manchas; (4) a hipótese com mais acertos (mínimo 4; 3 com a pose
/// anterior recente) vence e é refinada por mínimos quadrados.
///
/// Saída: posição da tela do controle em 3D (distância pela escala: Z = foco / pixels por metro), no formato dos 21
/// pontos de uma mão (0 = base da tela, 9 = topo), para reaproveitar o caminho das mãos. A rotação vem do giroscópio.
///
/// Diferença do iOS: as manchas são levadas para a imagem EM PÉ (a rotação do quadro) antes da conta, porque a pose do
/// quadro no iOS é a da câmera em pé (`HandFrameJob.pose`). No Android a conta usa a imagem crua do sensor, que no
/// headset deitado já está em pé (rotação 0); com rotação 0 o resultado é o mesmo.
public final class DotDetector {
    public struct Result {
        public var pts: [Float]          // 21 pontos × 3 na cena
        public var depthRaw: Float       // distância medida (m, sem a escala)
        public var u: Float, v: Float    // centro da tela do controle na imagem (pixels, em pé)
        public var matched: Int
    }

    private static let step = 2
    private static let maxBlobs = 18
    private var mask: [Bool] = []
    private var stack: [Int] = []
    private var bx = [Float](repeating: 0, count: DotDetector.maxBlobs)
    private var by = [Float](repeating: 0, count: DotDetector.maxBlobs)
    private var nb = 0
    private var lastScale: Float = 0
    private var lastOk = 0.0                                    // prior de escala (px/m) para estabilizar

    public init() {}

    /// Manchas brancas na imagem reduzida (orientação do sensor), já levadas para a imagem em pé.
    private func findBlobs(_ j: HandFrameJob) {
        let step = Self.step
        let w = j.width, h = j.height
        let gw = w / step, gh = h / step
        nb = 0
        guard gw > 0, gh > 0, let yp = j.y?.assumingMemoryBound(to: UInt8.self), let cp = j.cbcr?.assumingMemoryBound(to: UInt8.self) else { return }
        if mask.count < gw * gh { mask = [Bool](repeating: false, count: gw * gh); stack = [Int](repeating: 0, count: gw * gh) }
        for k in 0..<(gw * gh) { mask[k] = false }
        // faixa de vídeo (16..235): os mesmos limiares levados para a escala dela
        let yMin = j.fullRange ? 205 : 16 + 205 * 219 / 255
        let cTol = j.fullRange ? 26 : 26 * 224 / 255
        for gy in 0..<gh {
            let y = gy * step, yRow = y * w, cRow = (y >> 1) * w
            for gx in 0..<gw {
                let x = gx * step
                if Int(yp[yRow + x]) < yMin { continue }                              // só o que é bem brilhante
                let ci = cRow + (x >> 1) * 2
                let u = Int(cp[ci]) - 128, v = Int(cp[ci + 1]) - 128
                if abs(u) < cTol && abs(v) < cTol { mask[gy * gw + gx] = true }        // brilhante E sem cor = branco
            }
        }
        var cand: [(Float, Float, Float)] = []
        for s0 in 0..<(gw * gh) where mask[s0] {
            var sp = 0; stack[sp] = s0; sp += 1; mask[s0] = false
            var area = 0, sx = 0, sy = 0, minX = gw, maxX = 0, minY = gh, maxY = 0
            while sp > 0 {
                sp -= 1
                let c = stack[sp], cx = c % gw, cy = c / gw
                area += 1; sx += cx; sy += cy
                minX = min(minX, cx); maxX = max(maxX, cx); minY = min(minY, cy); maxY = max(maxY, cy)
                if cx > 0 && mask[c - 1] { mask[c - 1] = false; stack[sp] = c - 1; sp += 1 }
                if cx < gw - 1 && mask[c + 1] { mask[c + 1] = false; stack[sp] = c + 1; sp += 1 }
                if cy > 0 && mask[c - gw] { mask[c - gw] = false; stack[sp] = c - gw; sp += 1 }
                if cy < gh - 1 && mask[c + gw] { mask[c + gw] = false; stack[sp] = c + gw; sp += 1 }
            }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            if area < 2 || area > 500 { continue }
            if Float(max(bw, bh)) > 2.4 * Float(min(bw, bh)) { continue }              // fios/linhas: não é bolinha
            if Float(area) < 0.4 * Float(bw * bh) { continue }                         // buracos/formas vazadas
            cand.append(((Float(sx) / Float(area) + 0.5) * Float(step), (Float(sy) / Float(area) + 0.5) * Float(step), Float(area)))
        }
        cand.sort { $0.2 > $1.2 }
        let fw = Float(w), fh = Float(h)
        for c in cand {
            if nb >= Self.maxBlobs { break }
            switch j.rotation {                                                        // para a imagem em pé (HandCameraModel.rotated)
            case 90: bx[nb] = fh - c.1; by[nb] = c.0
            case 180: bx[nb] = fw - c.0; by[nb] = fh - c.1
            case 270: bx[nb] = c.1; by[nb] = fw - c.0
            default: bx[nb] = c.0; by[nb] = c.1
            }
            nb += 1
        }
    }

    /// `screenWmm`/`screenHmm`: tamanho da TELA do celular-controle; `scale`: a calibração (`handScale`).
    public func detect(_ j: HandFrameJob, screenWmm: Float, screenHmm: Float, scale: Float, now: Double) -> Result? {
        guard j.width > 0, j.height > 0, j.camera.fx > 0 else { return nil }
        findBlobs(j)
        guard nb >= 3 else { return nil }
        let n = DotPattern.n
        let wM = screenWmm / 1000, hM = screenHmm / 1000
        let px = (0..<n).map { (DotPattern.u[$0] - 0.5) * wM }                          // padrão em metros, centro da tela = origem
        let py = (0..<n).map { (DotPattern.v[$0] - 0.5) * hM }
        let cam = j.inferenceCamera
        let f = (cam.fx + cam.fy) * 0.5
        let sMin = f / 1.6, sMax = f / 0.07                                             // distâncias plausíveis: 7 cm .. 1,6 m
        let needFirst = 4
        var bestIn = 0, bestErr: Float = 1e9
        var bS: Float = 0, bC: Float = 1, bSn: Float = 0, bTx: Float = 0, bTy: Float = 0
        for a in 0..<nb {
            for b in 0..<nb where a != b {
                let dax = bx[b] - bx[a], day = by[b] - by[a]
                let dl = hypot(dax, day); if dl < 8 { continue }
                let angA = atan2(day, dax)
                for i in 0..<n {
                    for k in 0..<n where i != k {
                        let dpx = px[k] - px[i], dpy = py[k] - py[i]
                        let pl = hypot(dpx, dpy); if pl < 0.012 { continue }
                        let s = dl / pl
                        if s < sMin || s > sMax { continue }
                        let th = angA - atan2(dpy, dpx)
                        let c = cos(th), sn = sin(th)
                        let tx = bx[a] - s * (c * px[i] - sn * py[i]), ty = by[a] - s * (sn * px[i] + c * py[i])
                        let tol = max(4, 0.028 * s * wM), tol2 = tol * tol
                        var inl = 0; var err: Float = 0
                        for q in 0..<n {
                            let qx = tx + s * (c * px[q] - sn * py[q]), qy = ty + s * (sn * px[q] + c * py[q])
                            var bd = tol2
                            for m in 0..<nb { let ex = bx[m] - qx, ey = by[m] - qy, d2 = ex * ex + ey * ey; if d2 < bd { bd = d2 } }
                            if bd < tol2 { inl += 1; err += bd }
                        }
                        if inl > bestIn || (inl == bestIn && err < bestErr) { bestIn = inl; bestErr = err; bS = s; bC = c; bSn = sn; bTx = tx; bTy = ty }
                    }
                }
            }
        }
        let prior = lastScale > 0 && now - lastOk < 0.5
        guard bestIn >= (prior ? 3 : needFirst) else { return nil }
        // refino: casa cada ponto do padrão com a mancha mais próxima e ajusta por mínimos quadrados (Umeyama 2D)
        let tol = max(4, 0.028 * bS * wM)
        var ip: [Int] = [], ib: [Int] = []
        for q in 0..<n {
            let qx = bTx + bS * (bC * px[q] - bSn * py[q]), qy = bTy + bS * (bSn * px[q] + bC * py[q])
            var bm = -1; var bd = tol * tol
            for m in 0..<nb { let ex = bx[m] - qx, ey = by[m] - qy, d2 = ex * ex + ey * ey; if d2 < bd { bd = d2; bm = m } }
            if bm >= 0 && !ib.contains(bm) { ip.append(q); ib.append(bm) }
        }
        let m = ip.count; guard m >= 3 else { return nil }
        var mpx: Float = 0, mpy: Float = 0, mix: Float = 0, miy: Float = 0
        for t in 0..<m { mpx += px[ip[t]]; mpy += py[ip[t]]; mix += bx[ib[t]]; miy += by[ib[t]] }
        mpx /= Float(m); mpy /= Float(m); mix /= Float(m); miy /= Float(m)
        var sxx: Float = 0, sxy: Float = 0, den: Float = 0
        for t in 0..<m {
            let ax = px[ip[t]] - mpx, ay = py[ip[t]] - mpy, cx = bx[ib[t]] - mix, cy = by[ib[t]] - miy
            sxx += ax * cx + ay * cy; sxy += ax * cy - ay * cx; den += ax * ax + ay * ay
        }
        guard den >= 1e-9 else { return nil }
        let norm = (sxx * sxx + sxy * sxy).squareRoot(); guard norm >= 1e-9 else { return nil }
        let rc = sxx / norm, rs = sxy / norm
        let sc = norm / den                                                             // pixels por metro no plano do padrão
        guard sc >= sMin && sc <= sMax else { return nil }
        let ox = mix - sc * (rc * mpx - rs * mpy), oy = miy - sc * (rs * mpx + rc * mpy) // centro da tela do controle na imagem
        lastScale = sc; lastOk = now

        let zRaw = f / sc
        let z = min(max(zRaw * scale, 0.05), 3)
        var out = [Float](repeating: 0, count: 63)
        func put(_ i: Int, _ u: Float, _ v: Float) {
            let p = HandProcessor.backProject(u: u, v: v, z: z, camera: cam, pose: j.pose)
            out[i * 3] = p.0; out[i * 3 + 1] = p.1; out[i * 3 + 2] = p.2
        }
        func img(_ mx: Float, _ my: Float) -> (Float, Float) { (ox + sc * (rc * mx - rs * my), oy + sc * (rs * mx + rc * my)) }
        for i in 0..<21 { put(i, ox, oy) }
        var t = img(0, hM / 2); put(0, t.0, t.1)                                        // base da tela
        t = img(0, -hM / 2); put(9, t.0, t.1)                                           // topo (para onde o controle aponta)
        t = img(-wM / 2, -hM / 2); put(5, t.0, t.1)
        t = img(wM / 2, -hM / 2); put(13, t.0, t.1); put(17, t.0, t.1)
        return Result(pts: out, depthRaw: zRaw, u: ox, v: oy, matched: m)
    }
}
