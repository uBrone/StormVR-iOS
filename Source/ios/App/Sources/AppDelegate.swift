import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    /// Orientação por tela, como no AndroidManifest (telas comuns em retrato; VR em paisagem).
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.current
    }
}

/// Máscara de orientação atual. As telas da Fase 2 são todas em retrato, como
/// MainActivity/SettingsActivity no Android; as telas VR (Fases 4+) usarão paisagem.
enum OrientationLock {
    static var current: UIInterfaceOrientationMask = .portrait
}
