import Foundation
import Observation
import OllupiProtocol

@Observable @MainActor
final class ThreadListStore {
    private(set) var workspaces: [WorkspaceRow] = []
    private(set) var threads: [ThreadRow] = []
    private var archived: [ThreadRow] = []
    enum Phase: String {
        case workspaces = "正在加载工作区…"
        case threads = "正在更新当前工作区…"
    }
    private(set) var phase: Phase?
    var isLoading: Bool { phase != nil }
    var selectedWorkspaceId: String?
    var error: String?
    var cacheError: String?
    var allowHistory = false
    var lastListMS: Int?
    var lastWorkspaceMS: Int?
    private var syncTask: Task<Void, Never>?
    private var generation = 0
    private var scan = 0
    var visibleThread: String?
    private var warmed = Set<String>()
    private var changed = Set<String>()
    private var changedWorkspaces = Set<String>()
    private var cache: ConversationCache?
    private var saveTask: Task<Void, Never>?
    private var restored = false

    enum Grouping: String, CaseIterable {
        case waiting = "待处理", active = "进行中", today = "今天", yesterday = "昨天", earlier = "更早"
    }

    func inbox(matching query: String) -> (names: [String: String], sections: [Grouping: [ThreadRow]]) {
        let names = Dictionary(workspaces.map { ($0.id, $0.name) }, uniquingKeysWith: { _, last in last })
        let hubs = Set(workspaces.filter { $0.kind == .hub }.map(\.id))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = threads.filter {
            isConversation($0, hubs: hubs) &&
            (selectedWorkspaceId == nil || selectedWorkspaceId == $0.workspaceId) &&
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || names[$0.workspaceId]?.localizedCaseInsensitiveContains(term) == true)
        }
        let calendar = Calendar.current
        let sections = Dictionary(grouping: rows) { thread -> Grouping in
            switch thread.status {
            case .waitingOnApproval, .waitingOnUserInput, .waitingOnClient: return .waiting
            case .active: return .active
            case .idle:
                if calendar.isDateInToday(thread.updatedAt) { return .today }
                if calendar.isDateInYesterday(thread.updatedAt) { return .yesterday }
                return .earlier
            }
        }
        return (names, sections)
    }

    private func isConversation(_ thread: ThreadRow, hubs: Set<String>) -> Bool {
        !hubs.contains(thread.workspaceId) && thread.role != .hubMainAgent
    }

    var waitingCount: Int {
        let hubs = Set(workspaces.filter { $0.kind == .hub }.map(\.id))
        return threads.count {
            [.waitingOnApproval, .waitingOnUserInput, .waitingOnClient].contains($0.status)
                && isConversation($0, hubs: hubs)
        }
    }

    func prepare(_ storage: ConversationCache) async {
        cache = storage
        let snapshot = await storage.snapshot()
        guard cache === storage, !restored else { return }
        restored = true
        guard let snapshot else { return }
        workspaces = snapshot.workspaces
        selectedWorkspaceId = snapshot.selected
        threads = snapshot.threads.filter { !$0.isArchived }
        archived = snapshot.threads.filter(\.isArchived)
        sortThreads()
    }

    func cancelLoading() {
        generation += 1
        scan += 1
        syncTask?.cancel()
        phase = nil
    }

    func reload(client: GatewayClient) async {
        cancelLoading()
        let request = generation
        error = nil
        phase = .workspaces
        changedWorkspaces = []
        do {
            let begin = ContinuousClock.now
            let result = try await client.workspaceList()
            guard request == generation else { return }
            lastWorkspaceMS = begin.elapsedMS
            workspaces = result.data.filter { !changedWorkspaces.contains($0.id) }
                + workspaces.filter { changedWorkspaces.contains($0.id) }
            let valid = Set(workspaces.filter(\.isAvailable).map(\.id))
            if let selectedWorkspaceId, !valid.contains(selectedWorkspaceId) { self.selectedWorkspaceId = nil }
            let missing = (threads + archived).filter { !valid.contains($0.workspaceId) }
            for row in missing { remove(threadId: row.id) }
            phase = nil
            persist()
            synchronize(client: client)
        } catch {
            guard request == generation else { return }
            phase = nil
            self.error = "工作区加载失败：\(error.localizedDescription)"
        }
    }

    func select(_ id: String?, client: GatewayClient?) {
        selectedWorkspaceId = id
        persist()
        if let client, phase != .workspaces { synchronize(client: client) }
    }

    // First a small, scoped page. The "all" screen is a local merge, never
    // a gateway request without a workspace. Changing selection supersedes the scan.
    private func synchronize(client: GatewayClient) {
        scan += 1
        let token = scan
        syncTask?.cancel()
        changed = []
        warmed = []
        error = nil
        let recent = Dictionary(grouping: threads, by: \.workspaceId).mapValues { $0.map(\.updatedAt).max()! }
        let ordered = workspaces.filter { $0.kind != .hub && $0.isAvailable }
            .sorted { (recent[$0.id] ?? $0.updatedAt) > (recent[$1.id] ?? $1.updatedAt) }
        let ids = ordered.filter { $0.id == selectedWorkspaceId }.map(\.id)
            + ordered.filter { $0.id != selectedWorkspaceId }.map(\.id)
        phase = ids.isEmpty ? nil : .threads
        syncTask = Task { [weak self] in
            guard let self else { return }
            var tails: [(String, WireCursor, Set<String>)] = []
            for id in ids {
                guard scan == token, !Task.isCancelled else { return }
                do {
                    var seen = Set<String>()
                    let next = try await fetch(client, id, false, nil, &seen, token)
                    if let next { tails.append((id, next, seen)) }
                    if id == ids.first { phase = nil }
                    // Start with the newest changed rows in the selected workspace.
                    if selectedWorkspaceId == id {
                        await warm(client, rows: threads.filter { $0.workspaceId == id && seen.contains($0.id) }, limit: 3)
                    }
                } catch {
                    guard token == scan else { return }
                    if id == ids.first { phase = nil }
                    self.error = "部分工作区未同步，已保留缓存。"
                    if error is URLError { return }
                }
            }
            guard token == scan else { return }
            await warm(client, rows: threads, limit: 6)
            // Reconcile older pages scoped to their original workspace.
            for (id, cursor, initial) in tails {
                guard token == scan else { return }
                await reconcile(client, id, false, cursor, initial, token)
            }
            guard token == scan else { return }
            for id in ids {
                guard token == scan else { return }
                await reconcile(client, id, true, nil, [], token)
            }
            guard token == scan else { return }
            if self.error == nil, let cache {
                do { try await cache.prunePages(keeping: Set((threads + archived).map(\.id))) }
                catch { cacheError = "本地历史清理失败" }
            }
            guard token == scan, allowHistory else { return }
            await warm(client, rows: threads, limit: Int.max)
            await warm(client, rows: archived, limit: Int.max)
            await fillHistory(client, rows: threads + archived)
        }
    }

    private func reconcile(_ client: GatewayClient, _ id: String, _ archive: Bool,
                           _ initial: WireCursor?, _ ids: Set<String>, _ token: Int) async {
        var cursor = initial
        var seen = ids
        do {
            repeat {
                try Task.checkCancellation()
                cursor = try await fetch(client, id, archive, cursor, &seen, token)
            } while cursor != nil
        } catch {
            if scan == token { self.error = "部分历史列表未同步，已保留缓存。" }
        }
    }

    // Dates in the gateway's sorting key contain nanoseconds. Round-tripping through
    // Foundation.Date can skip rows on the boundary, so echo the exact wire strings.
    private struct WireCursor: Codable {
        let id, createdAt, updatedAt: String
    }
    private struct Request: Encodable {
        let workspaceId: String
        let after: WireCursor?
        let archived: Bool
        let limit: Int
    }
    private struct Page: Decodable {
        let data: [ThreadRow]
        let hasMore: Bool
        let next: WireCursor?

        init(from decoder: Decoder) throws {
            let result = try ThreadListResult(from: decoder)
            data = result.data
            hasMore = result.hasMore
            struct Keys: Decodable { let data: [WireCursor] }
            next = hasMore ? try Keys(from: decoder).data.last : nil
        }
    }

    private func fetch(_ client: GatewayClient, _ id: String, _ archive: Bool,
                       _ cursor: WireCursor?, _ seen: inout Set<String>, _ token: Int) async throws -> WireCursor? {
        let begin = ContinuousClock.now
        let params = Request(workspaceId: id, after: cursor, archived: archive, limit: cursor == nil && !archive ? 20 : 100)
        let result: Page = try await client.request(MethodsName.threadList, params: params)
        guard token == scan else { throw CancellationError() }
        guard result.data.allSatisfy({ $0.workspaceId == id && $0.isArchived == archive }),
              !result.hasMore || (result.data.last.map { !seen.contains($0.id) } ?? false)
        else { throw GatewayError.protocolError("无效的工作区分页") }
        if cursor == nil && !archive && (id == selectedWorkspaceId || phase == .threads) { lastListMS = begin.elapsedMS }
        for row in result.data {
            seen.insert(row.id)
            if !changed.contains(row.id) { merge(row) }
        }
        if !result.hasMore {
            let missing = (archive ? archived : threads).filter {
                $0.workspaceId == id && !seen.contains($0.id) && !changed.contains($0.id)
            }
            for row in missing {
                if archive { archived.removeAll { $0.id == row.id } }
                else { threads.removeAll { $0.id == row.id } }
            }
        }
        sortThreads()
        persist()
        return result.next
    }

    // Background reads never resume a thread or cause approval delivery.
    private func warm(_ client: GatewayClient, rows: [ThreadRow], limit: Int) async {
        guard let cache else { return }
        let hub = workspaces.first { $0.kind == .hub }?.id
        let recent = rows.filter { $0.workspaceId != hub }.sorted { $0.updatedAt > $1.updatedAt }
        for row in recent.prefix(limit) {
            guard !Task.isCancelled, limit != Int.max || allowHistory else { return }
            guard row.id != visibleThread, !changed.contains(row.id), warmed.insert(row.id).inserted else { continue }
            if await cache.isCurrent(row) { continue }
            do {
                try Task.checkCancellation()
                if limit == Int.max { try await Task.sleep(for: .milliseconds(300)) }
                let page = try await client.threadRead(threadId: row.id, limit: 24)
                try Task.checkCancellation()
                guard page.thread.id == row.id, !changed.contains(row.id) else { continue }
                try await cache.save(page)
            } catch is CancellationError { return }
            catch is URLError { return }
            catch { cacheError = "部分对话暂未缓存" }
        }
    }

    private func fillHistory(_ client: GatewayClient, rows: [ThreadRow]) async {
        guard let cache else { return }
        for row in rows.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard allowHistory, !Task.isCancelled else { return }
            var current = await cache.page(row.id)
            var before = Int.max
            while let page = current, page.hasMore, let oldest = page.items.map(\.seq).min(),
                  oldest > 0, oldest < before, !changed.contains(row.id) {
                guard allowHistory, !Task.isCancelled else { return }
                before = oldest
                if let cached = await cache.page(row.id, before: oldest) {
                    current = cached
                    continue
                }
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    let earlier = try await client.threadRead(threadId: row.id, beforeSeq: oldest, limit: 100)
                    try Task.checkCancellation()
                    guard earlier.thread.id == row.id, !changed.contains(row.id) else { break }
                    try await cache.save(earlier, before: oldest)
                    current = earlier
                } catch { return }
            }
        }
    }

    private func persist() {
        guard let cache else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, self.cache === cache else { return }
            do { try await cache.save(.init(workspaces: workspaces, threads: threads + archived, selected: selectedWorkspaceId)) }
            catch { cacheError = "本地索引写入失败" }
        }
    }

    func upsertWorkspace(_ row: WorkspaceRow) {
        changedWorkspaces.insert(row.id)
        workspaces.removeAll { $0.id == row.id }
        workspaces.append(row)
        if !row.isAvailable {
            if selectedWorkspaceId == row.id { selectedWorkspaceId = nil }
            threads.removeAll { $0.workspaceId == row.id }
            archived.removeAll { $0.workspaceId == row.id }
        }
        persist()
    }

    private func merge(_ row: ThreadRow) {
        threads.removeAll { $0.id == row.id }
        archived.removeAll { $0.id == row.id }
        if row.hubHistory == true || row.parentThreadId != nil ||
            workspaces.contains(where: { $0.id == row.workspaceId && !$0.isAvailable }) { return }
        if row.isArchived { archived.append(row) } else { threads.append(row) }
    }

    func setCurrentHub(_ row: ThreadRow?, workspace: String) {
        threads.removeAll { $0.workspaceId == workspace && $0.id != row?.id }
        if let row { upsert(row) } else { persist() }
    }

    func upsert(_ row: ThreadRow) {
        changed.insert(row.id)
        merge(row)
        sortThreads()
        persist()
    }

    func remove(threadId: String) {
        changed.insert(threadId)
        threads.removeAll { $0.id == threadId }
        archived.removeAll { $0.id == threadId }
        if let cache { Task { try? await cache.remove(threadId) } }
        persist()
    }

    func reset() {
        cancelLoading()
        saveTask?.cancel()
        cache = nil
        restored = false
        lastListMS = nil
        lastWorkspaceMS = nil
        allowHistory = false
        visibleThread = nil
        changed = []
        changedWorkspaces = []
        error = nil
        cacheError = nil
        workspaces = []
        threads = []
        archived = []
        selectedWorkspaceId = nil
    }

    private func sortThreads() {
        func priority(_ status: ThreadStatus) -> Int {
            switch status {
            case .waitingOnApproval, .waitingOnUserInput, .waitingOnClient: 0
            case .active: 1
            case .idle: 2
            }
        }
        threads.sort { lhs, rhs in
            let a = priority(lhs.status), b = priority(rhs.status)
            if a != b { return a < b }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id > rhs.id
        }
    }
}

private extension ThreadRow {
    var isArchived: Bool { archivedAt != nil && archivedAt != .null }
}

extension ContinuousClock.Instant {
    var elapsedMS: Int { Int(duration(to: .now) / .milliseconds(1)) }
}

private extension WorkspaceRow {
    var isAvailable: Bool { archivedAt == nil || archivedAt == .null }
}
