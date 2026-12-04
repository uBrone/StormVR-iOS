import Foundation
import Network
import Security

/// Uma requisição GET do NvHTTP, com os tempos do Android (NvHTTP.java:71-73, 177-191).
public struct NvRequest {
    public enum Scheme { case http, https }
    public var scheme: Scheme
    public var host: String
    public var port: Int
    public var target: String
    /// LONG_CONNECTION_TIMEOUT 5000 ms ou SHORT_CONNECTION_TIMEOUT 3000 ms.
    public var connectTimeout: TimeInterval
    /// READ_TIMEOUT 7000 ms; `nil` = sem limite (getservercert, launch, resume e cancel).
    public var readTimeout: TimeInterval?

    public init(scheme: Scheme, host: String, port: Int, target: String, connectTimeout: TimeInterval, readTimeout: TimeInterval?) {
        self.scheme = scheme; self.host = host; self.port = port; self.target = target
        self.connectTimeout = connectTimeout; self.readTimeout = readTimeout
    }
}

/// Transporte injetável: o app usa `NWHTTPTransport`; os testes podem usar o mesmo contra um servidor local.
public protocol NvTransport: AnyObject {
    func perform(_ request: NvRequest, tls: NvTLSContext?) async throws -> HTTPWire.Response
}

/// TLS do GameStream: certificado de cliente (identidade gerada no pareamento) + certificado do servidor FIXADO.
/// Mesma regra do `trustManager`/`HostnameVerifier` do NvHTTP.java:131-175: aceita se a cadeia tiver 1 certificado
/// igual ao fixado; caso contrário só aceita uma cadeia válida pelas ACs do sistema (o que um servidor autoassinado
/// nunca é). Sem certificado fixado e sem AC válida, recusa. Nada de "aceitar qualquer certificado".
public final class NvTLSContext {
    public let identity: SecIdentity
    public let pinnedServerCertDER: [UInt8]?
    private let lock = NSLock()
    private var mismatch = false

    public init(identity: SecIdentity, pinnedServerCertDER: [UInt8]?) {
        self.identity = identity
        self.pinnedServerCertDER = pinnedServerCertDER
    }

    var sawMismatch: Bool { lock.lock(); defer { lock.unlock() }; return mismatch }

    func evaluate(_ trust: SecTrust) -> Bool {
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        if let pinned = pinnedServerCertDER, chain.count == 1 {
            let leaf = [UInt8](SecCertificateCopyData(chain[0]) as Data)
            if leaf == pinned { return true }
        }
        if SecTrustEvaluateWithError(trust, nil) { return true }
        lock.lock(); mismatch = true; lock.unlock()
        return false
    }
}

/// HTTP/HTTPS sobre Network.framework. Motivo de não usar URLSession: controle explícito do certificado do cliente e
/// do pinning, tempos de conexão/leitura separados como no OkHttp, e nenhuma dependência de exceções do ATS para
/// falar com um IP da rede local.
public final class NWHTTPTransport: NvTransport {
    public init() {}

    public func perform(_ request: NvRequest, tls: NvTLSContext?) async throws -> HTTPWire.Response {
        let op = Operation(request: request, tls: tls)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<HTTPWire.Response, Error>) in
                op.start(cont)
            }
        } onCancel: {
            op.cancel()
        }
    }

    private final class Operation {
        let request: NvRequest
        let tls: NvTLSContext?
        let queue = DispatchQueue(label: "StormVR-NvHTTP")
        var conn: NWConnection?
        var cont: CheckedContinuation<HTTPWire.Response, Error>?
        var buffer = Data()
        var connectTimer: DispatchWorkItem?
        var readTimer: DispatchWorkItem?
        var finished = false
        var cancelled = false

        init(request: NvRequest, tls: NvTLSContext?) { self.request = request; self.tls = tls }

        func start(_ continuation: CheckedContinuation<HTTPWire.Response, Error>) {
            queue.async { [self] in
                // Cancelada antes de começar (onCancel roda imediatamente se a tarefa já estava cancelada):
                // `finish` já marcou o fim sem continuação; retoma esta aqui para não ficar pendurada.
                if cancelled || finished { continuation.resume(throwing: NvHTTPError.cancelled); return }
                cont = continuation
                guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: request.port)), request.port > 0 else {
                    finish(.failure(NvHTTPError.unreachable("porta inválida \(request.port)"))); return
                }
                let params: NWParameters
                if request.scheme == .https {
                    guard let tls = tls else { finish(.failure(NvHTTPError.tls("sem identidade do cliente"))); return }
                    let opts = NWProtocolTLS.Options()
                    let sec = opts.securityProtocolOptions
                    if let id = sec_identity_create(tls.identity) { sec_protocol_options_set_local_identity(sec, id) }
                    sec_protocol_options_set_verify_block(sec, { _, trust, complete in
                        complete(tls.evaluate(sec_trust_copy_ref(trust).takeRetainedValue()))
                    }, queue)
                    params = NWParameters(tls: opts, tcp: NWProtocolTCP.Options())
                } else {
                    params = NWParameters.tcp
                }
                let connection = NWConnection(host: NWEndpoint.Host(request.host), port: port, using: params)
                conn = connection
                connection.stateUpdateHandler = { [weak self] st in self?.onState(st) }
                let t = DispatchWorkItem { [weak self] in
                    self?.finish(.failure(NvHTTPError.timeout("sem conexão em \(Int(self?.request.connectTimeout ?? 0)) s")))
                }
                connectTimer = t
                queue.asyncAfter(deadline: .now() + request.connectTimeout, execute: t)
                connection.start(queue: queue)
            }
        }

        func cancel() { queue.async { [self] in cancelled = true; finish(.failure(NvHTTPError.cancelled)) } }

        private func onState(_ st: NWConnection.State) {
            switch st {
            case .ready:
                isReady = true
                connectTimer?.cancel(); connectTimer = nil
                conn?.send(content: HTTPWire.request(target: request.target, host: request.host, port: request.port),
                           completion: .contentProcessed { [weak self] e in
                               if let e = e { self?.finish(.failure(NvHTTPError.unreachable(e.localizedDescription))) }
                           })
                armReadTimer()
                receive()
            case .waiting(let e):
                // Porta fechada (RST): o OkHttp falha na hora com "Connection refused"; o mesmo aqui. Outros motivos
                // (sem rota, rede mudando) esperam até o tempo de conexão, e o motivo concreto entra na mensagem.
                if case .tls = e { finish(.failure(map(e))); return }      // certificado recusado: não adianta esperar
                if case .posix(let code) = e, code == .ECONNREFUSED {
                    finish(.failure(NvHTTPError.unreachable("conexão recusada (servidor parado ou porta errada)")))
                    return
                }
                lastWaitingError = e
            case .failed(let e):
                finish(.failure(map(e)))
            default: break
            }
        }

        private var lastWaitingError: NWError?
        private var isReady = false

        private func map(_ e: NWError) -> NvHTTPError {
            if case .tls = e { return (tls?.sawMismatch ?? false) ? .certificateMismatch : .tls(e.localizedDescription) }
            if tls?.sawMismatch ?? false { return .certificateMismatch }
            return .unreachable(e.localizedDescription)
        }

        private func armReadTimer() {
            readTimer?.cancel(); readTimer = nil
            guard let rt = request.readTimeout else { return }
            let t = DispatchWorkItem { [weak self] in self?.finish(.failure(NvHTTPError.timeout("o PC não respondeu em \(Int(rt)) s"))) }
            readTimer = t
            queue.asyncAfter(deadline: .now() + rt, execute: t)
        }

        private func receive() {
            conn?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
                guard let self = self, !self.finished else { return }
                if let d = data, !d.isEmpty { self.buffer.append(d); self.armReadTimer() }
                if self.buffer.count > 16 * 1024 * 1024 { self.finish(.failure(NvHTTPError.malformedResponse("resposta grande demais"))); return }
                let closed = isComplete || error != nil
                do {
                    if let r = try HTTPWire.parse(self.buffer, connectionClosed: closed) { self.finish(.success(r)); return }
                } catch {
                    self.finish(.failure(error)); return
                }
                if closed { self.finish(.failure(NvHTTPError.malformedResponse("conexão fechada"))); return }
                self.receive()
            }
        }

        private func finish(_ r: Result<HTTPWire.Response, Error>) {
            guard !finished else { return }
            finished = true
            var result = r
            // Tempo de conexão esgotado com um motivo concreto da pilha (ex.: "Connection refused"): informa o motivo.
            if case .failure(let e) = r, let he = e as? NvHTTPError, case .timeout = he, !isReady, let ne = lastWaitingError {
                result = .failure(NvHTTPError.unreachable(ne.localizedDescription))
            }
            cleanup()
            switch result {
            case .success(let v): cont?.resume(returning: v)
            case .failure(let e): cont?.resume(throwing: e)
            }
            cont = nil
        }

        private func cleanup() {
            connectTimer?.cancel(); readTimer?.cancel()
            conn?.stateUpdateHandler = nil
            conn?.cancel(); conn = nil
        }
    }
}
