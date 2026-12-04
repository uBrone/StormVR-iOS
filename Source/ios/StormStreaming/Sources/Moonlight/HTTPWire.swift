import Foundation

/// HTTP/1.1 mínimo do GameStream (só GET, "Connection: close"), separado do transporte para ser testável.
public enum HTTPWire {
    public struct Response: Equatable {
        public var status: Int
        public var reason: String
        public var headers: [String: String]     // nomes em minúsculas
        public var body: Data
    }

    /// Codificação de componente de query do OkHttp (`addQueryParameter`): só não codifica letras, dígitos e "-._~".
    public static func encodeQueryComponent(_ s: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// `NvHTTP.getCompleteUrl`: caminho + query original + devicename + uniqueid + uuid aleatório (minúsculo).
    public static func target(path: String, query: String?, deviceName: String, uniqueId: String, uuid: UUID = UUID()) -> String {
        var q = ""
        if let query = query, !query.isEmpty { q = query + "&" }
        q += "devicename=" + encodeQueryComponent(deviceName)
        q += "&uniqueid=" + encodeQueryComponent(uniqueId)
        q += "&uuid=" + uuid.uuidString.lowercased()
        return "/" + path + "?" + q
    }

    public static func request(target: String, host: String, port: Int) -> Data {
        let h = host.contains(":") ? "[\(host)]" : host
        let s = "GET \(target) HTTP/1.1\r\nHost: \(h):\(port)\r\nUser-Agent: StormVR-iOS\r\nAccept: */*\r\nConnection: close\r\n\r\n"
        return Data(s.utf8)
    }

    /// Resultado da análise incremental: `nil` = ainda faltam bytes.
    public static func parse(_ buf: Data, connectionClosed: Bool) throws -> Response? {
        guard let headEnd = buf.range(of: Data("\r\n\r\n".utf8)) else {
            if connectionClosed { throw NvHTTPError.malformedResponse(buf.isEmpty ? "conexão fechada sem resposta" : "cabeçalho incompleto") }
            return nil
        }
        let headText = String(decoding: buf[buf.startIndex..<headEnd.lowerBound], as: UTF8.self)
        var lines = headText.components(separatedBy: "\r\n")
        let statusLine = lines.removeFirst()
        let parts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/1."), let status = Int(parts[1]) else {
            throw NvHTTPError.malformedResponse("linha de status inválida")
        }
        var headers: [String: String] = [:]
        for l in lines where !l.isEmpty {
            guard let c = l.firstIndex(of: ":") else { continue }
            headers[l[..<c].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let bodyStart = headEnd.upperBound
        let rest = buf[bodyStart...]
        let reason = parts.count > 2 ? String(parts[2]) : ""

        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            guard let body = try dechunk(Data(rest)) else {
                if connectionClosed { throw NvHTTPError.malformedResponse("corpo chunked incompleto") }
                return nil
            }
            return Response(status: status, reason: reason, headers: headers, body: body)
        }
        if let cl = headers["content-length"] {
            guard let n = Int(cl), n >= 0 else { throw NvHTTPError.malformedResponse("Content-Length inválido") }
            if rest.count >= n { return Response(status: status, reason: reason, headers: headers, body: Data(rest.prefix(n))) }
            if connectionClosed { throw NvHTTPError.malformedResponse("corpo truncado (\(rest.count) de \(n) bytes)") }
            return nil
        }
        // Sem tamanho: o corpo vai até o fim da conexão (HTTP/1.1 com Connection: close).
        return connectionClosed ? Response(status: status, reason: reason, headers: headers, body: Data(rest)) : nil
    }

    /// `nil` = incompleto.
    static func dechunk(_ d: Data) throws -> Data? {
        var out = Data()
        var i = d.startIndex
        while true {
            guard let le = d[i...].range(of: Data("\r\n".utf8)) else { return nil }
            let sizeLine = String(decoding: d[i..<le.lowerBound], as: UTF8.self)
            let hex = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let size = Int(hex, radix: 16), size >= 0 else { throw NvHTTPError.malformedResponse("tamanho de chunk inválido") }
            let start = le.upperBound
            if size == 0 { return out }
            guard d.distance(from: start, to: d.endIndex) >= size + 2 else { return nil }
            let end = d.index(start, offsetBy: size)
            out.append(d[start..<end])
            i = d.index(end, offsetBy: 2)
        }
    }
}
