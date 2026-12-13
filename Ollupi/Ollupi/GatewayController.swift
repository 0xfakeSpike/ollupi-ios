import Foundation
import Observation
import OllupiProtocol

/// Owns the `GatewaySession` and fans its state and events out into the
/// stores. Also mirrors the client's pending approvals and user-input
/// requests, which arrive without a notification and are polled while
/// connected.
@Observable
@MainActor
final class GatewayController {
    private(set) var state: GatewaySession.State = .disconnected
    private(set) var serverInfo: GatewayClient.ServerInfoView?
    var lastError: String?
    var path: [String] = []
    var drafts: [String: String] = [:]
    var agentDraft = ""
    var agentError: String?
    private(set) var startingAgent = false
    private var agentRequest: (text: String, id: String, thread: ThreadRow?)?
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
    private var lastSync: Date?
    private var pollTask: Task<Void, Never>?

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    var showsMainUI: Bool { serverInfo != nil }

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
        pendingSettings = settings
        state = .connecting
        let session = GatewaySession {
            try WebSocketTransport(url: url, token: settings.token, clientID: settings.clientID, secret: settings.secret)
        }
        self.session = session
        observerTasks.append(Task { [weak self] in
            for await newState in session.states {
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
            client = nil
            serverInfo = nil
            pollTask?.cancel()
            approvals = []
            pendingInputs = []
            if let failed = session {
                session = nil
                Task { await failed.stop() }
            }
            clearData()
            lastError = message
        case .disconnected, .connecting, .reconnecting:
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
        if let settings = pendingSettings { threadList.prepare(key: settings.cacheKey) }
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
        lastSync = nil
        threadList.cancelLoading()
    }

    func refresh(foreground: Bool = false) async {
        guard let current = client, isConnected else { return }
        if let refreshTask { await refreshTask.value; return }
        if foreground, let lastSync, Date().timeIntervalSince(lastSync) < 15 { return }
        refreshVersion += 1
        let version = refreshVersion
        let task = Task {
            let open = threadDetail.threadId
            let revision = threadDetail.revision
            await threadList.reload(client: current)
            guard client === current, version == refreshVersion, threadList.error == nil else { return }
            if let open, open == threadDetail.threadId, revision == threadDetail.revision, !threadDetail.isLoading {
                if threadDetail.visible { await threadDetail.load(client: current, threadId: open) }
                else { threadDetail.needsRefresh = true }
            }
            guard client === current, version == refreshVersion else { return }
            await syncAgent(refresh: true)
            guard client === current, version == refreshVersion else { return }
            threadList.continueInBackground(client: current)
            lastSync = Date()
            await refreshRequests()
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

    func loadMoreThreads() async {
        guard let client else { return }
        await threadList.loadMore(client: client)
    }

    func openThread(_ threadId: String) async {
        guard let client else { return }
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

    func newThread() async {
        guard let client else { return }
        let workspaceId = threadList.selectedWorkspaceId
        do {
            let result = try await client.threadStart(workspaceId: workspaceId)
            guard self.client === client else { return }
            threadList.upsert(result.thread)
            await openThread(result.thread.id)
        } catch {
            lastError = "New thread failed: \(error.localizedDescription)"
        }
    }

    func loadOlderItems(in threadDetail: ThreadDetailStore) async {
        guard let client,
            let threadId = threadDetail.threadId,
            let oldest = threadDetail.items.map(\.seq).min() else { return }
        do {
            let page = try await client.threadRead(threadId: threadId, beforeSeq: oldest)
            guard threadDetail.threadId == threadId else { return }
            threadDetail.prepend(page: page)
        } catch {
            lastError = "Load older items failed: \(error.localizedDescription)"
        }
    }

    // MARK: Turns

    func isSending(_ id: String) -> Bool { sending.contains(id) }

    func send(text: String, threadId: String, in detail: ThreadDetailStore) async {
        guard let client, isConnected, detail.threadId == threadId else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, sending.insert(threadId).inserted else { return }
        defer { sending.remove(threadId) }
        let connection = detail.chosenConnection
        let previous = retries[threadId]
        let key: String
        if let previous, previous.text == text, previous.connection == connection { key = previous.id }
        else { key = UUID().uuidString.lowercased() }
        retries[threadId] = (text, connection, key)
        do {
            _ = try await client.turnStart(
                threadId: threadId,
                input: [UserInput(text: trimmed, type: "text")],
                connection: connection,
                clientRequestId: key
            )
            guard self.client === client else { return }
            retries[threadId] = nil
            if detail.threadId == threadId, detail.chosenConnection == connection { detail.chosenConnection = nil }
            if drafts[threadId] == text { drafts[threadId] = nil }
        } catch {
            if self.client === client { lastError = "发送失败，草稿已保留：\(error.localizedDescription)" }
        }
    }

    func interrupt(in threadDetail: ThreadDetailStore) async {
        guard let client,
            let threadId = threadDetail.threadId,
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
