import Foundation

/// What the gateway pushes while a connection is up. The app folds these
/// into its stores; anything it does not care about arrives as `.other`.
public enum GatewayEvent: Sendable {
    case itemDelta(DeltaNotification)
    case itemChanged(ItemChangedNotification)
    case turnChanged(TurnChangedNotification)
    case threadChanged(ThreadChangedNotification)
    case modelChanged(ModelChangedNotification)
    case workspaceChanged(WorkspaceChangedNotification)
    case errorNotification(ErrorNotification)
    case other(method: String, params: JSONValue?)
}

/// A pending server-originated approval, kept until the user decides.
public struct PendingApproval: Sendable {
    /// The JSON-RPC request id to answer the server request with.
    public var id: Int
    public var approvalId: String
    public var itemId: String
    public var tool: String
    public var request: ApprovalRequestParams

    public init(id: Int, approvalId: String, itemId: String, tool: String, request: ApprovalRequestParams) {
        self.id = id
        self.approvalId = approvalId
        self.itemId = itemId
        self.tool = tool
        self.request = request
    }
}

/// A pending `item/tool/requestUserInput`, kept until the user answers.
public struct PendingUserInput: Sendable {
    /// The JSON-RPC request id to answer the server request with.
    public var id: Int
    public var itemId: String
    public var request: UserInputRequestParams

    public init(id: Int, itemId: String, request: UserInputRequestParams) {
        self.id = id
        self.itemId = itemId
        self.request = request
    }
}

/// A typed facade over the gateway: one connection, JSON-RPC requests,
/// notification events, and the two server requests the client answers
/// (tool approval and user input).
///
/// Flow: ``connect(transport:)`` runs `initialize` and the
/// `initialized` handshake, then starts forwarding notifications through
/// ``events``. ``waitUntilClosed()`` returns the close reason when the link
/// goes down; the caller (``GatewaySession``) decides whether to reconnect.
public actor GatewayClient {
    // MARK: - Event stream

    private let eventContinuation: AsyncStream<GatewayEvent>.Continuation
    public nonisolated let events: AsyncStream<GatewayEvent>

    // MARK: - Server-request registry

    /// Approval requests the server sent that we have not answered yet.
    private var pendingApprovals: [String: PendingApproval] = [:]
    /// User-input requests, keyed by item id.
    private var pendingUserInputs: [String: PendingUserInput] = [:]

    // MARK: - Peer lifecycle

    private var peer: RpcPeer?
    private var readTask: Task<Void, Never>?
    /// Waiters parked in ``waitUntilClosed()`, resumed with the close reason
    /// (nil when ``close(code:reason:)`` asked for it, or when there was no
    /// connection to wait on).
    private var closedWaiters: [CheckedContinuation<GatewayError?, Never>] = []

    /// Server info from the last successful `initialize`.
    private var serverInfo: ServerInfo?
    /// Set when `initialize` reported a different protocol sha256.
    private var contractMismatch: Bool = false

    public init() {
        var continuation: AsyncStream<GatewayEvent>.Continuation!
        self.events = AsyncStream { continuation = $0 }
        self.eventContinuation = continuation
    }

    // MARK: - Handshake

    /// Connects a fresh transport and performs the `initialize` handshake.
    /// Any error thrown here (transport, handshake) leaves the client idle.
    public func connect(transport: GatewayTransport) async throws {
        let peer = RpcPeer(transport: transport) { [weak self] id, method, params in
            guard let self else {
                return .error(code: RPCErrorCode.methodNotFound, message: "method not found: \(method)")
            }
            return await self.handleServerRequest(id: id, method: method, params: params)
        }
        self.peer = peer
        await peer.start()

        let result = try await initialize(peer: peer)
        self.serverInfo = result.serverInfo
        self.contractMismatch = result.protocolSha256 != Contract.protocolSHA256
        try await peer.notify(method: ClientNotificationsName.initialized, params: nil)

        let stream = peer.notificationStream
        readTask = Task { [weak self] in
            for await notification in stream {
                await self?.route(notification: notification)
            }
            await self?.handleLinkDown()
        }
    }

    /// `initialize` with this build's client info.
    private func initialize(peer: RpcPeer) async throws -> InitializeResult {
        let params = InitializeParams(clientInfo: Contract.defaultClientInfo)
        let result: InitializeResult = try await performCall(
            peer: peer,
            method: MethodsName.initialize,
            params: params
        )
        return result
    }

    /// Routes one notification into the event stream.
    private func route(notification: RPCNotification) async {
        switch notification.method {
        case NotificationsName.itemDelta:
            if let event = decode(DeltaNotification.self, from: notification.params) {
                eventContinuation.yield(.itemDelta(event))
            }
        case NotificationsName.itemChanged:
            if let event = decode(ItemChangedNotification.self, from: notification.params) {
                // Decisions and answers can arrive from another connected device.
                let item = event.item
                let ended = item.status != .pending && item.status != .inProgress
                if ended || item.approval?.decision != nil {
                    pendingApprovals = pendingApprovals.filter { id, pending in
                        let request = pending.request
                        return request.threadId != event.threadId || request.turnId != item.turnId
                            || request.itemId != item.id || (!ended && id != item.approval?.approvalId)
                    }
                }
                if ended || item.input?.answered == true,
                   let request = pendingUserInputs[item.id]?.request,
                   request.threadId == event.threadId, request.turnId == item.turnId {
                    pendingUserInputs[item.id] = nil
                }
                eventContinuation.yield(.itemChanged(event))
            }
        case NotificationsName.turnChanged:
            if let event = decode(TurnChangedNotification.self, from: notification.params) {
                if event.turn.status != .queued && event.turn.status != .inProgress {
                    pendingApprovals = pendingApprovals.filter {
                        $0.value.request.threadId != event.threadId || $0.value.request.turnId != event.turn.id
                    }
                    pendingUserInputs = pendingUserInputs.filter {
                        $0.value.request.threadId != event.threadId || $0.value.request.turnId != event.turn.id
                    }
                }
                eventContinuation.yield(.turnChanged(event))
            }
        case NotificationsName.modelChanged:
            if let event = decode(ModelChangedNotification.self, from: notification.params) {
                eventContinuation.yield(.modelChanged(event))
            }
        case NotificationsName.threadChanged:
            if let event = decode(ThreadChangedNotification.self, from: notification.params) {
                eventContinuation.yield(.threadChanged(event))
            }
        case NotificationsName.workspaceChanged:
            if let event = decode(WorkspaceChangedNotification.self, from: notification.params) {
                eventContinuation.yield(.workspaceChanged(event))
            }
        case NotificationsName.error:
            if let event = decode(ErrorNotification.self, from: notification.params) {
                eventContinuation.yield(.errorNotification(event))
            }
        default:
            eventContinuation.yield(.other(method: notification.method, params: notification.params))
        }
    }

    /// The peer's read loop finished without an explicit close(): the link
    /// went down. Fails parked requests, resumes ``waitUntilClosed()``
    /// waiters with the close reason, and finishes the event stream.
    private func handleLinkDown() async {
        guard let peer else { return } // close() already ran: nothing to do.
        let reason = await peer.lastCloseReason ?? .transportClosed
        self.peer = nil
        readTask = nil
        failAllPending()
        let waiters = closedWaiters
        closedWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: reason) }
        eventContinuation.finish()
    }

    private func failAllPending() {
        pendingApprovals.removeAll()
        pendingUserInputs.removeAll()
    }

    // MARK: - Server-originated requests

    private func handleServerRequest(id: Int, method: String, params: JSONValue?) -> ServerRequestResponse {
        switch method {
        case ServerRequestsName.itemToolCallRequestApproval:
            guard let request = decoded(ApprovalRequestParams.self, from: params) else {
                return .error(code: RPCErrorCode.methodNotFound, message: "method not found: \(method)")
            }
            pendingApprovals[request.approvalId] = PendingApproval(
                id: id,
                approvalId: request.approvalId,
                itemId: request.itemId,
                tool: request.tool,
                request: request
            )
            return .park // answered later via resolveApproval
        case ServerRequestsName.itemToolRequestUserInput:
            guard let request = decoded(UserInputRequestParams.self, from: params) else {
                return .error(code: RPCErrorCode.methodNotFound, message: "method not found: \(method)")
            }
            pendingUserInputs[request.itemId] = PendingUserInput(id: id, itemId: request.itemId, request: request)
            return .park // answered later via resolveUserInput
        default:
            return .error(code: RPCErrorCode.methodNotFound, message: "method not found: \(method)")
        }
    }

    private func decoded<T: Decodable>(_ type: T.Type, from value: JSONValue?) -> T? {
        guard let value, let data = try? value.data() else { return nil }
        return try? JSONDecoder.makeProtocolDecoder().decode(type, from: data)
    }

    private func decode<T: Decodable>(_ type: T.Type, from params: JSONValue?) -> T? {
        decoded(type, from: params)
    }

    /// Approvals currently waiting on the user, newest last.
    public func currentApprovals() -> [PendingApproval] {
        pendingApprovals.values.sorted { $0.id < $1.id }
    }

    /// User-input requests currently waiting on the user.
    public func currentUserInputs() -> [PendingUserInput] {
        pendingUserInputs.values.sorted { $0.id < $1.id }
    }

    /// Answers a pending approval request.
    public func resolveApproval(approvalId: String, decision: Decision) async throws {
        guard let pending = pendingApprovals[approvalId] else {
            throw GatewayError.protocolError("no pending approval \(approvalId)")
        }
        let response = ApprovalResponse(decision: decision)
        try await respond(requestID: pending.id, response: response)
        if pendingApprovals[approvalId]?.id == pending.id { pendingApprovals[approvalId] = nil }
    }

    /// Answers a pending user-input request.
    public func resolveUserInput(itemId: String, answers: UserInputAnswers, skipped: Bool? = nil) async throws {
        guard let pending = pendingUserInputs[itemId] else {
            throw GatewayError.protocolError("no pending user input \(itemId)")
        }
        let response = UserInputResponse(answers: answers, skipped: skipped)
        try await respond(requestID: pending.id, response: response)
        if pendingUserInputs[itemId]?.id == pending.id { pendingUserInputs[itemId] = nil }
    }

    /// Sends a response to a server request we parked with `.park`.
    private func respond(requestID: Int, response: some Encodable) async throws {
        guard let peer else { throw GatewayError.transportClosed }
        let value = try JSONValue(
            encoding: response,
            encoder: JSONEncoder.makeProtocolEncoder()
        ).strippingNulls()
        try await peer.respond(id: requestID, result: value)
    }

    // MARK: - Requests

    /// Performs one typed request through the live peer.
    public func request<P: Encodable, R: Decodable>(
        _ method: String,
        params: P,
        as type: R.Type = R.self
    ) async throws -> R {
        guard let peer else { throw GatewayError.transportClosed }
        return try await performCall(peer: peer, method: method, params: params)
    }

    private func performCall<P: Encodable, R: Decodable>(
        peer: RpcPeer,
        method: String,
        params: P
    ) async throws -> R {
        let paramsValue = try JSONValue(
            encoding: params,
            encoder: JSONEncoder.makeProtocolEncoder()
        ).strippingNulls()
        let resultValue = try await peer.call(method: method, params: paramsValue)
        guard let data = try? resultValue.data() else {
            throw GatewayError.protocolError("\(method): empty result")
        }
        do {
            return try JSONDecoder.makeProtocolDecoder().decode(R.self, from: data)
        } catch let error as DecodingError {
            let path: [any CodingKey]
            switch error {
            case .keyNotFound(let key, let context): path = context.codingPath + [key]
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
                path = context.codingPath
            @unknown default: path = []
            }
            throw GatewayError.protocolError("\(method) 返回格式不兼容：\(path.map(\.stringValue).joined(separator: "."))")
        }
    }

    // MARK: - Typed methods

    public struct ServerInfoView: Sendable {
        public var name: String
        public var version: String
        public var contractMismatch: Bool
    }

    /// Server info from the handshake, if connected.
    public func serverInfoView() -> ServerInfoView? {
        serverInfo.map {
            ServerInfoView(name: $0.name, version: $0.version, contractMismatch: contractMismatch)
        }
    }

    /// Probe the authenticated RPC path, including the origin behind a proxy.
    public func probe(timeout: Duration = .seconds(3)) async throws {
        guard let peer else { throw GatewayError.transportClosed }
        _ = try await peer.call(method: MethodsName.modelList, params: .object([:]), timeout: timeout)
    }

    public func modelList() async throws -> ModelListResult {
        try await request(MethodsName.modelList, params: Empty.object([:]))
    }

    public func threadList(
        workspaceId: String? = nil,
        after: ThreadCursor? = nil,
        archived: Bool? = nil,
        limit: Int? = nil
    ) async throws -> ThreadListResult {
        let params = ThreadListParams(after: after, archived: archived, limit: limit)
        if let workspaceId {
            // ThreadListParams.workspaceId is JSONValue?: set the field.
            var withWorkspace = params
            withWorkspace.workspaceId = .string(workspaceId)
            return try await request(MethodsName.threadList, params: withWorkspace)
        }
        return try await request(MethodsName.threadList, params: params)
    }

    public func threadResume(threadId: String) async throws -> ThreadPageResult {
        try await request(MethodsName.threadResume, params: ThreadPageParams(limit: 24, threadId: threadId))
    }

    public func threadRead(threadId: String, beforeSeq: Int? = nil, limit: Int? = nil) async throws -> ThreadPageResult {
        try await request(
            MethodsName.threadRead,
            params: ThreadPageParams(beforeSeq: beforeSeq, limit: limit, threadId: threadId)
        )
    }

    public func startHub() async throws -> WorkspaceRow {
        let result: WorkspaceResult = try await request(MethodsName.workspaceStartHub, params: Empty.object([:]))
        return result.workspace
    }

    /// The global conversation list is paged and may still contain cached rows.
    public func currentHubThread(workspaceID: String) async throws -> ThreadRow? {
        let page = try await threadList(workspaceId: workspaceID, limit: 1)
        return page.data.first {
            $0.workspaceId == workspaceID && $0.parentThreadId == nil && $0.hubHistory != true
                && ($0.archivedAt == nil || $0.archivedAt == .null)
        }
    }

    public func startConversation(workspaceID: String?, id: String, text: String, connection: String? = nil) async throws -> ThreadRow {
        let first = TurnStartParams(connection: connection, input: [UserInput(text: text, type: "text")], threadId: id)
        let result: ThreadResult = try await request(
            MethodsName.threadStart, params: ThreadStartParams(firstMessage: first, workspaceId: workspaceID)
        )
        return result.thread
    }

    public func threadStart(
        workspaceId: String? = nil,
        environmentId: String? = nil,
        title: String? = nil
    ) async throws -> ThreadResult {
        try await request(
            MethodsName.threadStart,
            params: ThreadStartParams(environmentId: environmentId, title: title, workspaceId: workspaceId)
        )
    }

    public func turnStart(threadId: String, input: [UserInput], connection: String? = nil, clientRequestId: String? = nil) async throws -> TurnResult {
        try await request(
            MethodsName.turnStart,
            params: TurnStartParams(clientRequestId: clientRequestId, connection: connection, input: input, threadId: threadId)
        )
    }

    public func turnSteer(threadId: String, expectedTurnId: String, input: [UserInput]) async throws -> TurnSteerResult {
        try await request(
            MethodsName.turnSteer,
            params: TurnSteerParams(expectedTurnId: expectedTurnId, input: input, threadId: threadId)
        )
    }

    public func turnInterrupt(threadId: String, turnId: String) async throws {
        let _: Empty = try await request(
            MethodsName.turnInterrupt,
            params: TurnInterruptParams(threadId: threadId, turnId: turnId)
        )
    }

    public func threadMarkRead(threadId: String) async throws -> ThreadResult {
        try await request(MethodsName.threadMarkRead, params: ThreadMarkReadParams(threadId: threadId))
    }

    public func threadRename(threadId: String, title: String) async throws -> ThreadResult {
        try await request(MethodsName.threadRename, params: ThreadRenameParams(threadId: threadId, title: title))
    }

    public func threadArchive(threadId: String, archived: Bool) async throws -> ThreadResult {
        try await request(
            MethodsName.threadArchive,
            params: ThreadArchiveParams(archived: .bool(archived), threadId: threadId)
        )
    }

    public func threadDelete(threadId: String) async throws {
        let _: Empty = try await request(
            MethodsName.threadDelete,
            params: ThreadDeleteParams(threadId: threadId)
        )
    }

    public func workspaceList() async throws -> WorkspaceListResult {
        try await request(MethodsName.workspaceList, params: Empty.object([:]))
    }

    // MARK: - Teardown

    /// Returns the close reason when the connection goes down, or nil when
    /// there is no connection to wait on (already closed).
    public func waitUntilClosed() async -> GatewayError? {
        guard peer != nil else { return nil }
        return await withCheckedContinuation { continuation in
            closedWaiters.append(continuation)
        }
    }

    /// Closes the connection and finishes the event stream. Idempotent.
    public func close(code: CloseCode? = nil, reason: String? = nil) async {
        guard let peer else { return }
        self.peer = nil
        readTask?.cancel()
        readTask = nil
        failAllPending()
        let waiters = closedWaiters
        closedWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: GatewayError.closed(code: code ?? .normal, reason: reason))
        }
        await peer.close(code: code ?? .normal, reason: reason ?? "client closed")
        eventContinuation.finish()
    }
}

// MARK: - JSONValue from Encodable

extension JSONValue {
    /// Encodes `value` and parses it back into a JSONValue tree.
    init(encoding value: some Encodable, encoder: JSONEncoder) throws {
        let data = try encoder.encode(value)
        self = try JSONValue.parse(data)
    }
}
