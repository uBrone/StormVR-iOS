import Foundation

/// Textos e regras do despareamento (revisão da Fase 3, item 7). Separa o que acontece NO PC (revogação remota) do que
/// acontece NESTE celular (apagar o certificado fixado). Ver docs/ios/historico/PHASE_3_REVIEW.md.
public enum PairingGuidance {
    /// Caminho no painel do Apollo 0.4.6 (rótulos de `src_assets/common/assets/web/public/assets/locale/pt_BR.json`).
    public static let apolloPanelPath = "painel do Apollo (https://localhost:47990) > Pareamento por PIN > Gerenciamento de Dispositivos"

    /// O certificado local só é apagado quando o PC comprovadamente não reconhece mais o celular. Se o certificado do PC
    /// mudou, o antigo fica até um novo pareamento por PIN: o app nunca aceita o novo sozinho.
    public static func clearsLocalPairing(_ o: NvHTTPClient.UnpairOutcome) -> Bool {
        switch o {
        case .revoked, .notPairedOnServer: return true
        default: return false
        }
    }

    public static func unpairMessage(_ o: NvHTTPClient.UnpairOutcome, deviceName: String) -> String {
        switch o {
        case .revoked:
            return "O PC confirmou: este celular foi despareado lá."
        case .notPairedOnServer:
            return "O PC já não reconhecia este celular (nada a revogar no PC)."
        case .unsupportedByServer, .stillPaired:
            return "Este PC não aceita despareamento pelo celular (o Apollo e o Sunshine não têm essa função). "
                + "O celular continua pareado. Para revogar o acesso, no PC abra o \(apolloPanelPath) e apague o aparelho "
                + "com o nome que você deu ao parear (o celular se apresenta como \(deviceName)). "
                + "Para só esquecer o PC neste celular, use \"Apagar pareamento só neste celular\"."
        case .serverCertificateChanged:
            return "O certificado deste PC mudou (Apollo reinstalado, configuração apagada ou outro PC neste IP). "
                + "Não há conexão confiável para revogar nada. Nada foi alterado; pareie de novo se foi você quem mudou o PC."
        case .noLocalPairing:
            return "Este celular não tem pareamento salvo com esse PC."
        case .failed(let why):
            return "Não deu para falar com o PC: \(why). Nada foi alterado."
        }
    }

    /// Por que o PC aparece "não pareado" mesmo com pareamento salvo neste celular.
    public static func trustWarning(_ t: NvHTTPClient.PinnedTrust) -> String {
        switch t {
        case .serverCertificateChanged:
            return "O certificado deste PC mudou (Apollo reinstalado, configuração apagada ou outro PC neste IP). "
                + "O celular não aceitou o certificado novo. Se foi você, pareie de novo."
        case .clientNotRecognized:
            return "O PC não reconhece mais este celular (aparelho apagado no painel do Apollo ou estado do Apollo perdido). Pareie de novo."
        case .verified, .notPinned:
            return "O PC não confirma o pareamento deste celular. Pareie de novo."
        }
    }
}
