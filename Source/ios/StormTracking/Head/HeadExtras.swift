import CoreMotion
import Foundation

/// Extras do 3DoF (HeadExtras.kt): inclinar a cabeça para o lado anda para o lado; o barômetro detecta agachar.
/// Puro (testável): o barômetro entra por `ingestAltitude`. Adaptação do iOS: o `CMAltimeter` já entrega a altitude
/// relativa em metros, então o filtro trabalha na altitude em vez da pressão (mesmas constantes).
public struct HeadExtras: Equatable {
    public var leanOn = false
    public var leanMaxM: Float = 0.20          // "leancm" 20 (2..60)
    public var baroOn = false
    public var baroGain: Float = 1.0           // "barogain" 1,0 (0,3..3)
    public private(set) var lean: Float = 0
    public private(set) var drop: Float = 0
    private var aFilt = Float.nan
    private var a0 = Float.nan

    public init() {}
    public var active: Bool { leanOn || baroOn }

    /// "De pé agora": a altitude atual vira o zero (ao recentrar).
    public mutating func recenter() { a0 = aFilt; drop = 0 }

    /// Inclinação a partir do quaternion da cabeça (w, x, y, z nos eixos do SteamVR: x direita, y cima).
    public mutating func updateLean(w: Float, x: Float, y: Float, z: Float) {
        guard leanOn else { lean = 0; return }
        let ry = 2 * (x * y + w * z)                       // componente "para cima" do eixo direito da cabeça
        let rollRight = asin(min(max(-ry, -1), 1)) * 180 / .pi
        let dead: Float = 4, full: Float = 30
        let m = min(max((abs(rollRight) - dead) / (full - dead), 0), 1)
        let target = (rollRight < 0 ? -m : m) * leanMaxM
        lean += (target - lean) * 0.25
    }

    /// Altitude relativa (m) do barômetro.
    public mutating func ingestAltitude(_ alt: Float) {
        guard baroOn else { drop = 0; return }
        aFilt = aFilt.isNaN ? alt : aFilt + (alt - aFilt) * 0.2
        if a0.isNaN { a0 = aFilt }
        var d = aFilt - a0                                 // − = mais baixo que "de pé"
        if abs(d) < 0.07 { a0 += (aFilt - a0) * 0.0015 }    // deriva lenta do clima
        d *= baroGain
        let dead: Float = 0.03
        d = abs(d) < dead ? 0 : d - (d > 0 ? dead : -dead)
        let target = min(max(d, -0.9), 0.3)
        drop += (target - drop) * 0.35
    }

    /// Deslocamento da cabeça na CENA (x direita, y frente, z cima): o lado é perpendicular ao olhar no plano do chão.
    public func sceneOffset(gazeX gx: Float, gazeY gy: Float) -> (x: Float, y: Float, z: Float) {
        let gn = (gx * gx + gy * gy).squareRoot()
        guard gn > 0.25 else { return (0, 0, drop) }
        return (lean * gy / gn, -lean * gx / gn, drop)
    }
}
