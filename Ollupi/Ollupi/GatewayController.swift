import Foundation
import Observation
import Network
import OllupiProtocol

/// Owns the `GatewaySession` and fans its state and events out into the
/// stores. Also mirrors the client's pending approvals and user-input
/// requests, which arrive without a notification and are polled while
/// connected.
@Observable
@MainActor
final class GatewayController {
    static let draftThreadID = "__draft__"

    private(set) var state: GatewaySession.State = .disconnected
    private(set) var serverInfo: GatewayClient.ServerInfoView?
    var lastError: String?
    var path: [String] = [] { didSet { threadList.visibleThread = path.last } }
    var drafts: [String: String] = [:] { didSet { saveDrafts() } }
    var agentDraft = "" { didSet { saveDrafts() } }
    var agentError: String?
    private(set) var startingAgent = false
    private var agentRequest: (text: String, id: String, thread: ThreadRow?)?
    var draftWorkspaceID: String?
    private var draftRequest: (text: String, connection: String?, id: String)?
    private var pendingSettings: ConnectionSettings?
    private var sending: Set<String> = []
    private var retries: [String: (text: String, connection: String?, id: String)] = [:]
    private(set) var models: ModelListResult?

    let threadList = ThreadListStore()
    let threadDetail = ThreadDetailStore()
    let agentDetail = ThreadDetailStore()
    private var agentVersion = 0
    private var activeHub: WorkspaceRow? {
        threadList.workspaces.first { $0.kind == .hub && ($0.archivedAt == nil || $0.archivedAt == .null) }
    }

    /// Approvals and user-input questions waiting on this client.
    private(set) var approvals: [PendingApproval] = []
    private(set) var pendingInputs: [PendingUserInput] = []

    private var session: GatewaySession?
    private var client: GatewayClient?
    private var observerTasks: [Task<Void, Never>] = []
    private var refreshTask: Task<Void, Never>?
    private var refreshVersion = 0
    private var storage: ConversationCache?
    private var cacheTask: Task<Void,Never>?
    private var draftTask: Task<Void,Never>?
    private var monitor: NWPathMonitor?
    private var probeTask: Task<Void,Never>?
    private var attemptStarted = ContinuousClock.now
    private var backgrounded = false
    private var cachedUI = false
    private(set) var connectionMS: Int?
    private(set) var probeMS: Int?
    private(set) var sendMS: Int?
    private(set) var networkType = "检测中"
    private(set) var timeline: [String] = []
    private(set) var checking = false
    private(set) var reconnects = 0
    private var reconnectStart: ContinuousClock.Instant?
    private var previousPath: NWPath?
    private var profile: ConnectionSettings?
    private var retryTask: Task<Void,Never>?

    /// Builds an authenticated HTTP request for a workspace file (image/video/PDF).
    func workspaceFileRequest(workspaceID: String, path: String) -> URLRequest? {
        guard let profile, !profile.token.isEmpty,
              let wsURL = try? gatewayWebSocketURL(from: profile.address),
              var components = URLComponents(url: wsURL, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = (components.scheme == "wss") ? "https" : "http"
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPath = trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        guard !encodedPath.isEmpty else { return nil }
        let encodedWS = workspaceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? workspaceID
        components.percentEncodedPath = "/workspaces/\(encodedWS)/files/\(encodedPath)"
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(profile.token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func log(_ event: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        timeline = Array((["\(time)  \(event)"] + timeline).prefix(30))
    }

    private func saveDrafts() {
        guard let storage else { return }
        draftTask?.cancel()
        draftTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, self.storage === storage else { return }
            await flushDrafts()
        }
    }

    private func flushDrafts() async {
        guard let storage else { return }
        do { try await storage.save(.init(agent: agentDraft, threads: drafts.filter { !$0.value.isEmpty })) }
        catch { threadList.cacheError = "草稿写入失败" }
    }

    private func prepareCache(_ settings: ConnectionSettings) {
        guard storage == nil else { return }
        do {
            let cache = try ConversationCache(key: settings.cacheKey)
            storage = cache
            threadDetail.storage = cache
            agentDetail.storage = cache
            cacheTask = Task { [weak self] in
                guard let self else { return }
                await threadList.prepare(cache)
                let saved = await cache.drafts()
                guard self.storage === cache else { return }
                if let saved {
                    drafts.merge(saved.threads) { existing, _ in existing }
                    if agentDraft.isEmpty { agentDraft = saved.agent }
                }
                cachedUI = !threadList.workspaces.isEmpty
                if let hub = activeHub, let row = threadList.threads.first(where: { $0.workspaceId == hub.id }),
                   agentDetail.threadId == nil, agentDraft.isEmpty {
                    await agentDetail.load(client: nil, threadId: row.id)
                }
            }
        } catch { threadList.cacheError = "本地缓存不可用" }
    }

    func resumeSaved() {
        guard state == .disconnected, !UserDefaults.standard.bool(forKey: "ollupi.manuallyDisconnected") else { return }
        let saved = ConnectionSettings.load()
        guard !saved.token.isEmpty, let url = try? gatewayWebSocketURL(from: saved.address) else { return }
        connect(url: url, settings: saved)
    }

    private func observePath() {
        guard monitor == nil else { return }
        let watcher = NWPathMonitor()
        monitor = watcher
        watcher.pathUpdateHandler = { [weak self, weak watcher] network in
            Task { @MainActor in
                guard let self, let watcher, self.monitor === watcher else { return }
                let previous = self.previousPath
                self.previousPath = network
                let online = network.status == .satisfied
                self.networkType = !online ? "无网络" : network.usesInterfaceType(.wifi) ? "Wi-Fi" :
                    network.usesInterfaceType(.cellular) ? "蜂窝网络" : "其他网络"
                self.threadList.allowHistory = online && !network.isExpensive && !network.isConstrained
                guard let previous, previous != network else { return }
                self.log("网络变化 · " + self.networkType)
                if online && !self.backgrounded { self.verifyConnection() }
            }
        }
        watcher.start(queue: DispatchQueue(label: "ai.ollupi.path"))
    }

    func background() {
        backgrounded = true
        threadList.cancelLoading()
        Task { await flushDrafts() }
    }

    func foreground() {
        backgrounded = false
        verifyConnection()
    }

    func verifyConnection() {
        guard let current = client, isConnected else {
            if case .failed = state { retryConnection() }
            return
        }
        guard !checking else { return }
        checking = true
        probeTask = Task { [weak self] in
            guard let self else { return }
            let began = ContinuousClock.now
            do {
                try await current.probe()
                guard self.client === current, !Task.isCancelled else { return }
                checking = false
                probeMS = began.elapsedMS
                log("网关响应 \(began.elapsedMS) ms")
                cancelRefresh()
                await refresh()
            } catch {
                guard self.client === current, !Task.isCancelled else { return }
                checking = false
                probeMS = nil
                log("连接探测失败，正在重连")
                await current.close()
            }
        }
    }

    func retryConnection() {
        guard let profile, let url = try? gatewayWebSocketURL(from: profile.address) else { return }
        connect(url: url, settings: profile)
    }
    private var pollTask: Task<Void, Never>?

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    var showsMainUI: Bool { serverInfo != nil || cachedUI }

    var connectionLabel: String {
        switch state {
        case .failed(let message): message
        case .disconnected: "未连接"
        case .connecting: "正在连接…"
        case .connected(let name, let version, let mismatch):
            mismatch ? "\(name) \(version) （协议版本不同）" : "\(name) \(version)"
        case .reconnecting(let attempt): "正在重连 · 第 \(attempt) 次"
        }
    }

    // MARK: Connection lifecycle

    func connect(url: URL, settings: ConnectionSettings) {
        teardownObservers()
        if let previous = session { Task { await previous.stop() } }
        lastError = nil
        profile = settings
        attemptStarted = .now
        observePath()
        if ConnectionSettings.load().cacheKey == settings.cacheKey { prepareCache(settings) }
        pendingSettings = settings
        state = .connecting
        let session = GatewaySession {
            try WebSocketTransport(url: url, token: settings.token, clientID: settings.clientID, secret: settings.secret)
        }
        self.session = session
        observerTasks.append(Task { [weak self] in
            for await newState in session.states {
                if case .failed = newState { await self?.cacheTask?.value }
                guard self?.session === session else { return }
                self?.handleState(newState)
            }
        })
        observerTasks.append(Task { [weak self] in
            for await event in session.events {
                guard self?.session === session else { return }
                await self?.handleEvent(event)
            }
        })
        Task { if self.session === session { await session.start() } }
    }

    func disconnect() async {
        UserDefaults.standard.set(true, forKey: "ollupi.manuallyDisconnected")
        await flushDrafts()
        teardownObservers()
        let session = self.session
        self.session = nil
        client = nil
        serverInfo = nil
        state = .disconnected
        lastError = nil
        approvals = []
        pendingInputs = []
        clearData()
        await session?.stop()
    }

    private func clearData() {
        retryTask?.cancel()
        monitor?.cancel()
        monitor = nil
        previousPath = nil
        profile = nil
        cacheTask?.cancel()
        draftTask?.cancel()
        cachedUI = false
        storage = nil
        timeline = []
        reconnects = 0
        reconnectStart = nil
        probeMS = nil
        connectionMS = nil
        sendMS = nil
        pendingSettings = nil
        path = []
        agentDraft = ""
        agentError = nil
        agentRequest = nil
        drafts = [:]
        retries = [:]
        models = nil
        sending = []
        cancelRefresh()
        agentDetail.clearSession()
        threadList.reset()
        threadDetail.clearSession()
    }

    private func teardownObservers() {
        retryTask?.cancel()
        probeTask?.cancel()
        checking = false
        observerTasks.forEach { $0.cancel() }
        observerTasks.removeAll()
        pollTask?.cancel()
        pollTask = nil
    }

    private func handleState(_ newState: GatewaySession.State) {
        state = newState
        switch newState {
        case .connected:
            Task { await onConnected() }
        case .failed(let message):
            cancelRefresh()
            probeTask?.cancel()
            checking = false
            client = nil
            pollTask?.cancel()
            approvals = []
            pendingInputs = []
            if let failed = session {
                session = nil
                Task { await failed.stop() }
            }
            if showsMainUI && !message.contains("Another client") {
                log("暂时离线，可继续阅读缓存")
                let cause = message.lowercased()
                if ["401", "403", "unauthorized", "forbidden"].contains(where: cause.contains) {
                    lastError = "访问被拒绝，请断开连接后检查凭据。"
                    return
                }
                retryTask?.cancel()
                retryTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    guard let self, !backgrounded, case .failed = state else { return }
                    retryConnection()
                }
            } else {
                serverInfo = nil
                clearData()
                lastError = message
            }
        case .disconnected, .connecting, .reconnecting:
            if case .reconnecting(let attempt) = newState, attempt == 1 {
                reconnects += 1
                reconnectStart = .now
                log("连接中断")
            }
            if case .connecting = newState { attemptStarted = .now }
            probeTask?.cancel()
            checking = false
            cancelRefresh()
            client = nil
            approvals = []
            pendingInputs = []
            pollTask?.cancel()
        }
    }

    private func onConnected() async {
        guard let session, let current = await session.currentClient() else { return }
        guard self.session === session, isConnected else { return }
        client = current
        let info = await current.serverInfoView()
        guard current === client else { return }
        connectionMS = attemptStarted.elapsedMS
        if let start = reconnectStart { log("恢复连接 \(start.elapsedMS) ms"); reconnectStart = nil }
        else { log("连接成功 \(attemptStarted.elapsedMS) ms") }
        if let settings = pendingSettings { prepareCache(settings) }
        await cacheTask?.value
        guard current === client, self.session === session else { return }
        UserDefaults.standard.set(false, forKey: "ollupi.manuallyDisconnected")
        serverInfo = info
        lastError = nil
        if let settings = pendingSettings, !settings.save() { lastError = "无法保存连接到钥匙串。" }
        pendingSettings = nil
        startPolling()
        Task { await reloadModels() }
        await refresh()
    }

    private func reloadModels() async {
        guard let current = client, let list = try? await current.modelList(),
              current === client, list.seq >= (models?.seq ?? -1) else { return }
        models = list
    }

    private func cancelRefresh() {
        refreshVersion += 1
        refreshTask?.cancel()
        refreshTask = nil
        threadDetail.cancelLoad()
        agentDetail.cancelLoad()
        agentVersion += 1
        threadList.cancelLoading()
    }

    func refresh() async {
        guard let current = client, isConnected else { return }
        if let refreshTask { await refreshTask.value; return }
        refreshVersion += 1
        let version = refreshVersion
        let task = Task {
            // An existing detail needs only its thread ID. Never put it behind list paging.
            guard client === current, version == refreshVersion, !backgrounded else { return }
            let detailTask = Task {
                guard client === current, version == refreshVersion else { return }
                if let id = threadDetail.threadId, threadDetail.visible {
                    await threadDetail.load(client: current, threadId: id)
                } else if !threadDetail.visible { threadDetail.needsRefresh = true }
            }
            let hub = activeHub?.id
            let agentTask = Task {
                guard client === current, version == refreshVersion, hub != nil else { return }
                await syncAgent(refresh: true)
            }
            await threadList.reload(client: current)
            guard client === current, version == refreshVersion else { return }
            if hub == nil || hub != activeHub?.id { await syncAgent(refresh: true) }
            await detailTask.value
            await agentTask.value
            if client === current { await refreshRequests() }
        }
        refreshTask = task
        await task.value
        if version == refreshVersion { refreshTask = nil }
    }

    func reloadDetail(_ store: ThreadDetailStore) async {
        guard let client, let id = store.threadId else { return }
        await store.load(client: client, threadId: id)
    }

    /// Approvals and user-input requests park inside the client with no event,
    /// so mirror them periodically while connected.
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                await self?.refreshRequests()
            }
        }
    }

    // MARK: Events

    private func handleEvent(_ event: GatewayEvent) async {
        switch event {
        case .workspaceChanged(let note):
            threadList.upsertWorkspace(note.workspace)
            if note.workspace.kind == .hub { Task { await syncAgent() } }
        case .other(let method, _) where method == NotificationsName.settingsChanged:
            // Account defaults can change independently of the provider catalog.
            Task { await reloadModels() }
        case .modelChanged(let note):
            if note.seq >= (models?.seq ?? -1) {
                models = ModelListResult(data: note.data, default: note.default, seq: note.seq)
            }
        case .threadChanged(let note):
            if let thread = note.thread {
                threadList.upsert(thread)
                deliver(event, to: note.threadId)
                if isHub(thread.workspaceId) && thread.parentThreadId == nil {
                    let current = thread.hubHistory != true && (thread.archivedAt == nil || thread.archivedAt == .null)
                    if current != (agentDetail.threadId == thread.id) {
                        Task { await syncAgent() }
                    }
                }
            } else {
                threadList.remove(threadId: note.threadId)
                drafts[note.threadId] = nil
                if threadDetail.threadId == note.threadId { path = [] }
                if agentDetail.threadId == note.threadId { agentVersion += 1 }
                agentDetail.forget(note.threadId)
                threadDetail.forget(note.threadId)
            }
        case .itemChanged(let note): deliver(event, to: note.threadId)
        case .itemDelta(let note):
            deliver(event, to: note.threadId)
            return
        case .turnChanged(let note): deliver(event, to: note.threadId)
        case .errorNotification(let note):
            lastError = note.message
        default:
            break
        }
        await refreshRequests()
    }

    private func deliver(_ event: GatewayEvent, to id: String) {
        for detail in [agentDetail, threadDetail] where detail.threadId == id {
            detail.receive(event)
        }
    }

    private func refreshRequests() async {
        guard let client else { return }
        let pending = await client.currentApprovals()
        let inputs = await client.currentUserInputs()
        guard self.client === client else { return }
        approvals = pending
        pendingInputs = inputs
    }

    // MARK: Workspaces and threads

    // Resolve by workspace even when the hub is outside the global list's first page.
    // Leave a first draft visible if the other device starts while we type.
    func syncAgent(refresh: Bool = false) async {
        guard let client, !startingAgent else { return }
        agentVersion += 1
        let version = agentVersion
        guard let hub = activeHub else {
            agentError = nil
            agentDetail.reset()
            return
        }
        do {
            let row = try await client.currentHubThread(workspaceID: hub.id)
            guard self.client === client, version == agentVersion, !startingAgent else { return }
            threadList.setCurrentHub(row, workspace: hub.id)
            guard let row else {
                agentError = nil
                agentDetail.reset()
                return
            }
            if agentDetail.threadId == nil && !agentDraft.isEmpty { return }
            if refresh || agentDetail.threadId != row.id { await openAgent(row.id) }
        } catch {
            guard self.client === client, version == agentVersion else { return }
            agentError = "无法加载 Super Agent：\(error.localizedDescription)"
        }
    }

    private func openAgent(_ id: String) async {
        guard let client else { return }
        agentError = nil
        await agentDetail.load(client: client, threadId: id)
    }

    func selectWorkspace(_ id: String?) {
        threadList.select(id, client: client)
    }

    func openThread(_ threadId: String) async {
        path = [threadId]
        await threadDetail.load(client: client, threadId: threadId)
    }

    func isHub(_ id: String) -> Bool {
        threadList.workspaces.contains { $0.id == id && $0.kind == .hub }
    }

    func sendToAgent() async -> Bool {
        let text = agentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let client, isConnected, !startingAgent, !text.isEmpty else { return false }
        agentVersion += 1
        startingAgent = true
        agentError = nil
        defer { startingAgent = false }
        do {
            let hub: WorkspaceRow
            if let existing = activeHub {
                hub = existing
            } else {
                hub = try await client.startHub()
                guard self.client === client else { return false }
                threadList.upsertWorkspace(hub)
            }
            guard hub.kind == .hub else { throw GatewayError.protocolError("服务器未提供 Super Agent 工作区") }
            // Retry the original operation even when an interrupted start has
            // since appeared in thread/list. Its UUID is the idempotency key.
            if agentRequest?.text != text {
                let current = try await client.currentHubThread(workspaceID: hub.id)
                guard self.client === client else { return false }
                agentRequest = (text, UUID().uuidString.lowercased(), current)
            }
            guard let request = agentRequest else { return false }
            let row: ThreadRow
            if let current = request.thread {
                _ = try await client.turnStart(threadId: current.id, input: [UserInput(text: text, type: "text")],
                                               clientRequestId: request.id)
                row = current
            } else {
                row = try await client.startConversation(workspaceID: hub.id, id: request.id, text: text)
            }
            guard self.client === client else { return false }
            if agentDraft.trimmingCharacters(in: .whitespacesAndNewlines) == text { agentDraft = "" }
            agentRequest = nil
            if row.hubHistory == true || (row.archivedAt != nil && row.archivedAt != .null) {
                agentDetail.reset()
                Task { await syncAgent() }
            } else {
                await openAgent(row.id)
            }
            return true
        } catch {
            guard self.client === client else { return false }
            agentError = "未能确认发送，草稿已保留。\(error.localizedDescription)"
            return false
        }
    }

    func newThread() {
        draftWorkspaceID = threadList.selectedWorkspaceId
        draftRequest = nil
        threadDetail.reset()
        path = [Self.draftThreadID]
    }

    func loadOlderItems(in threadDetail: ThreadDetailStore) async {
        guard let threadId = threadDetail.threadId,
            let oldest = threadDetail.items.map(\.seq).min() else { return }
        do {
            if let page = await storage?.page(threadId, before: oldest), threadDetail.threadId == threadId {
                threadDetail.prepend(page: page)
                return
            }
            guard let client else { lastError = "更早的消息尚未缓存"; return }
            let page = try await client.threadRead(threadId: threadId, beforeSeq: oldest, limit: 100)
            guard self.client === client else { return }
            try? await storage?.save(page, before: oldest)
            guard threadDetail.threadId == threadId else { return }
            threadDetail.prepend(page: page)
        } catch {
            lastError = "Load older items failed: \(error.localizedDescription)"
        }
    }

    // MARK: Turns

    func isSending(_ id: String) -> Bool { sending.contains(id) }

    func send(text: String, threadId: String, in detail: ThreadDetailStore) async {
        guard let client, isConnected else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, sending.insert(threadId).inserted else { return }
        defer { sending.remove(threadId) }
        let connection = detail.chosenConnection
        if threadId == Self.draftThreadID {
            let key: String
            if let previous = draftRequest, previous.text == trimmed, previous.connection == connection {
                key = previous.id
            } else {
                key = UUID().uuidString.lowercased()
            }
            draftRequest = (trimmed, connection, key)
            let start = ContinuousClock.now
            do {
                let row = try await client.startConversation(
                    workspaceID: draftWorkspaceID,
                    id: key,
                    text: trimmed,
                    connection: connection
                )
                guard self.client === client else { return }
                sendMS = start.elapsedMS
                draftRequest = nil
                threadList.upsert(row)
                if drafts[threadId] == text { drafts[threadId] = nil }
                if detail.chosenConnection == connection { detail.chosenConnection = nil }
                if path.last == Self.draftThreadID {
                    path = [row.id]
                    await threadDetail.load(client: client, threadId: row.id)
                }
            } catch {
                if self.client === client { lastError = "发送失败，草稿已保留：\(error.localizedDescription)" }
            }
            return
        }
        guard detail.threadId == threadId else { return }
        let previous = retries[threadId]
        let key: String
        if let previous, previous.text == text, previous.connection == connection { key = previous.id }
        else { key = UUID().uuidString.lowercased() }
        retries[threadId] = (text, connection, key)
        let start = ContinuousClock.now
        do {
            _ = try await client.turnStart(
                threadId: threadId,
                input: [UserInput(text: trimmed, type: "text")],
                connection: connection,
                clientRequestId: key
            )
            guard self.client === client else { return }
            sendMS = start.elapsedMS
            retries[threadId] = nil
            if detail.threadId == threadId, detail.chosenConnection == connection { detail.chosenConnection = nil }
            if drafts[threadId] == text { drafts[threadId] = nil }
        } catch {
            if self.client === client { lastError = "发送失败，草稿已保留：\(error.localizedDescription)" }
        }
    }

    func interrupt(in threadDetail: ThreadDetailStore) async {
        guard let client, let threadId = threadDetail.threadId,
            let turn = threadDetail.activeTurn else { return }
        do {
            try await client.turnInterrupt(threadId: threadId, turnId: turn.id)
        } catch {
            lastError = "Interrupt failed: \(error.localizedDescription)"
        }
    }

    // MARK: Approvals and user input

    func approvals(forThreadId threadId: String?) -> [PendingApproval] {
        guard let threadId else { return [] }
        return approvals.filter { $0.request.threadId == threadId }
    }

    func pendingInputs(forThreadId threadId: String?) -> [PendingUserInput] {
        guard let threadId else { return [] }
        return pendingInputs.filter { $0.request.threadId == threadId }
    }

    func respond(to approval: PendingApproval, decision: Decision) async {
        guard let client else { return }
        do {
            try await client.resolveApproval(approvalId: approval.approvalId, decision: decision)
            approvals.removeAll { $0.id == approval.id }
        } catch {
            lastError = "Approval failed: \(error.localizedDescription)"
        }
    }

    func respond(to input: PendingUserInput, answers: UserInputAnswers) async {
        guard let client else { return }
        do {
            try await client.resolveUserInput(itemId: input.itemId, answers: answers)
            pendingInputs.removeAll { $0.id == input.id }
        } catch {
            lastError = "Answer failed: \(error.localizedDescription)"
        }
    }

    func skipInput(_ input: PendingUserInput) async {
        guard let client else { return }
        do {
            try await client.resolveUserInput(itemId: input.itemId, answers: [:], skipped: true)
            pendingInputs.removeAll { $0.id == input.id }
        } catch {
            lastError = "Skip failed: \(error.localizedDescription)"
        }
    }
}
