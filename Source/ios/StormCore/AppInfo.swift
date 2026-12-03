import Foundation

/// Informações de versão e build gravadas no Info.plist pelo project.yml / CI.
/// Nada aqui é inventado: valores ausentes aparecem como "desconhecido".
public struct AppInfo: Equatable {
    public let version: String
    public let build: String
    public let gitCommit: String
    public let buildDate: String
    public let buildKind: String
    public let sourceURL: String
    public let upstreamVersion: String
    public let bundleIdentifier: String

    public static let unknown = "desconhecido"

    public init(bundle: Bundle = .main) {
        self.init(dictionary: bundle.infoDictionary ?? [:])
    }

    public init(dictionary info: [String: Any]) {
        func value(_ key: String) -> String {
            guard let s = info[key] as? String else { return AppInfo.unknown }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            // Variáveis de build não substituídas ($(FOO)) contam como ausentes.
            return (t.isEmpty || t.hasPrefix("$(")) ? AppInfo.unknown : t
        }
        version = value("CFBundleShortVersionString")
        build = value("CFBundleVersion")
        gitCommit = value("StormVRGitCommit")
        buildDate = value("StormVRBuildDate")
        buildKind = value("StormVRBuildKind")
        sourceURL = value("StormVRSourceURL")
        upstreamVersion = value("StormVRUpstreamVersion")
        bundleIdentifier = value("CFBundleIdentifier")
    }

    /// Commit abreviado (12 caracteres) para exibição.
    public var shortCommit: String {
        gitCommit == AppInfo.unknown ? gitCommit : String(gitCommit.prefix(12))
    }
}
