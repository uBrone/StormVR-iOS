import SwiftUI
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: RootView())
        window.overrideUserInterfaceStyle = .dark
        window.tintColor = UIColor(Theme.accent)
        window.makeKeyAndVisible()
        self.window = window
    }
}

/// Navegação principal: pilha com a tela inicial na raiz.
struct RootView: View {
    var body: some View {
        NavigationView {
            HomeView()
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }
}
