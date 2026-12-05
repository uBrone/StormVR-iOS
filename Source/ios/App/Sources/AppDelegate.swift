import StormTracking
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

/// Máscara de orientação atual. As telas comuns ficam em retrato, como MainActivity/SettingsActivity no Android; a
/// visualização estéreo (Fase 4) trava na paisagem do lado em que o celular fica no headset (sem rotação automática).
enum OrientationLock {
    static var current: UIInterfaceOrientationMask = .portrait

    /// Topo do celular à direita = `UIInterfaceOrientation.landscapeLeft` (botão/borda inferior à esquerda); topo à
    /// esquerda = `.landscapeRight`.
    static func mask(for l: HeadsetLandscape) -> UIInterfaceOrientationMask {
        l == .topRight ? .landscapeLeft : .landscapeRight
    }

    static func orientation(for mask: UIInterfaceOrientationMask) -> UIInterfaceOrientation {
        if mask == .landscapeLeft { return .landscapeLeft }
        if mask == .landscapeRight || mask == .landscape { return .landscapeRight }
        return .portrait
    }

    /// Troca a máscara e pede ao sistema para girar agora.
    static func set(_ mask: UIInterfaceOrientationMask) {
        current = mask
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if #available(iOS 16.0, *) {
            scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        } else {
            UIDevice.current.setValue(orientation(for: mask).rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}
