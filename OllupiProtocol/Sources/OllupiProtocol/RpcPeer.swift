import Foundation

/// Drives JSON-RPC over one ``GatewayTransport``: correlates responses with
/// calls, forwards notifications, and dispatches server-originated requests.
///
/// The peer owns the read loop; everything else goes through the actor so
/// ids and continuations stay race-free.
public actor RpcPeer {
    /// Where notifications land for whoever is listening.
    public nonisolated let notificationStream: AsyncStream<RPCNotification>

    private let transport: any GatewayTransport
    private let serverRequestHandler: (@Sendable (Int, String, JSONValue?) async -> ServerRequestResponse)?
    private let notifications: AsyncStream<RPCNotification>.Continuation

    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    private var deadlines: [Int: Task<Void, Never>] = [:]
    private var loop: Task<Void, Never>?
    private var closeReason: GatewayError?

    /// - Parameters:
    ///   - transport: the byte pipe.
    ///   - serverRequestHandler: called for each server-originated request;
    ///     its return value says whether to answer immediately, answer with
    ///     an error, or leave the request open for a later `respond` or
    ///     `respondError` (see ``ServerRequestResponse``).
    public init(
        transport: any GatewayTransport,
        serverRequestHandler: (@Sendable (Int, String, JSONValue?) async -> ServerRequestResponse)? = nil
    ) {
        self.transport = transport
        self.serverRequestHandler = serverRequestHandler
        var continuation: AsyncStream<RPCNotification>.Continuation!
        self.notificationStream = AsyncStream(bufferingPolicy: .unbounded) { continuation = $0 }
        self.notifications = continuation
    }

    // MARK: - Lifecycle

    /// Starts the receive loop. Idempotent.
    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.readLoop()
        }
    }

    /// Closes the peer: fails pending calls, ends the notification stream,
    /// closes the transport.
    public func close(code: CloseCode = .normal, reason: String = "client closed") async {
        closeReason = .closed(code: code, reason: reason)
        failPending()
        notifications.finish()
        await transport.close(code: code, reason: reason)
        loop?.cancel()
        loop = nil
    }

    /// The reason the peer last shut down, if it did.
    public var lastCloseReason: GatewayError? { closeReason }

    // MARK: - Sending

    /// Sends a request and waits for its response.
    public func call(method: String, params: JSONValue? = nil, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        let id = nextID
        nextID += 1
        let frame = JSONRPCMessage.request(RPCRequest(id: id, method: method, params: params)).json
        return try await sendWithResponse(id, frame, timeout)
    }

    /// Sends a notification; no response expected.
    public func notify(method: String, params: JSONValue? = nil) async throws {
        let frame = JSONRPCMessage.notification(RPCNotification(method: method, params: params)).json
        try await transport.send(frame.data())
    }

    /// Answers a server-originated request with a result.
    public func respond(id: Int, result: JSONValue) async throws {
        let frame = JSONRPCMessage.response(RPCResponse(id: id, result: result)).json
        try await transport.send(frame.data())
    }

    /// Answers a server-originated request with an error.
    public func respondError(id: Int, code: Int, message: String) async throws {
        let frame = JSONRPCMessage.response(
            RPCResponse(id: id, error: RPCError(code: code, message: message))
        ).json
        try await transport.send(frame.data())
    }

    private func sendWithResponse(_ id: Int, _ frame: JSONValue, _ timeout: Duration) async throws -> JSONValue {
        if let closeReason { throw closeReason }
        try Task.checkCancellation()
        let data = try frame.data()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                deadlines[id] = Task {
                    do { try await Task.sleep(for: timeout) } catch { return }
                    fail(id, URLError(.timedOut))
                }
                Task {
                    guard pending[id] != nil else { return }
                    do { try await transport.send(data) }
                    catch { fail(id, error) }
                }
            }
        } onCancel: {
            Task { await self.fail(id, CancellationError()) }
        }
    }

    private func fail(_ id: Int, _ error: Error) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    // MARK: - Receiving

    private func readLoop() async {
        do {
            while !Task.isCancelled {
                let data = try await transport.receive()
                let message = try JSONRPCMessage(json: try JSONValue.parse(data))
                switch message {
                case let .response(response):
                    resumePending(id: response.id, result: response.result, error: response.error)
                case let .request(request):
                    handleServerRequest(request)
                case let .notification(notification):
                    notifications.yield(notification)
                }
            }
        } catch {
            // Prefer the error the transport threw (e.g. a close code), but
            // never clobber a reason already set by close().
            if closeReason == nil {
                closeReason = (error as? GatewayError) ?? .transportClosed
            }
            failPending()
            notifications.finish()
        }
    }

    private func resumePending(id: Int, result: JSONValue?, error: RPCError?) {
        deadlines.removeValue(forKey: id)?.cancel()
        guard let continuation = pending.removeValue(forKey: id) else { return }
        if let error {
            continuation.resume(throwing: GatewayError.remote(error))
        } else {
            continuation.resume(returning: result ?? .null)
        }
    }

    private func failPending() {
        deadlines.values.forEach { $0.cancel() }
        deadlines.removeAll()
        let waiters = pending.values
        pending.removeAll()
        for waiter in waiters { waiter.resume(throwing: closeReason ?? .transportClosed) }
    }

    private func handleServerRequest(_ request: RPCRequest) {
        guard let handler = serverRequestHandler else {
            let id = request.id
            Task { [weak self] in
                try? await self?.respondError(id: id, code: RPCErrorCode.methodNotFound, message: "method not found: \(request.method)")
            }
            return
        }
        let id = request.id
        let method = request.method
        let params = request.params
        Task { [weak self] in
            guard let self else { return }
            switch await handler(id, method, params) {
            case let .result(value):
                try? await self.respond(id: id, result: value)
            case let .error(code, message):
                try? await self.respondError(id: id, code: code, message: message)
            case .park:
                break
            }
        }
    }
}

/// What a server-originated request handler replies with.
public enum ServerRequestResponse: Sendable {
    /// Answer the request with this result.
    case result(JSONValue)
    /// Answer the request with a JSON-RPC error.
    case error(code: Int, message: String)
    /// Leave the request open: answer later via the peer's
    /// `respond(id:result:)` / `respondError(id:code:message:)`.
    case park
}
