import Foundation
import StormNative

/// Consultas reais às bibliotecas nativas compiladas para iOS (ThirdParty/build_native.sh).
/// Fase 2: só prova que as bibliotecas estão ligadas ao app. O streaming é da Fase 6.
public enum NativeLibraries {
    /// Parâmetros de lançamento do moonlight-common-c ("&corever=1" no fork Apollo do StormVR).
    public static var moonlightLaunchQuery: String { String(cString: storm_native_moonlight_launch_query()) }
    /// Ex.: "libopus 1.5.2".
    public static var opusVersion: String { String(cString: storm_native_opus_version()) }
    /// Ex.: "OpenSSL 3.5.10 ...".
    public static var openSSLVersion: String { String(cString: storm_native_openssl_version()) }
    /// Tamanhos e constantes das structs do protocol.h original.
    public static var protocolInfo: StormProtocolInfo { storm_native_protocol_info() }
}
