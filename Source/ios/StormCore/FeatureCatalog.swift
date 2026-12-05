import Foundation

/// Estado real de cada funcionalidade no app iOS. A interface usa isto para NUNCA
/// apresentar como funcionando algo que ainda não foi portado.
public enum FeatureAvailability: Equatable {
    /// Implementada e utilizável nesta versão.
    case available
    /// Existe no app Android; será portada na fase indicada (docs/ios/ROADMAP.md).
    case notYetPorted(phase: Int)
    /// Parte já portada e utilizável (`ready`); o restante chega na fase indicada. A tela abre, mas deixa claro o que falta.
    case partial(ready: String, remainingPhase: Int)
    /// Depende de algo que o iOS não oferece (docs/ios/LIMITATIONS.md).
    case unsupportedOnIOS(reason: String)

    /// Totalmente disponível.
    public var isAvailable: Bool { self == .available }
    /// Tem alguma parte real utilizável (disponível ou parcial).
    public var isUsable: Bool {
        if case .partial = self { return true }
        return isAvailable
    }

    public var label: String {
        switch self {
        case .available: return "Disponível"
        case .notYetPorted(let phase): return "Indisponível — chega na Fase \(phase)"
        case let .partial(ready, phase): return "Parcial: \(ready). O restante chega na Fase \(phase)"
        case .unsupportedOnIOS: return "Não suportado no iOS"
        }
    }
}

/// Uma funcionalidade do StormVR, com o identificador da matriz docs/ios/FEATURE_PARITY.md.
public struct Feature: Identifiable, Equatable {
    public let id: String
    public let emoji: String
    public let title: String
    public let subtitle: String
    public let availability: FeatureAvailability

    public init(id: String, emoji: String, title: String, subtitle: String, availability: FeatureAvailability) {
        self.id = id; self.emoji = emoji; self.title = title; self.subtitle = subtitle; self.availability = availability
    }
}

public enum FeatureCatalog {
    /// Atalhos da tela inicial, na mesma ordem e com os mesmos textos do Android
    /// (MainActivity.kt:96-104). IDs e fases: docs/ios/FEATURE_PARITY.md e ROADMAP.md.
    public static let homeTiles: [Feature] = [
        Feature(id: "F-UI-02", emoji: "🥽", title: "Sala VR", subtitle: "navegador, TV e mãos",
                availability: .partial(ready: "Home da telona com navegador, Moonlight e StormSaber, mãos, controles, teclado, barra, passthrough e gamepad", remainingPhase: 8)),
        Feature(id: "F-SAB-04", emoji: "⚔️", title: "StormSaber", subtitle: "jogo de sabres",
                availability: .partial(ready: "jogo completo com os dedos ou controles ESP32/celular como sabres, importação de músicas, paredes e resultado; também dentro da telona da Sala", remainingPhase: 8)),
        Feature(id: "F-CTL-04", emoji: "🕹", title: "Modo controle", subtitle: "este celular vira controle",
                availability: .partial(ready: "controle 3DoF com botões na tela, analógico, gamepad e eixos", remainingPhase: 8)),
        Feature(id: "F-ML-01", emoji: "📺", title: "Moonlight", subtitle: "espelhar o PC",
                availability: .available),
        Feature(id: "F-AND-01", emoji: "📱", title: "Aplicativos", subtitle: "apps do Android na TV",
                availability: .unsupportedOnIOS(reason: "O iOS não permite abrir outros apps dentro de uma tela virtual (sem VirtualDisplay, Shizuku ou root). Ver docs/ios/LIMITATIONS.md.")),
        Feature(id: "F-CTL-07", emoji: "🎮", title: "Gamepad", subtitle: "mapear botões",
                availability: .available),
    ]

    /// Botão "Iniciar rastreamento" da tela inicial (MainActivity.kt:136-152).
    /// 3DoF = envio da cabeça ao SteamVR; 6DoF = sala em modo "só rastreamento".
    public static let headTracking3DoF = Feature(id: "F-PC-01", emoji: "🧭", title: "Rastreamento 3DoF",
                                                 subtitle: "só rotação pelo giroscópio", availability: .available)
    public static let headTracking6DoF = Feature(id: "F-PC-03", emoji: "📍", title: "Rastreamento 6DoF",
                                                 subtitle: "posição + rotação + mãos pela câmera",
                                                 availability: .available)

    /// Abas de configurações do Android (SettingsActivity.kt:31-38), item F-UI-04.
    public static let settingsTabs: [Feature] = [
        Feature(id: "F-UI-04/headset", emoji: "🎧", title: "Headset", subtitle: "posição do celular, lentes, IPD",
                availability: .available),
        Feature(id: "F-UI-04/sala", emoji: "🥽", title: "Sala VR", subtitle: "ambiente, tela, mãos",
                availability: .available),
        Feature(id: "F-UI-04/controles", emoji: "🕹", title: "Controles", subtitle: "ESP32, Bluetooth, gamepad",
                availability: .available),
        Feature(id: "F-CTL-11", emoji: "✒️", title: "S Pen", subtitle: "caneta Samsung",
                availability: .unsupportedOnIOS(reason: "O SDK S Pen Remote é exclusivo de aparelhos Samsung Android.")),
        Feature(id: "F-UI-04/moonlight", emoji: "📺", title: "Moonlight", subtitle: "resolução, FPS, bitrate",
                availability: .available),
        Feature(id: "F-UI-05", emoji: "💜", title: "Apoie e redes", subtitle: "LivePix e redes do criador",
                availability: .available),
        Feature(id: "F-AND-02", emoji: "🔐", title: "Shizuku", subtitle: "permissões avançadas do Android",
                availability: .unsupportedOnIOS(reason: "Shizuku é um serviço exclusivo do Android.")),
    ]

    /// Diagnóstico da conexão com o driver SteamVR (Fase 3): pacotes de teste SINTÉTICOS, contadores e respostas.
    public static let pcLinkDiagnostics = Feature(id: "F-PC-DIAG", emoji: "📡", title: "Teste de conexão com o SteamVR",
                                                  subtitle: "pacotes de teste para o driver, sem rastreamento",
                                                  availability: .available)

    /// Todos os itens exibidos pela interface (usado pelos testes de consistência).
    public static var all: [Feature] { homeTiles + [headTracking3DoF, headTracking6DoF, pcLinkDiagnostics] + settingsTabs }
}
