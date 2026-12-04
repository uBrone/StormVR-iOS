import Foundation

/// Erros do cliente GameStream/Apollo, com as mesmas categorias do Android (`HostHttpResponseException`,
/// `XmlPullParserException`, `FileNotFoundException`, `SSLHandshakeException`, `IOException`).
public enum NvHTTPError: Error, Equatable, CustomStringConvertible {
    /// `<root status_code != 200>` ou HTTP != 2xx (HostHttpResponseException).
    case hostResponse(code: Int, message: String)
    /// HTTP 404 (FileNotFoundException).
    case notFound(String)
    /// Campo obrigatório ausente (XmlPullParserException "Missing mandatory field").
    case missingField(String)
    case malformedXML(String)
    case malformedResponse(String)
    /// Sem resposta TCP (PC desligado, IP errado, firewall, servidor parado).
    case unreachable(String)
    case timeout(String)
    /// O certificado apresentado pelo servidor não é o certificado fixado no pareamento.
    case certificateMismatch
    case tls(String)
    case cancelled

    public var description: String {
        switch self {
        case let .hostResponse(code, msg): return "O PC respondeu com erro: \(msg) (código \(code))"
        case .notFound(let u): return "Endereço não encontrado no servidor: \(u)"
        case .missingField(let f): return "Resposta do servidor sem o campo obrigatório \(f)"
        case .malformedXML(let m): return "XML inválido: \(m)"
        case .malformedResponse(let m): return "Resposta HTTP inválida: \(m)"
        case .unreachable(let m): return "Não foi possível conectar ao PC: \(m)"
        case .timeout(let m): return "Tempo esgotado: \(m)"
        case .certificateMismatch: return "O certificado do servidor mudou (o Apollo foi reinstalado ou é outro PC). Pareie de novo."
        case .tls(let m): return "Falha na conexão segura (TLS): \(m)"
        case .cancelled: return "Cancelado."
        }
    }
}

/// Leitura do XML do GameStream com a semântica do `NvHTTP.getXmlString/getXmlArray/getAppListByReader`:
/// - ao abrir `<root>`, `status_code` (lido como Long e truncado para Int32) diferente de 200 vira `hostResponse`,
///   com o caso especial -1/"Invalid" -> 418;
/// - o valor de uma tag é o PRIMEIRO texto encontrado com essa tag no topo da pilha, em qualquer profundidade;
/// - tag vazia (sem texto) conta como ausente.
public struct NvXML {
    public private(set) var first: [String: String] = [:]
    public private(set) var all: [String: [String]] = [:]
    public private(set) var apps: [NvApp] = []
    public private(set) var rootTerminated = false

    public init(_ data: Data) throws {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = false
        p.delegate = d
        let ok = p.parse()
        if let e = d.statusError { throw e }
        guard ok else {
            throw NvHTTPError.malformedXML(p.parserError.map { "\($0.localizedDescription)" } ?? "erro de análise")
        }
        first = d.first; all = d.all; apps = d.apps; rootTerminated = d.rootTerminated
    }

    public init(_ text: String) throws { try self.init(Data(text.utf8)) }

    public func string(_ tag: String) -> String? { first[tag] }

    public func required(_ tag: String) throws -> String {
        guard let v = first[tag] else { throw NvHTTPError.missingField(tag) }
        return v
    }

    public func array(_ tag: String) -> [String] { all[tag] ?? [] }

    /// `getAppListByReader`: exige `</root>` e descarta apps sem ID numérico ("incomplete app").
    public static func appList(_ data: Data) throws -> [NvApp] {
        let x = try NvXML(data)
        guard x.rootTerminated else { throw NvHTTPError.malformedXML("Root tag was not terminated") }
        return x.apps.filter { $0.isInitialized }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var stack: [String] = []
        var text = ""
        var first: [String: String] = [:]
        var all: [String: [String]] = [:]
        var apps: [NvApp] = []
        var rootTerminated = false
        var statusError: NvHTTPError?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            flushText()
            if name == "root" {
                guard let raw = attributes["status_code"], let code64 = Int64(raw.trimmingCharacters(in: .whitespaces)) else {
                    statusError = .malformedXML("<root> sem status_code numérico")
                    parser.abortParsing(); return
                }
                var code = Int(Int32(truncatingIfNeeded: code64))
                if code != 200 {
                    var msg = attributes["status_message"] ?? ""
                    if code == -1 && msg == "Invalid" {
                        code = 418; msg = "Missing audio capture device. Reinstall GeForce Experience."
                    }
                    statusError = .hostResponse(code: code, message: msg)
                    parser.abortParsing(); return
                }
            }
            stack.append(name)
            if name == "App" { apps.append(NvApp()) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            flushText()
            if !stack.isEmpty { stack.removeLast() }
            if name == "root" { rootTerminated = true }
        }

        /// Um "evento TEXT" do XmlPullParser = o texto acumulado entre duas tags.
        private func flushText() {
            defer { text = "" }
            guard !text.isEmpty, let tag = stack.last else { return }
            if first[tag] == nil { first[tag] = text }
            all[tag, default: []].append(text)
            guard !apps.isEmpty else { return }
            switch tag {
            case "AppTitle": apps[apps.count - 1].appName = text
            case "UUID": apps[apps.count - 1].appUUID = text
            case "ID": apps[apps.count - 1].setAppId(text)
            case "IsHdrSupported": apps[apps.count - 1].hdrSupported = text == "1"
            default: break
            }
        }
    }
}

/// `NvApp.java`.
public struct NvApp: Equatable, Identifiable, Codable {
    public static let remoteInputUUID = "8CB5C136-DA67-4F99-B4A1-F9CD35005CF4"

    public var appName = ""
    public var appUUID = ""
    public var appId = 0
    public var hdrSupported = false
    public private(set) var isInitialized = false

    public var id: Int { appId }

    public init() {}

    public init(appName: String, appUUID: String, appId: Int, hdrSupported: Bool) {
        self.appName = appName; self.appUUID = appUUID; self.appId = appId; self.hdrSupported = hdrSupported; isInitialized = true
    }

    /// `setAppId(String)`: só marca como inicializado se o número for válido (Integer.parseInt).
    mutating func setAppId(_ s: String) {
        if let v = Int32(s) { appId = Int(v); isInitialized = true }
    }
}

/// O que o StormVR usa do `serverinfo` (NvHTTP.getComputerDetails e afins).
public struct ServerInfo: Equatable {
    public var hostname: String
    public var uniqueId: String
    public var appVersion: String
    public var httpsPort: Int
    public var externalPort: Int?
    public var macAddress: String?
    public var localIP: String?
    public var externalIP: String?
    public var pairStatus: Bool
    public var state: String
    public var currentGame: Int
    public var currentGameUUID: String?
    public var gfeVersion: String?
    public var gpuType: String?
    public var permission: Int?
    public var virtualDisplayCapable: Bool
    public var virtualDisplayDriverReady: Bool
    public var serverCommands: [String]
    public var serverCodecModeSupport: Int64
    public var raw: String

    public static let defaultHttpsPort = 47984

    /// `nvidiaServer`: o codinome MJOLNIR só aparece no GFE (nunca no Sunshine/Apollo).
    public var isNvidiaServer: Bool { state.contains("MJOLNIR") }

    /// O fork Apollo acrescenta `VirtualDisplayCapable`/`Permission` ao serverinfo (NvHTTP.java:412-435).
    public var looksLikeApollo: Bool { permission != nil || virtualDisplayCapable }

    public init(xml text: String) throws {
        let x = try NvXML(text)
        raw = text
        let name = x.string("hostname") ?? ""
        hostname = name.isEmpty ? "UNKNOWN" : name
        uniqueId = try x.required("uniqueid")
        appVersion = try x.required("appversion")
        httpsPort = x.string("HttpsPort").flatMap { Int32($0).map(Int.init) } ?? ServerInfo.defaultHttpsPort
        externalPort = x.string("ExternalPort").flatMap { Int32($0).map(Int.init) }
        macAddress = x.string("mac")
        localIP = x.string("LocalIP")
        externalIP = x.string("ExternalIP")
        pairStatus = try x.required("PairStatus") == "1"
        state = try x.required("state")
        currentGame = state.hasSuffix("_SERVER_BUSY") ? Int(Int32(try x.required("currentgame")) ?? 0) : 0
        currentGameUUID = x.string("currentgameuuid")
        gfeVersion = x.string("GfeVersion")
        gpuType = x.string("gputype")
        permission = x.string("Permission").map { Int(Int32($0) ?? -1) }
        virtualDisplayCapable = x.string("VirtualDisplayCapable") == "true"
        virtualDisplayDriverReady = virtualDisplayCapable && x.string("VirtualDisplayDriverReady") == "true"
        serverCommands = x.array("ServerCommand")
        serverCodecModeSupport = x.string("ServerCodecModeSupport").flatMap { Int64($0) } ?? 0
    }

    /// `getServerAppVersionQuad`: exatamente 4 partes numéricas.
    public func versionQuad() throws -> [Int] {
        let parts = appVersion.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { throw NvHTTPError.malformedResponse("versão do servidor malformada: \(appVersion)") }
        return try parts.map { p in
            guard let v = Int32(p) else { throw NvHTTPError.malformedResponse("versão do servidor malformada: \(appVersion)") }
            return Int(v)
        }
    }

    public func majorVersion() throws -> Int { try versionQuad()[0] }
}
