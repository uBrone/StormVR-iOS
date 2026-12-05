import Foundation

/// Preferências do app. Mesmas chaves, tipos e valores padrão do Android
/// (`Prefs.kt`, SharedPreferences "stormvr"), para manter a paridade 1:1.
/// As chaves entram com cada funcionalidade portada.
public final class StormSettings {
    public static let suiteName = "stormvr"

    enum Key {
        static let host = "host"            // Prefs.kt:8   padrão ""
        static let port = "port"            // Prefs.kt:11  padrão 5556 (KBT_PORT_HEAD)
        static let rate = "rate"            // Prefs.kt:14  padrão 120 (Hz da cabeça)
        static let sixDof = "sixdof"        // Prefs.kt:23  padrão false
        static let orient = "orient"        // Prefs.kt:17  1 = topo à esquerda, 2 = topo à direita (padrão; 0 = padrão)
        static let deviceId = "deviceId"    // Prefs.kt:53  aleatório, persistido
        // Sala VR (VrRoomActivity.loadPrefs/savePrefs, 180-224)
        static let handScale = "hscale"     // padrão 1,0, limitado a 0,3..3
        static let handFps = "handfps"      // padrão 30, limitado a 10..60
        static let pcPos = "pcpos"          // padrão true: enviar a posição das mãos ao PC
        static let pcPinch = "pcpinch"      // padrão true: enviar a pinça ao PC
        // Só iOS (no Android ficam em memória durante a sessão: VrState.handsOn/twoHands)
        static let handsOn = "ios.handson"
        static let twoHands = "ios.twohands"
    }

    public static let defaultPort = 5556
    public static let defaultRateHz = 120

    private let defaults: UserDefaults

    public init(defaults: UserDefaults? = UserDefaults(suiteName: StormSettings.suiteName)) {
        self.defaults = defaults ?? .standard
    }

    public var host: String {
        get { defaults.string(forKey: Key.host) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.host) }
    }

    /// Porta da CABEÇA no PC (a única porta configurável no Android; mãos 5557 e controles 5555/5558 são fixas).
    public var port: Int {
        get { defaults.object(forKey: Key.port) == nil ? StormSettings.defaultPort : defaults.integer(forKey: Key.port) }
        set { defaults.set(newValue, forKey: Key.port) }
    }

    /// Taxa da cabeça em Hz. O PoseSender limita a 20..500 e a Sala VR a 50..120 no uso (PoseSender.kt:53, VrRoomActivity.kt:290).
    public var rateHz: Int {
        get { defaults.object(forKey: Key.rate) == nil ? StormSettings.defaultRateHz : defaults.integer(forKey: Key.rate) }
        set { defaults.set(newValue, forKey: Key.rate) }
    }

    /// Lado do topo do celular no headset (Prefs.orientation): 1 = esquerda, 2 = direita. 0/ausente = 2; fora da faixa é
    /// limitado a 1..2, como `coerceIn(1, 2)`.
    public var orientation: Int {
        get {
            let v = defaults.integer(forKey: Key.orient)
            return v == 0 ? 2 : min(max(v, 1), 2)
        }
        set { defaults.set(newValue, forKey: Key.orient) }
    }

    public var sixDof: Bool {
        get { defaults.bool(forKey: Key.sixDof) }
        set { defaults.set(newValue, forKey: Key.sixDof) }
    }

    public var handScale: Float {
        get { defaults.object(forKey: Key.handScale) == nil ? 1 : min(max(defaults.float(forKey: Key.handScale), 0.3), 3) }
        set { defaults.set(min(max(newValue, 0.3), 3), forKey: Key.handScale) }
    }

    public var handMaxFps: Int {
        get { defaults.object(forKey: Key.handFps) == nil ? 30 : min(max(defaults.integer(forKey: Key.handFps), 10), 60) }
        set { defaults.set(min(max(newValue, 10), 60), forKey: Key.handFps) }
    }

    public var sendHandPos: Bool {
        get { defaults.object(forKey: Key.pcPos) == nil ? true : defaults.bool(forKey: Key.pcPos) }
        set { defaults.set(newValue, forKey: Key.pcPos) }
    }

    public var sendHandPinch: Bool {
        get { defaults.object(forKey: Key.pcPinch) == nil ? true : defaults.bool(forKey: Key.pcPinch) }
        set { defaults.set(newValue, forKey: Key.pcPinch) }
    }

    public var handsOn: Bool {
        get { defaults.bool(forKey: Key.handsOn) }
        set { defaults.set(newValue, forKey: Key.handsOn) }
    }

    // Extras do 3DoF (Prefs.kt: leanon, leancm, baroon, barogain, extrassteam)
    public var leanOn: Bool { get { defaults.bool(forKey: "leanon") } set { defaults.set(newValue, forKey: "leanon") } }
    public var leanCm: Int {
        get { defaults.object(forKey: "leancm") == nil ? 20 : min(max(defaults.integer(forKey: "leancm"), 2), 60) }
        set { defaults.set(min(max(newValue, 2), 60), forKey: "leancm") }
    }
    public var baroOn: Bool { get { defaults.bool(forKey: "baroon") } set { defaults.set(newValue, forKey: "baroon") } }
    public var baroGain: Float {
        get { defaults.object(forKey: "barogain") == nil ? 1 : min(max(defaults.float(forKey: "barogain"), 0.3), 3) }
        set { defaults.set(min(max(newValue, 0.3), 3), forKey: "barogain") }
    }
    /// "StormSaber: cabeça fixa (ignorar o 3DoF)" (`Prefs.saberLookFixed`, chave `saberfixed`, padrão desligado).
    public var saberLookFixed: Bool {
        get { defaults.bool(forKey: "saberfixed") }
        set { defaults.set(newValue, forKey: "saberfixed") }
    }

    public var extrasToSteam: Bool {
        get { defaults.object(forKey: "extrassteam") == nil ? true : defaults.bool(forKey: "extrassteam") }
        set { defaults.set(newValue, forKey: "extrassteam") }
    }

    /// Padrão do Android: uma mão (`twoHands = false`).
    public var twoHands: Bool {
        get { defaults.bool(forKey: Key.twoHands) }
        set { defaults.set(newValue, forKey: Key.twoHands) }
    }

    /// Id estável do celular nos pacotes de cabeça/mãos. Criado na primeira leitura e persistido (Prefs.kt:53-58).
    /// Guardado como Int32 (o `getInt` do Android), exposto como o u32 do fio.
    public var deviceId: UInt32 {
        let stored = Int32(truncatingIfNeeded: defaults.integer(forKey: Key.deviceId))
        if stored != 0 { return UInt32(bitPattern: stored) }
        let id = PcIdentity.makeDeviceId()
        defaults.set(Int(Int32(bitPattern: id)), forKey: Key.deviceId)
        return id
    }
}
