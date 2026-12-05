import Foundation
import simd

/// Ajustes ópticos e da tela da Sala VR (VrState.kt / VrRoomActivity.savePrefs: mesmas chaves, padrões e faixas).
public struct VROptics: Equatable {
    public var ipdMm: Float = 64          // "ipd" 50..80
    public var sepMm: Float = 0           // "sep" −20..20: distância entre os CENTROS das duas imagens
    public var fovDeg: Float = 90         // "fov" 60..120: FOV vertical de cada olho
    public var k1: Float = 0              // "k1" 0..0,8 (0 = sem distorção)
    public var k2: Float = 0              // "k2" 0..1
    public init() {}

    public mutating func clamp() {
        ipdMm = min(max(ipdMm, 50), 80); sepMm = min(max(sepMm, -20), 20); fovDeg = min(max(fovDeg, 60), 120)
        k1 = min(max(k1, 0), 0.8); k2 = min(max(k2, 0), 1)
    }

    /// A lente só entra com distorção visível (`VrRenderer.onDrawFrame`: k1 ou k2 > 0,005).
    public var lensActive: Bool { k1 > 0.005 || k2 > 0.005 }

    /// `updateSepFrac`: cada imagem anda metade do ajuste, em fração da largura da tela inteira.
    public func sepOffFrac(screenWidthPx: Float, pixelsPerMm: Float) -> Float {
        screenWidthPx > 0 ? (sepMm / 2 * pixelsPerMm) / screenWidthPx : 0
    }
}

/// Matemática VR pura (testável): referencial da cena do Android — x direita, y frente, z cima, cabeça na origem.
public enum VRMath {
    /// Projeção perspectiva para o Metal (profundidade 0..1), FOV vertical em graus.
    public static func perspective(fovYDeg: Float, aspect: Float, near: Float = 0.05, far: Float = 60) -> simd_float4x4 {
        let f = 1 / tan(fovYDeg * .pi / 360)
        return simd_float4x4(columns: (SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0),
                                       SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, far * near / (near - far), 0)))
    }

    /// Matriz de view (cena → olho GL) a partir da rotação olho→cena (colunas = eixos x, y, z do olho na cena) e da
    /// posição da cabeça na cena; `shift` = deslocamento do olho em x no referencial do olho (`renderEye`: tr[12]).
    public static func view(eyeToScene r: simd_float3x3, head: SIMD3<Float>, shift: Float) -> simd_float4x4 {
        let rt = r.transpose
        let t = -(rt * head)
        return simd_float4x4(columns: (SIMD4(rt.columns.0, 0), SIMD4(rt.columns.1, 0), SIMD4(rt.columns.2, 0),
                                       SIMD4(t.x + shift, t.y, t.z, 1)))
    }

    /// Meio IPD em metros: olho esquerdo recebe +half (a cena anda para a direita), direito −half.
    public static func eyeShift(ipdMm: Float, eye: Int) -> Float { (eye == 0 ? 1 : -1) * ipdMm / 2000 }

    /// Distorção da lente (LENS_FS do Android = `ComputeDistortion` do driver): para o pixel `uv` (0..1) da tela
    /// INTEIRA, devolve onde amostrar a imagem lado a lado (0..1) ou nil (fora = preto).
    public static func lensSample(uv: SIMD2<Float>, k1: Float, k2: Float, eyeAspect: Float, sep: Float) -> SIMD2<Float>? {
        let eye: Float = uv.x >= 0.5 ? 1 : 0
        var e = SIMD2((uv.x - eye * 0.5) * 2, uv.y)
        e.x += eye < 0.5 ? sep : -sep
        var p = (e - 0.5) * 2
        p.x *= eyeAspect
        let r2 = simd_dot(p, p)
        let sc = 1 + k1 * r2 + k2 * r2 * r2
        let s = 0.5 + (e - 0.5) * sc
        if s.x < 0 || s.x > 1 || s.y < 0 || s.y > 1 { return nil }
        return SIMD2(s.x * 0.5 + eye * 0.5, s.y)
    }
}

/// Retângulo de um painel (VrState.Geom): na superfície (cx = arco s, cz = altura) ou, no teclado, no mundo.
public struct VRGeom: Equatable {
    public var cx: Float = 0, cy: Float = 0, cz: Float = 0, w: Float = 1, h: Float = 1
    public init(cx: Float = 0, cy: Float = 0, cz: Float = 0, w: Float = 1, h: Float = 1) { self.cx = cx; self.cy = cy; self.cz = cz; self.w = w; self.h = h }
    public func contains(s: Float, z: Float) -> Bool { abs(s - cx) <= w / 2 && abs(z - cz) <= h / 2 }
}

/// A telona da Sala VR (VrState: `surfPoint`, `intersectSurface`, `screenXf`, `updateGeom`), plana ou curva, com
/// órbita em volta do usuário (azimute/elevação) e giro sobre o próprio centro (yaw/pitch/roll), em graus.
public struct VRScreen: Equatable {
    public static let texW: Float = 1600, texH: Float = 900          // display virtual (16:9)
    public static let tbW: Float = 3000, tbH: Float = 120             // barra de ferramentas
    public var width: Float = 3.6          // m
    public var distance: Float = 2.5       // m à frente (P8-T1: 3,0 ficava longe para ler)
    public var wx: Float = 0               // centro (coordenada de arco)
    public var wz: Float = 0.5             // altura do centro em relação aos olhos
    public var curved = true
    public var az: Float = 0, el: Float = 0, yaw: Float = 0, pitch: Float = 0, roll: Float = 0
    public init() {}

    public var height: Float { width * Self.texH / Self.texW }
    /// Curvatura K = 1/R (0 = plano): R = 1,25 × distância.
    public var curveK: Float { curved ? 1 / (distance * 1.25) : 0 }
    public var isIdentity: Bool { az == 0 && el == 0 && yaw == 0 && pitch == 0 && roll == 0 }

    // ---- painéis sobre a superfície (updateGeom)
    public var win: VRGeom { VRGeom(cx: wx, cy: distance, cz: wz, w: width, h: height) }
    public var tb: VRGeom {
        let tbH = width * Self.tbH / Self.tbW, gap = width * 0.012
        return VRGeom(cx: wx, cy: distance, cz: wz - height / 2 - gap - tbH / 2, w: width, h: tbH)
    }
    public var bar: VRGeom {
        let t = tb, gap = width * 0.012, barH = width * 0.022
        return VRGeom(cx: wx, cy: distance, cz: t.cz - t.h / 2 - gap - barH / 2, w: width * 0.25, h: barH)
    }
    public var handle: Float { width * 0.045 }
    public func cornerS(_ i: Int) -> Float { wx + (i % 2 == 0 ? -1 : 1) * (width / 2 + handle * 0.35) }
    public func cornerZ(_ i: Int) -> Float { wz + (i < 2 ? 1 : -1) * (height / 2 + handle * 0.35) }

    static func rx(_ a: Float) -> simd_float3x3 { let c = cos(a), s = sin(a); return simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, c, -s), SIMD3(0, s, c)]) }
    static func ry(_ a: Float) -> simd_float3x3 { let c = cos(a), s = sin(a); return simd_float3x3(rows: [SIMD3(c, 0, s), SIMD3(0, 1, 0), SIMD3(-s, 0, c)]) }
    static func rz(_ a: Float) -> simd_float3x3 { let c = cos(a), s = sin(a); return simd_float3x3(rows: [SIMD3(c, -s, 0), SIMD3(s, c, 0), SIMD3(0, 0, 1)]) }

    /// mundo = A·local + b: p' = O·(C + Rs·(p − C)), C = centro da tela, Rs = yaw·pitch·roll, O = órbita (az, el).
    public var transform: (a: simd_float3x3, b: SIMD3<Float>) {
        let d = Float.pi / 180
        let rs = Self.rz(yaw * d) * Self.rx(pitch * d) * Self.ry(roll * d)
        let o = Self.rz(-az * d) * Self.rx(el * d)
        let c = SIMD3(wx, distance, wz)
        return (o * rs, o * (c - rs * c))
    }

    /// Centro da tela já com órbita/giro.
    public var center: SIMD3<Float> { let t = transform; return t.a * SIMD3(wx, distance, wz) + t.b }

    /// Ponto da superfície na coordenada (s = arco, z = altura), `depth` m em direção ao usuário.
    public func point(s: Float, z: Float, depth: Float = 0) -> SIMD3<Float> {
        let p = localPoint(s: s, z: z, depth: depth)
        if isIdentity { return p }
        let t = transform
        return t.a * p + t.b
    }

    func localPoint(s: Float, z: Float, depth: Float) -> SIMD3<Float> {
        let k = curveK
        if k < 1e-4 { return SIMD3(s, distance - depth, z) }
        let phi = (s - wx) * k
        return SIMD3(wx + sin(phi) / k - sin(phi) * depth, distance - (1 - cos(phi)) / k - cos(phi) * depth, z)
    }

    /// Interseção de um raio com a superfície: (s, z) ou nil.
    public func intersect(origin o: SIMD3<Float>, direction d: SIMD3<Float>) -> SIMD2<Float>? {
        if isIdentity { return intersectLocal(o, d) }
        let t = transform, at = t.a.transpose
        return intersectLocal(at * (o - t.b), at * d)
    }

    func intersectLocal(_ o: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD2<Float>? {
        let k = curveK
        if k < 1e-4 {
            if d.y < 0.05 { return nil }
            let t = (distance - o.y) / d.y
            if t <= 0 { return nil }
            return SIMD2(o.x + t * d.x, o.z + t * d.z)
        }
        let r = 1 / k
        let px = o.x - wx, py = o.y - (distance - r)
        let a = d.x * d.x + d.y * d.y
        if a < 1e-6 { return nil }
        let b = 2 * (px * d.x + py * d.y)
        let c = px * px + py * py - r * r
        let disc = b * b - 4 * a * c
        if disc < 0 { return nil }
        let t = (-b + disc.squareRoot()) / (2 * a)
        if t <= 0 { return nil }
        let x = px + t * d.x, y = py + t * d.y
        if y < 0.1 * r { return nil }
        let phi = atan2(x, y)
        if abs(phi) > 1.4 { return nil }
        return SIMD2(wx + phi * r, o.z + t * d.z)
    }

    /// (s, z) → coordenada da imagem (0..1, origem no canto superior esquerdo), ou nil fora da janela.
    public func uv(_ sz: SIMD2<Float>) -> SIMD2<Float>? {
        let u = (sz.x - (wx - width / 2)) / width
        let v = ((wz + height / 2) - sz.y) / height
        guard (0...1).contains(u), (0...1).contains(v) else { return nil }
        return SIMD2(u, v)
    }

    /// Malha (posição + uv) da janela: `columns` faixas verticais (curva) e 1 faixa horizontal.
    public func mesh(columns: Int = 48) -> [Float] {
        var out: [Float] = []
        let n = curved ? max(columns, 1) : 1
        for i in 0...n {
            let u = Float(i) / Float(n)
            let s = wx - width / 2 + u * width
            for (z, v) in [(wz + height / 2, Float(0)), (wz - height / 2, Float(1))] {
                let p = point(s: s, z: z)
                out += [p.x, p.y, p.z, u, v]
            }
        }
        return out                       // triangle strip: 2·(n+1) vértices
    }
}

/// Cursor das mãos (`handAim` 0 do Android: raio do OLHO passando pela pinça). Pontos na cena: 21 × (x, y, z).
public enum VRHandCursor {
    /// Ponto da pinça: meio entre a ponta do polegar (4) e a do indicador (8).
    public static func pinchPoint(_ pts: [Float]) -> SIMD3<Float>? {
        guard pts.count >= 27 else { return nil }
        return SIMD3((pts[12] + pts[24]) / 2, (pts[13] + pts[25]) / 2, (pts[14] + pts[26]) / 2)
    }

    /// Raio olho → pinça; devolve o ponto (s, z) na tela.
    public static func hit(eye: SIMD3<Float>, pinch: SIMD3<Float>, screen: VRScreen) -> SIMD2<Float>? {
        let d = pinch - eye
        let n = simd_length(d)
        guard n > 1e-4 else { return nil }
        return screen.intersect(origin: eye, direction: d / n)
    }
}

/// Ponteiro de uma mão sobre a telona (`clickFreezeMs` do Android: ao apertar, o cursor fica parado um instante
/// para o clique não virar arrasto). Puro: devolve as ações de mouse para a entrada remota.
public struct VRPointer {
    public enum Action: Equatable { case move(x: Int, y: Int), down, up }
    public var freezeMs: Double = 120
    private var pressed = false
    private var freezeUntil = 0.0
    private var last: (Int, Int)?

    public init() {}

    /// `uv` = ponto na imagem (0..1) ou nil (fora da tela); `pinch` = pinça; tamanho do stream em pixels.
    public mutating func update(uv: SIMD2<Float>?, pinch: Bool, now: Double, width: Int, height: Int) -> [Action] {
        var out: [Action] = []
        if let uv = uv, now >= freezeUntil {
            let x = min(max(Int(uv.x * Float(width)), 0), width - 1), y = min(max(Int(uv.y * Float(height)), 0), height - 1)
            if last.map({ $0 != (x, y) }) ?? true { out.append(.move(x: x, y: y)); last = (x, y) }
        }
        if pinch && !pressed && uv != nil { pressed = true; freezeUntil = now + freezeMs / 1000; out.append(.down) }
        else if !pinch && pressed { pressed = false; out.append(.up) }
        return out
    }
}
