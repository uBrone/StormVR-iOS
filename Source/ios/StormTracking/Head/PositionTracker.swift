import Foundation

/// Posição 6DoF da cabeça a partir da câmera (ARKit), portada de VrRenderer.kt (`updateAr` + trecho de posição de
/// `updateHead`) e do acelerômetro (`onSensorChanged` TYPE_LINEAR_ACCELERATION). Sem sensores: recebe amostras
/// prontas, então é testável no simulador.
///
/// Fluxo (igual ao Android):
/// 1. Cada quadro do AR em rastreamento normal vira `raw` = (x, −z, y) do ARKit (z cima, y frente).
/// 2. `yawOff` alinha o rumo do mundo do AR com o do giroscópio: estimado só com a cabeça quase parada
///    (`angSpeed < 0,6 rad/s`) e acompanhando devagar (8% por quadro).
/// 3. Velocidade por diferença entre quadros (média 50%, limite ±3 m/s), opcionalmente reforçada pelo
///    acelerômetro (`imuPos`, padrão ligado no Android). O acelerômetro NUNCA dá a posição: só a velocidade usada na
///    previsão curta, com vazamento de 1,5/s e corrigida a cada quadro pela velocidade do AR.
/// 4. Na leitura: alvo = último raw + velocidade × idade (idade = tempo desde a chegada + 0,8 × atraso da câmera,
///    limitado a 0–0,11 s), suavizado e convertido para a cena com o recentro e `yawOff`, depois limitado à caixa da
///    Sala VR (x ±1,6 m, frente −1,6..1,9 m, altura ±0,9 m).
///
/// Diferenças documentadas em HEAD_TRACKING.md §6: a suavização usa constante de TEMPO (equivale aos 50% por quadro a
/// 60 Hz do Android) porque aqui a leitura é a 100 Hz; e um salto do AR ao voltar de uma perda (relocalização) é
/// absorvido em vez de virar um pulo na pose.
public struct PositionTracker {
    // Parâmetros do Android (VrRenderer.kt).
    public static let maxSpeed = 3.0                 // m/s
    public static let maxAge = 0.11                  // s, horizonte máximo da previsão
    public static let latencyWeight = 0.8            // fração do atraso da câmera compensada
    public static let yawGateSpeed = 0.6             // rad/s
    public static let yawFollow = 0.08               // por quadro
    public static let smoothingAt60Hz = 0.5          // posS += (alvo − posS) × 0,5 por quadro de 60 Hz
    public static let boxX = -1.6...1.6
    public static let boxForward = -1.6...1.9
    public static let boxUp = -0.9...0.9
    public static let accelNoise = 0.08              // m/s²
    public static let accelLeak = 1.5                // 1/s
    /// Salto entre o último quadro bom e o primeiro depois de uma perda acima do qual o AR é considerado
    /// relocalizado (não é movimento real em poucos quadros). Não existe no Android.
    public static let relocalizationJump = 0.25      // m
    /// Sem quadro novo por mais que isto, a posição deixa de ser "medida" (o pacote volta a 3DoF, como o Android faz
    /// quando o ARCore sai de TRACKING).
    public static let staleAfter = 0.15              // s

    public private(set) var yawOff = 0.0
    public private(set) var yawInit = false
    public private(set) var haveRaw = false
    public private(set) var haveRaw0 = false
    public private(set) var lastRaw = Vec3.zero
    public private(set) var raw0 = Vec3.zero
    public private(set) var vel = Vec3.zero
    public private(set) var velI = Vec3.zero
    public private(set) var posS = Vec3.zero
    public private(set) var arrival = 0.0           // instante de chegada do último quadro bom (s, uptime)
    public private(set) var cameraLatency = 0.045    // s; o Android começa em 45 ms
    public private(set) var relocalizations = 0
    private var posInit = false
    private var needP0 = true
    private var lostSinceGood = false
    public private(set) var rebase = Vec3.zero                    // correção acumulada de saltos de relocalização
    private var lastSmoothTime = 0.0

    public var useAccelerometer = true

    public init() {}

    /// Quadro do AR. `tracking` = ARKit em `.normal`. `cameraForward` = 3ª coluna da matriz câmera → mundo.
    /// `imuForward` = frente da cabeça no mundo do giroscópio no mesmo instante; `angSpeed` = |giroscópio| (rad/s).
    public mutating func ingestFrame(cameraPosition t: Vec3, cameraZColumn: Vec3, imuForward: (fx: Double, fy: Double),
                                     angSpeed: Double, tracking: Bool, frameTime: Double, arrivalTime: Double) {
        guard tracking else { lostSinceGood = haveRaw; return }
        guard t.isFinite, cameraZColumn.isFinite, frameTime.isFinite, arrivalTime.isFinite else { return }
        let lat = arrivalTime - frameTime
        if lat >= 0.003 && lat <= 0.25 { cameraLatency = 0.8 * cameraLatency + 0.2 * lat }

        var raw = HeadFrames.arRaw(t)
        // Relocalização: o mundo do AR pode "pular" ao voltar. Um salto grande em relação ao último quadro bom é
        // absorvido (a pose continua de onde estava); movimento real continua valendo a partir daí.
        if lostSinceGood && haveRaw {
            // A velocidade de antes da perda não vale mais (não prever com ela).
            vel = .zero; velI = .zero
            let jump = (raw + rebase) - lastRaw
            if jump.length > Self.relocalizationJump {
                rebase = rebase - jump
                relocalizations += 1
            }
        }
        lostSinceGood = false
        raw = raw + rebase

        // Alinhamento de yaw entre o mundo do AR e o do giroscópio.
        let wf = HeadFrames.arForward(zColumn: cameraZColumn)
        if angSpeed < Self.yawGateSpeed && hypot(wf.fx, wf.fy) > 0.4 && hypot(imuForward.fx, imuForward.fy) > 0.4 {
            let delta = HeadFrames.wrap(atan2(imuForward.fx, imuForward.fy) - atan2(wf.fx, wf.fy))
            if !yawInit { yawOff = delta; yawInit = true } else { yawOff += Self.yawFollow * HeadFrames.wrap(delta - yawOff) }
        }

        // Velocidade (para prever a posição durante o atraso da câmera).
        if haveRaw {
            let dt = arrivalTime - arrival
            if dt > 0.005 && dt < 0.25 {
                let d = (raw - lastRaw) * (1 / dt)
                vel = Vec3(Self.clampSpeed(0.5 * vel.x + 0.5 * d.x), Self.clampSpeed(0.5 * vel.y + 0.5 * d.y),
                           Self.clampSpeed(0.5 * vel.z + 0.5 * d.z))
            }
        }
        velI = (velI + vel) * 0.5                     // o AR corrige a velocidade do acelerômetro
        lastRaw = raw
        arrival = arrivalTime
        haveRaw = true
        if !posInit { posS = raw; posInit = true; lastSmoothTime = arrivalTime }
        if !haveRaw0 || needP0 { raw0 = raw; haveRaw0 = true; needP0 = false }
    }

    /// Aceleração linear (sem gravidade) já no mundo do giroscópio, em m/s². Só altera a velocidade da previsão.
    public mutating func ingestAcceleration(world a: Vec3, dt rawDt: Double) {
        guard useAccelerometer, a.isFinite, rawDt.isFinite else { return }
        let dt = min(max(rawDt, 0.001), 0.05)
        var acc = a
        if acc.x * acc.x + acc.y * acc.y + acc.z * acc.z < Self.accelNoise * Self.accelNoise { acc = .zero }
        // mundo do giroscópio → raw do AR: girar por yawOff
        let c = cos(yawOff), s = sin(yawOff)
        let rx = acc.x * c - acc.y * s, ry = acc.x * s + acc.y * c
        let leak = 1 - Self.accelLeak * dt
        velI = Vec3(Self.clampSpeed((velI.x + rx * dt) * leak), Self.clampSpeed((velI.y + ry * dt) * leak),
                    Self.clampSpeed((velI.z + acc.z * dt) * leak))
    }

    /// Recentralizar: a posição atual vira a origem (ou o próximo quadro, se ainda não há nenhum).
    public mutating func recenter() {
        if haveRaw { raw0 = lastRaw; haveRaw0 = true; needP0 = false } else { needP0 = true }
    }

    /// Esquece tudo (sessão do AR reiniciada ou modo trocado).
    public mutating func reset() {
        let accel = useAccelerometer
        self = PositionTracker()
        useAccelerometer = accel
    }

    /// A posição pode ser enviada como MEDIDA? Só com quadro bom recente e referência definida.
    public func isFresh(now: Double) -> Bool {
        haveRaw && haveRaw0 && !lostSinceGood && now - arrival <= Self.staleAfter
    }

    /// Posição da cabeça no SteamVR (m, relativa ao recentro) no instante `now`, ou nil se não há medida válida.
    /// `heading0` = rumo do recentro (rad).
    /// `cameraSync` = modo câmera da Sala VR: sem previsão e sem suavização, a posição do último quadro (como
    /// `VrRenderer.updateHead` com `syncPass`: "mantém a janela colada ao vídeo").
    public mutating func sample(now: Double, heading0: Double, cameraSync: Bool = false) -> Vec3? {
        guard isFresh(now: now) else { return nil }
        let age = cameraSync ? 0 : min(max((now - arrival) + cameraLatency * Self.latencyWeight, 0), Self.maxAge)
        let v = useAccelerometer ? velI : vel
        let target = lastRaw + v * age
        let dt = max(0, now - lastSmoothTime)
        lastSmoothTime = now
        // 50% por quadro de 60 Hz ⇒ fração por dt = 1 − 0,5^(dt·60)
        let alpha = 1 - pow(1 - Self.smoothingAt60Hz, min(dt, 0.1) * 60)
        posS = cameraSync ? target : posS + (target - posS) * alpha
        let d = posS - raw0
        let a = heading0 - yawOff
        let c = cos(a), s = sin(a)
        let scene = Vec3(Self.clamp(d.x * c - d.y * s, Self.boxX),
                         Self.clamp(d.x * s + d.y * c, Self.boxForward),
                         Self.clamp(d.z, Self.boxUp))
        return HeadFrames.sceneToSteamVR(scene)
    }

    static func clampSpeed(_ v: Double) -> Double { min(max(v, -maxSpeed), maxSpeed) }
    static func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(max(v, r.lowerBound), r.upperBound) }
}
