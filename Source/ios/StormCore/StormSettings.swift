import Foundation

/// Preferências do app. Mesmas chaves, tipos e valores padrão do Android
/// (`Prefs.kt`, SharedPreferences "stormvr"), para manter a paridade 1:1.
/// Fase 2: só as chaves usadas pela tela inicial. As demais entram com cada funcionalidade.
public final class StormSettings {
    public static let suiteName = "stormvr"

    enum Key {
        static let host = "host"        // Prefs.kt:8   padrão ""
        static let port = "port"        // Prefs.kt:11  padrão 5556 (KBT_PORT_HEAD)
        static let sixDof = "sixdof"    // Prefs.kt:23  padrão false
    }

    public static let defaultPort = 5556

    private let defaults: UserDefaults

    public init(defaults: UserDefaults? = UserDefaults(suiteName: StormSettings.suiteName)) {
        self.defaults = defaults ?? .standard
    }

    public var host: String {
        get { defaults.string(forKey: Key.host) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.host) }
    }

    public var port: Int {
        get { defaults.object(forKey: Key.port) == nil ? StormSettings.defaultPort : defaults.integer(forKey: Key.port) }
        set { defaults.set(newValue, forKey: Key.port) }
    }

    public var sixDof: Bool {
        get { defaults.bool(forKey: Key.sixDof) }
        set { defaults.set(newValue, forKey: Key.sixDof) }
    }
}
