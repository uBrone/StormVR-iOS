import Foundation

/// Cliente HTTP/HTTPS do GameStream/Apollo: porte de `NvHTTP.java` (moonlightcore, fork Artemis/Apollo).
/// Cada método indica o original. Portas: HTTP 47989 fixa; HTTPS a do `HttpsPort` do serverinfo (padrão 47984).
public final class NvHTTPClient {
    public static let defaultHTTPPort = 47989
    public static let shortConnectTimeout: TimeInterval = 3.0     // SHORT_CONNECTION_TIMEOUT
    public static let longConnectTimeout: TimeInterval = 5.0      // LONG_CONNECTION_TIMEOUT
    public static let readTimeout: TimeInterval = 7.0             // READ_TIMEOUT

    public let host: String
    public let httpPort: Int
    public let uniqueId: String
    public let deviceName: String
    public private(set) var httpsPort: Int
    /// Certificado do servidor fixado (DER). Definido pelo pareamento ou carregado do armazenamento.
    public var pinnedServerCertDER: [UInt8]?

    /// O que o último `serverInfo` descobriu sobre o pareamento deste celular com o PC.
    public enum PinnedTrust: Equatable {
        /// Sem certificado fixado: o serverinfo foi por HTTP e não diz nada sobre este celular.
        case notPinned
        /// HTTPS com o certificado fixado aceito e o celular reconhecido.
        case verified
        /// O PC apresentou OUTRO certificado (Apollo reinstalado, configuração apagada ou outro PC no mesmo IP).
        /// O certificado novo NÃO é aceito; só um pareamento por PIN troca o fixado.
        case serverCertificateChanged
        /// O certificado do PC bate, mas o PC respondeu 401: ele não reconhece mais este celular
        /// (removido no painel do Apollo ou estado do Apollo apagado).
        case clientNotRecognized
    }

    public private(set) var lastTrust: PinnedTrust = .notPinned

    private let identity: ClientIdentity
    private let transport: NvTransport

    public init(host: String, httpPort: Int = NvHTTPClient.defaultHTTPPort, httpsPort: Int = 0, uniqueId: String,
                deviceName: String = NvHTTPClient.deviceModel(), identity: ClientIdentity, pinnedServerCertDER: [UInt8]?,
                transport: NvTransport = NWHTTPTransport()) {
        // Endereço IPv4 mapeado em IPv6 ("::ffff:1.2.3.4") vira IPv4, como em NvHTTP.java:216-226.
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.lowercased().hasPrefix("::ffff:"), h.contains(".") { h = String(h.dropFirst(7)) }
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        self.host = h
        self.httpPort = httpPort
        self.httpsPort = httpsPort
        self.uniqueId = uniqueId
        self.deviceName = deviceName
        self.identity = identity
        self.pinnedServerCertDER = pinnedServerCertDER
        self.transport = transport
    }

    /// `DeviceUtils.getModel()`: modelo sem espaços. No iOS, o identificador de hardware (ex.: "iPhone12,8").
    public static func deviceModel() -> String {
        var u = utsname()
        uname(&u)
        let s = withUnsafeBytes(of: &u.machine) { b in String(decoding: b.prefix(while: { $0 != 0 }), as: UTF8.self) }
        return s.replacingOccurrences(of: " ", with: "")
    }

    // MARK: transporte

    private func tlsContext() throws -> NvTLSContext {
        NvTLSContext(identity: try identity.secIdentity(), pinnedServerCertDER: pinnedServerCertDER)
    }

    private func get(_ scheme: NvRequest.Scheme, _ path: String, query: String? = nil, connectTimeout: TimeInterval,
                     readTimeout: TimeInterval?) async throws -> HTTPWire.Response {
        let port = scheme == .http ? httpPort : httpsPort
        let target = HTTPWire.target(path: path, query: query, deviceName: deviceName, uniqueId: uniqueId)
        let req = NvRequest(scheme: scheme, host: host, port: port, target: target, connectTimeout: connectTimeout, readTimeout: readTimeout)
        let tls: NvTLSContext? = try scheme == .https ? tlsContext() : nil
        let resp = try await transport.perform(req, tls: tls)
        // NvHTTP.openHttpConnection: 2xx segue; 404 vira FileNotFound; o resto, HostHttpResponseException.
        guard (200...299).contains(resp.status) else {
            if resp.status == 404 { throw NvHTTPError.notFound("/" + path) }
            throw NvHTTPError.hostResponse(code: resp.status, message: resp.reason)
        }
        return resp
    }

    private func getString(_ scheme: NvRequest.Scheme, _ path: String, query: String? = nil, connectTimeout: TimeInterval,
                           readTimeout: TimeInterval?) async throws -> String {
        String(decoding: try await get(scheme, path, query: query, connectTimeout: connectTimeout, readTimeout: readTimeout).body, as: UTF8.self)
    }

    /// `getHttpsUrl`: descobre a porta HTTPS pelo serverinfo HTTP se ainda não for conhecida.
    private func ensureHttpsPort(likelyOnline: Bool) async throws {
        if httpsPort != 0 { return }
        let xml = try await getString(.http, "serverinfo", connectTimeout: likelyOnline ? Self.longConnectTimeout : Self.shortConnectTimeout,
                                      readTimeout: Self.readTimeout)
        httpsPort = (try? NvXML(xml).string("HttpsPort")).flatMap { Int32($0).map(Int.init) } ?? ServerInfo.defaultHttpsPort
    }

    // MARK: serverinfo

    /// `getServerInfo`: com certificado fixado usa HTTPS; se o certificado não bater ou vier 401, cai para HTTP
    /// (o PC aparece como não pareado e o usuário pode parear de novo). Sem certificado, HTTP.
    public func serverInfo(likelyOnline: Bool = true) async throws -> ServerInfo {
        try ServerInfo(xml: try await serverInfoXML(likelyOnline: likelyOnline))
    }

    public func serverInfoXML(likelyOnline: Bool = true) async throws -> String {
        let ct = likelyOnline ? Self.longConnectTimeout : Self.shortConnectTimeout
        if pinnedServerCertDER != nil {
            do {
                try await ensureHttpsPort(likelyOnline: likelyOnline)
                let resp = try await getString(.https, "serverinfo", connectTimeout: ct, readTimeout: Self.readTimeout)
                _ = try NvXML(resp).required("appversion")      // lança hostResponse se status_code != 200
                lastTrust = .verified
                return resp
            } catch NvHTTPError.certificateMismatch {
                lastTrust = .serverCertificateChanged
                return try await getString(.http, "serverinfo", connectTimeout: ct, readTimeout: Self.readTimeout)
            } catch NvHTTPError.hostResponse(let code, _) where code == 401 {
                lastTrust = .clientNotRecognized
                return try await getString(.http, "serverinfo", connectTimeout: ct, readTimeout: Self.readTimeout)
            }
        }
        lastTrust = .notPinned
        return try await getString(.http, "serverinfo", connectTimeout: ct, readTimeout: Self.readTimeout)
    }

    // MARK: applist / appasset

    /// `getAppList` (HTTPS, exige pareamento).
    public func appList() async throws -> [NvApp] {
        try await ensureHttpsPort(likelyOnline: true)
        let r = try await get(.https, "applist", connectTimeout: Self.longConnectTimeout, readTimeout: Self.readTimeout)
        return try NvXML.appList(r.body)
    }

    /// `getBoxArt`: `appasset?appid=<id>&AssetType=2&AssetIdx=0` (HTTPS). Devolve os bytes da imagem (PNG no Sunshine/Apollo).
    public func boxArt(appId: Int) async throws -> Data {
        try await ensureHttpsPort(likelyOnline: true)
        let r = try await get(.https, "appasset", query: "appid=\(appId)&AssetType=2&AssetIdx=0",
                              connectTimeout: Self.longConnectTimeout, readTimeout: Self.readTimeout)
        return r.body
    }

    // MARK: pareamento (usado pelo PairingManager)

    /// `executePairingCommand` (HTTP): `pair?updateState=1&<args>`. Sem tempo de leitura no getservercert,
    /// porque o servidor só responde depois que o usuário digita o PIN.
    func pairingCommand(_ args: String, enableReadTimeout: Bool) async throws -> String {
        try await getString(.http, "pair", query: "updateState=1&" + args, connectTimeout: Self.longConnectTimeout,
                            readTimeout: enableReadTimeout ? Self.readTimeout : nil)
    }

    /// `executePairingChallenge` (HTTPS): `pair?updateState=1&phrase=pairchallenge`.
    func pairingChallenge() async throws -> String {
        try await ensureHttpsPort(likelyOnline: true)
        return try await getString(.https, "pair", query: "updateState=1&phrase=pairchallenge",
                                   connectTimeout: Self.longConnectTimeout, readTimeout: Self.readTimeout)
    }

    /// `unpair` (HTTP). O Apollo e o Sunshine atuais NÃO têm esse endpoint (404): lá só o painel do PC revoga um aparelho.
    public func unpair() async throws {
        _ = try await getString(.http, "unpair", connectTimeout: Self.longConnectTimeout, readTimeout: Self.readTimeout)
    }

    /// Resultado de pedir ao PC para esquecer este celular.
    public enum UnpairOutcome: Equatable {
        /// O PC confirmou: depois do `/unpair`, o serverinfo HTTPS já não reconhece o celular.
        case revoked
        /// O PC já não reconhecia este celular; não havia o que revogar lá.
        case notPairedOnServer
        /// O servidor não tem `/unpair` (HTTP 404: Apollo e Sunshine atuais). Só o painel do PC revoga.
        case unsupportedByServer
        /// O `/unpair` respondeu, mas o PC continua reconhecendo o celular.
        case stillPaired
        /// O certificado do PC mudou: não há canal confiável para revogar nada.
        case serverCertificateChanged
        /// Sem certificado fixado neste celular: não dá para saber se o PC lembra dele.
        case noLocalPairing
        /// Falha de rede ou resposta inesperada. Nada mudou.
        case failed(String)
    }

    /// Revogação remota como `PcView.doUnpair` do Moonlight oficial: confere o estado, pede `/unpair` e confere de
    /// novo. Não apaga nada neste celular (isso é decisão de quem chama, conforme o resultado).
    public func revokeThisClient() async -> UnpairOutcome {
        guard pinnedServerCertDER != nil else { return .noLocalPairing }
        do {
            let before = try await serverInfo()
            switch lastTrust {
            case .serverCertificateChanged: return .serverCertificateChanged
            case .clientNotRecognized: return .notPairedOnServer
            default: break
            }
            guard before.pairStatus else { return .notPairedOnServer }
            do {
                try await unpair()
            } catch NvHTTPError.notFound(_) {
                return .unsupportedByServer
            }
            let after = try await serverInfo()
            return after.pairStatus ? .stillPaired : .revoked
        } catch {
            return .failed((error as? NvHTTPError)?.description ?? "\(error)")
        }
    }

    // MARK: launch / resume / cancel (preparados; o streaming em si é da Fase 6)

    /// `launchApp(context, verb, ...)`: HTTPS, sem tempo de leitura. Devolve a URL RTSP (`sessionUrl0`) quando o
    /// servidor aceita, ou `nil` quando ele responde `gamesession`/`resume` = 0.
    public func launch(_ verb: LaunchParameters.Verb, _ p: LaunchParameters) async throws -> LaunchResult {
        try await ensureHttpsPort(likelyOnline: true)
        let xml = try await getString(.https, verb.rawValue, query: p.query(nvidiaServer: false),
                                      connectTimeout: Self.longConnectTimeout, readTimeout: nil)
        return try LaunchResult(verb: verb, xml: xml)
    }

    /// `quitApp`: HTTPS `cancel`. `false` se o servidor respondeu cancel=0; lança 599 se outro cliente ainda transmite.
    public func cancel() async throws -> Bool {
        try await ensureHttpsPort(likelyOnline: true)
        let xml = try await getString(.https, "cancel", connectTimeout: Self.longConnectTimeout, readTimeout: nil)
        if try NvXML(xml).required("cancel") == "0" { return false }
        if try await serverInfo().currentGame != 0 { throw NvHTTPError.hostResponse(code: 599, message: "") }
        return true
    }
}

/// Parâmetros de `launch`/`resume` (NvHTTP.java:849-893), com os valores fixos do StormVR (MoonlightSession.java:63-77).
public struct LaunchParameters: Equatable {
    public enum Verb: String { case launch, resume }

    public var appId: Int
    public var appUUID: String?
    public var width: Int
    public var height: Int
    public var fps: Float
    public var scaleFactor = 100                  // setResolutionScaleFactor(100)
    public var sops = true                        // setEnableSops(true)
    public var riKey: [UInt8]                     // AES-128 aleatória (generateRiAesKey)
    public var riKeyId: Int32                     // generateRiKeyId
    public var hdr = false                        // enableHdr = false
    public var virtualDisplay = false             // setVirtualDisplay(false)
    public var localAudio: Bool                   // enableLocalAudioPlayback(st.localAudio())
    public var surroundAudioInfo = 0x3 << 16 | 2  // AUDIO_CONFIGURATION_STEREO: channelMask 0x3, 2 canais
    public var gamepadMask = 0                    // setAttachedGamepadMask(0)
    public var persistGamepads = true             // setPersistGamepadsAfterDisconnect(true)
    /// `MoonBridge.getLaunchUrlQueryParameters()` do moonlight-common-c ligado ("&corever=1").
    public var coreQuery: String

    public init(appId: Int, appUUID: String?, width: Int, height: Int, fps: Float, riKey: [UInt8], riKeyId: Int32,
                localAudio: Bool, coreQuery: String) {
        self.appId = appId; self.appUUID = appUUID; self.width = width; self.height = height; self.fps = fps
        self.riKey = riKey; self.riKeyId = riKeyId; self.localAudio = localAudio; self.coreQuery = coreQuery
    }

    /// Mesma ordem de parâmetros do NvHTTP.java:879-893.
    public func query(nvidiaServer: Bool) -> String {
        let f: Float = nvidiaServer && fps > 60 ? 0 : fps
        var fpsInt = Int(f)
        if Float(fpsInt) != f { fpsInt = Int(f * 1000) }
        var enableSops = sops
        if nvidiaServer {
            let px = width * height
            if px > 1280 * 720 && px != 1920 * 1080 && px != 3840 * 2160 { enableSops = false }
        }
        var q = "appid=\(appId)"
        if let u = appUUID { q += "&appuuid=" + u }
        q += "&mode=\(width)x\(height)x\(fpsInt)"
        q += "&scaleFactor=\(scaleFactor)"
        q += "&additionalStates=1&sops=" + (enableSops ? "1" : "0")
        q += "&rikey=" + Hex.encode(riKey)
        q += "&rikeyid=\(riKeyId)"
        if hdr {
            q += "&hdrMode=1&clientHdrCapVersion=0&clientHdrCapSupportedFlagsInUint32=0&clientHdrCapMetaDataId=NV_STATIC_METADATA_TYPE_1&clientHdrCapDisplayData=0x0x0x0x0x0x0x0x0x0x0"
        }
        q += "&virtualDisplay=" + (virtualDisplay ? "1" : "0")
        q += "&localAudioPlayMode=" + (localAudio ? "1" : "0")
        q += "&surroundAudioInfo=\(surroundAudioInfo)"
        q += "&remoteControllersBitmap=\(gamepadMask)"
        q += "&gcmap=\(gamepadMask)"
        q += "&gcpersist=" + (persistGamepads ? "1" : "0")
        q += coreQuery
        return q
    }
}

public struct LaunchResult: Equatable {
    public let accepted: Bool
    public let rtspSessionURL: String?

    /// `launch` aceito se `gamesession` != "0"; `resume` aceito se `resume` != "0" (NvHTTP.java:894-902).
    public init(verb: LaunchParameters.Verb, xml: String) throws {
        let x = try NvXML(xml)
        let v = try x.required(verb == .launch ? "gamesession" : "resume")
        accepted = v != "0"
        rtspSessionURL = accepted ? x.string("sessionUrl0") : nil
    }
}
