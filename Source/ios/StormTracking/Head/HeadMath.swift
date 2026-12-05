import Foundation

// Matemática do rastreamento da cabeça (Fase 4). Sem dependência de sensores: tudo aqui é testável no simulador.
//
// Referenciais (ver docs/ios/tecnico/HEAD_TRACKING.md §2):
// - APARELHO (iOS e Android são iguais): x = borda direita em retrato, y = topo, z = saindo da tela, para o rosto.
// - MUNDO do sensor (CoreMotion `.xArbitraryZVertical` ≈ Android `GAME_ROTATION_VECTOR`): z para cima (contra a
//   gravidade), x e y horizontais com rumo arbitrário. Destro. O Android chama de ENU (x leste, y norte, z cima).
// - SteamVR (protocol.h KbtHeadPacket): x direita, y cima, −z frente. Destro.
// - Cena da Sala VR (VrRenderer.kt): x direita, y frente, z cima. Cena → SteamVR: (x, y, z) → (x, z, −y).

/// Matriz 3×3 em ordem de linhas (`m[r*3 + c]`), em Double para os testes não dependerem de arredondamento de Float.
public struct Mat3: Equatable {
    public var m: [Double]

    public init(_ m: [Double]) {
        precondition(m.count == 9)
        self.m = m
    }

    public static let identity = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])

    public subscript(r: Int, c: Int) -> Double {
        get { m[r * 3 + c] }
        set { m[r * 3 + c] = newValue }
    }

    /// Matriz com as colunas dadas (cada coluna = imagem de um eixo).
    public static func columns(_ c0: Vec3, _ c1: Vec3, _ c2: Vec3) -> Mat3 {
        Mat3([c0.x, c1.x, c2.x, c0.y, c1.y, c2.y, c0.z, c1.z, c2.z])
    }

    public func column(_ c: Int) -> Vec3 { Vec3(self[0, c], self[1, c], self[2, c]) }

    public var transposed: Mat3 { Mat3([m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]) }

    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { r[i * 3 + j] = a[i, 0] * b[0, j] + a[i, 1] * b[1, j] + a[i, 2] * b[2, j] } }
        return Mat3(r)
    }

    public static func * (a: Mat3, v: Vec3) -> Vec3 {
        Vec3(a[0, 0] * v.x + a[0, 1] * v.y + a[0, 2] * v.z,
             a[1, 0] * v.x + a[1, 1] * v.y + a[1, 2] * v.z,
             a[2, 0] * v.x + a[2, 1] * v.y + a[2, 2] * v.z)
    }

    /// Rotação de `a` radianos em torno de +z (anti-horária vista de cima).
    public static func rotZ(_ a: Double) -> Mat3 {
        let c = cos(a), s = sin(a)
        return Mat3([c, -s, 0, s, c, 0, 0, 0, 1])
    }

    public var isFinite: Bool { m.allSatisfy { $0.isFinite } }
}

public struct Vec3: Equatable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
}

/// Quaternion de Hamilton (w, x, y, z), a mesma ordem do fio (`KbtHeadPacket.quat`).
public struct Quat: Equatable {
    public var w: Double, x: Double, y: Double, z: Double
    public init(w: Double, x: Double, y: Double, z: Double) { self.w = w; self.x = x; self.y = y; self.z = z }
    public static let identity = Quat(w: 1, x: 0, y: 0, z: 0)

    public var norm: Double { (w * w + x * x + y * y + z * z).squareRoot() }
    public var isFinite: Bool { w.isFinite && x.isFinite && y.isFinite && z.isFinite }

    public var normalized: Quat {
        let n = norm
        return Quat(w: w / n, x: x / n, y: y / n, z: z / n)
    }

    public var conjugate: Quat { Quat(w: w, x: -x, y: -y, z: -z) }

    public static func * (a: Quat, b: Quat) -> Quat {
        Quat(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
             x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
    }

    /// Rotação de `angle` radianos em torno do eixo unitário (regra da mão direita).
    public static func axisAngle(_ axis: Vec3, _ angle: Double) -> Quat {
        let s = sin(angle / 2)
        return Quat(w: cos(angle / 2), x: axis.x * s, y: axis.y * s, z: axis.z * s)
    }

    /// Matriz de rotação correspondente (`v' = R v` equivale a `q v q*`).
    public var matrix: Mat3 {
        let q = normalized
        let (w, x, y, z) = (q.w, q.x, q.y, q.z)
        return Mat3([1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y),
                     2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x),
                     2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)])
    }

    /// Matriz → quaternion. Mesmo algoritmo (Shepperd, 4 ramos) de `HeadTracker.matrixToQuat` e
    /// `VrRenderer.viewToHeadQuat`, resultado normalizado.
    public static func from(_ m: Mat3) -> Quat {
        let t = m[0, 0] + m[1, 1] + m[2, 2]
        var q: Quat
        if t > 0 {
            let s = (t + 1).squareRoot() * 2
            q = Quat(w: 0.25 * s, x: (m[2, 1] - m[1, 2]) / s, y: (m[0, 2] - m[2, 0]) / s, z: (m[1, 0] - m[0, 1]) / s)
        } else if m[0, 0] > m[1, 1] && m[0, 0] > m[2, 2] {
            let s = (1 + m[0, 0] - m[1, 1] - m[2, 2]).squareRoot() * 2
            q = Quat(w: (m[2, 1] - m[1, 2]) / s, x: 0.25 * s, y: (m[0, 1] + m[1, 0]) / s, z: (m[0, 2] + m[2, 0]) / s)
        } else if m[1, 1] > m[2, 2] {
            let s = (1 + m[1, 1] - m[0, 0] - m[2, 2]).squareRoot() * 2
            q = Quat(w: (m[0, 2] - m[2, 0]) / s, x: (m[0, 1] + m[1, 0]) / s, y: 0.25 * s, z: (m[1, 2] + m[2, 1]) / s)
        } else {
            let s = (1 + m[2, 2] - m[0, 0] - m[1, 1]).squareRoot() * 2
            q = Quat(w: (m[1, 0] - m[0, 1]) / s, x: (m[0, 2] + m[2, 0]) / s, y: (m[1, 2] + m[2, 1]) / s, z: 0.25 * s)
        }
        return q.normalized
    }

    /// Ângulo entre duas orientações (rad), ignorando o sinal do quaternion (q e −q são a mesma rotação).
    public func angle(to b: Quat) -> Double {
        let a = normalized, bn = b.normalized
        let d = min(1, abs(a.w * bn.w + a.x * bn.x + a.y * bn.y + a.z * bn.z))
        return 2 * acos(d)
    }
}

/// Lado em que fica o TOPO do celular quando ele está deitado no headset, com a tela para os olhos.
/// Mesmos valores da preferência `orient` do Android (Prefs.kt: 1 = topo à esquerda, 2 = topo à direita, padrão 2).
/// Não há modo automático: girar a cabeça não pode virar o mundo de cabeça para baixo (HeadTracker.kt).
public enum HeadsetLandscape: Int, CaseIterable, Equatable {
    case topLeft = 1
    case topRight = 2

    public static let `default` = HeadsetLandscape.topRight

    public var label: String {
        switch self {
        case .topLeft: return "Topo do celular à esquerda"
        case .topRight: return "Topo do celular à direita"
        }
    }
}

public enum HeadFrames {
    /// M: mundo do sensor (z cima) → SteamVR. `x_v = x_w, y_v = z_w, z_v = −y_w` (HeadTracker.kt: "A = M * R").
    public static let worldToSteamVR = Mat3([1, 0, 0,
                                             0, 0, 1,
                                             0, -1, 0])

    /// C: eixos da CABEÇA (SteamVR: x direita, y cima, z para trás) expressos no aparelho deitado no headset.
    /// - topo à direita: direita da cabeça = +y do aparelho; cima = −x; trás = +z (a tela olha para o rosto).
    /// - topo à esquerda: direita = −y; cima = +x; trás = +z.
    /// É a mesma troca de colunas de HeadTracker.kt (`b = A * C`).
    public static func headInDevice(_ l: HeadsetLandscape) -> Mat3 {
        switch l {
        case .topRight: return Mat3.columns(Vec3(0, 1, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1))
        case .topLeft: return Mat3.columns(Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1))
        }
    }

    /// Orientação da cabeça no SteamVR a partir da rotação aparelho → mundo do sensor (`R`) e do recentro
    /// `heading0` (rad). Recentrar gira o MUNDO do sensor em torno de z por `heading0`, como
    /// `Matrix.rotateM(view, -heading0, 0, 0, 1)` da Sala VR. Resultado: `M · Rz(heading0) · R · C`.
    public static func headRotation(deviceToWorld r: Mat3, landscape: HeadsetLandscape, heading0: Double = 0) -> Mat3 {
        worldToSteamVR * Mat3.rotZ(heading0) * r * headInDevice(landscape)
    }

    /// Frente da cabeça (−z do aparelho: a câmera traseira) no plano horizontal do mundo do sensor.
    /// É `imuFx = −rotMap[2]`, `imuFy = −rotMap[6]` de VrRenderer.updateHead (o remapeamento de paisagem não muda z).
    public static func imuForward(deviceToWorld r: Mat3) -> (fx: Double, fy: Double) {
        (-r[0, 2], -r[1, 2])
    }

    /// Rumo da frente (rad, medido de +y para +x, como `atan2(imuFx, imuFy)`), ou nil quando a cabeça aponta quase
    /// na vertical (`|fx| + |fy| ≤ 0,1`): a Sala VR não recentra nesse caso (VrRenderer.kt:918).
    public static func heading(deviceToWorld r: Mat3) -> Double? {
        let f = imuForward(deviceToWorld: r)
        guard abs(f.fx) + abs(f.fy) > 0.1 else { return nil }
        return atan2(f.fx, f.fy)
    }

    /// Câmera traseira "em pé" (como a imagem vai ao MediaPipe) expressa nos eixos nativos da câmera (ARKit/AVFoundation:
    /// paisagem com o topo do celular à esquerda, que é `headInDevice(.topLeft)`). Topo à direita = imagem girada 180°.
    public static func uprightCameraInNative(_ l: HeadsetLandscape) -> Mat3 {
        uprightCameraInNative(rotation: l == .topLeft ? 0 : 180)
    }

    /// Mesmo, para a imagem girada `rotation` graus no sentido horário (0/90/180/270), com a regra de pixels do
    /// Android (`HandTracker.convert`): 90° → (x', y') = (H − v, u); 270° → (v, W − u). Colunas = eixos x, y, z do olho
    /// "em pé" nos eixos GL da câmera nativa (x = +u, y = −v).
    public static func uprightCameraInNative(rotation: Int) -> Mat3 {
        switch rotation {
        case 90: return Mat3.columns(Vec3(0, 1, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1))
        case 180: return Mat3([-1, 0, 0, 0, -1, 0, 0, 0, 1])
        case 270: return Mat3.columns(Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1))
        default: return Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])
        }
    }

    /// Giro (0/90/180/270, horário) que deixa a imagem da câmera traseira em pé, pela gravidade no referencial do
    /// aparelho (g). Eixos da imagem nativa: x = −y do aparelho, y (cima) = +x do aparelho. Só troca quando outra
    /// orientação domina com folga (|componente| > 0,75) e o celular não está deitado; senão mantém `current`.
    public static func uprightRotation(gravity g: Vec3, current: Int) -> Int {
        guard g.isFinite else { return current }
        let upX = g.y, upY = -g.x                         // "cima" (−gravidade) nos eixos da imagem nativa
        let n = (upX * upX + upY * upY).squareRoot()
        guard n > 0.5 else { return current }
        let ux = upX / n, uy = upY / n
        let scores: [(Int, Double)] = [(0, uy), (90, -ux), (180, -uy), (270, ux)]
        let best = scores.max { $0.1 < $1.1 }!
        return best.1 > 0.75 ? best.0 : current
    }

    /// Cena (x direita, y frente, z cima) → SteamVR: (x, y, z) → (x, z, −y) (VrRenderer.publishHeadPose).
    public static func sceneToSteamVR(_ p: Vec3) -> Vec3 { Vec3(p.x, p.z, -p.y) }

    /// Posição do ARKit (y cima, −z frente inicial) → referencial "raw" do AR (z cima, y frente), como
    /// `rx = t[0], ry = −t[2], rz = t[1]` de VrRenderer.updateAr (o ARCore usa os mesmos eixos que o ARKit).
    public static func arRaw(_ t: Vec3) -> Vec3 { Vec3(t.x, -t.z, t.y) }

    /// Frente da câmera no plano horizontal do AR (−z local da câmera), a partir da 3ª coluna da matriz
    /// câmera → mundo: `wfx = −arM[8]`, `wfy = arM[10]` de VrRenderer.updateAr.
    public static func arForward(zColumn c: Vec3) -> (fx: Double, fy: Double) { (-c.x, c.z) }

    /// Ângulo em (−π, π].
    public static func wrap(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 2 * .pi)
        if x > .pi { x -= 2 * .pi }
        if x <= -.pi { x += 2 * .pi }
        return x
    }

    /// Yaw, pitch e roll (graus) de uma orientação no SteamVR, com a mesma fórmula do painel do driver
    /// (driver.cpp, `L.headYpr`): yaw + = esquerda, pitch + = para cima, roll + = inclinou para a esquerda.
    public static func yawPitchRollDegrees(_ q: Quat) -> (yaw: Double, pitch: Double, roll: Double) {
        let o = q.normalized
        let fx = -(2 * (o.x * o.z + o.w * o.y)), fy = 2 * (o.w * o.x - o.y * o.z), fz = -(1 - 2 * (o.x * o.x + o.y * o.y))
        let rx = 1 - 2 * (o.y * o.y + o.z * o.z), ry = 2 * (o.x * o.y + o.w * o.z)
        let uy = 1 - 2 * (o.x * o.x + o.z * o.z)
        let deg = 180 / Double.pi
        let yaw = atan2(-fx, -fz) * deg
        let pitch = asin(max(-1, min(1, fy))) * deg
        let roll = atan2(ry, uy) * deg
        _ = rx
        return (yaw, pitch, roll)
    }
}
