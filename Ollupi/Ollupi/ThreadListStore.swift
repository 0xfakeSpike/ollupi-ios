import Foundation
import Observation
import OllupiProtocol

/// Workspaces plus the thread list for the selected workspace, kept in sync
/// with `threadChanged` / `workspaceChanged` notifications.
@Observable
@MainActor
final class ThreadListStore {
    private(set) var workspaces: [WorkspaceRow] = []
    private(set) var threads: [ThreadRow] = []
    private(set) var hasMore = false
    enum Phase: String {
        case workspaces = "正在加载工作区…"
        case threads = "正在加载对话列表…"
        case older = "正在加载更早的对话…"
    }
    private(set) var phase: Phase?
    var isLoading: Bool { phase != nil }
    var selectedWorkspaceId: String?
    var error: String?
    private var pagination: Task<Void, Never>?
    private var generation = 0
    private var afterCursor: ThreadCursor?
    private var seen = Set<String>()
    private var changed = Set<String>()
    private var changedWorkspaces = Set<String>()
    private var cacheKey: String?
    private var saveTask: Task<Void, Never>?

    func prepare(key: String) {
        cacheKey = key
        phase = .workspaces
    }

    func cancelLoading() {
        generation += 1
        pagination?.cancel()
        phase = nil
    }

    func reload(client: GatewayClient) async {
        cancelLoading()
        let request = generation
        error = nil
        phase = .workspaces
        afterCursor = nil
        hasMore = false
        seen = []
        changed = []
        changedWorkspaces = []
        if let cacheKey, workspaces.isEmpty, threads.isEmpty {
            let cached = await ConversationIndex.shared.read(key: cacheKey)
            guard request == generation else { return }
            if let cached {
                workspaces += cached.workspaces.filter { !changedWorkspaces.contains($0.id) }
                threads += cached.threads.filter { !changed.contains($0.id) }
                sortThreads()
            }
        }
        do {
            let result = try await client.workspaceList()
            guard request == generation else { return }
            workspaces = result.data.filter { !changedWorkspaces.contains($0.id) }
                + workspaces.filter { changedWorkspaces.contains($0.id) }
            if let selectedWorkspaceId, !workspaces.contains(where: { $0.id == selectedWorkspaceId }) {
                self.selectedWorkspaceId = nil
            }
            phase = .threads
            await loadPage(client: client)
        } catch {
            guard request == generation else { return }
            phase = nil
            self.error = "工作区加载失败：\(error.localizedDescription)"
        }
    }

    // The time-based gateway cursor must never use the priority-sorted display order.
    func continueInBackground(client: GatewayClient) {
        guard hasMore, error == nil else { return }
        let request = generation
        pagination?.cancel()
        pagination = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard let self, request == generation, hasMore, error == nil else { return }
                if !isLoading { await loadMore(client: client) }
            }
        }
    }

    func loadMore(client: GatewayClient) async {
        guard hasMore, !isLoading else { return }
        phase = .older
        error = nil
        await loadPage(client: client)
    }

    private func loadPage(client: GatewayClient) async {
        let request = generation
        do {
            let result = try await client.threadList(after: afterCursor, limit: afterCursor == nil ? 30 : 100)
            guard request == generation else { return }
            var rows = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            for row in result.data where !changed.contains(row.id) {
                seen.insert(row.id)
                rows[row.id] = row
            }
            hasMore = result.hasMore && !result.data.isEmpty && afterCursor?.id != result.data.last?.id
            if let last = result.data.last {
                afterCursor = ThreadCursor(createdAt: last.createdAt, id: last.id, updatedAt: last.updatedAt)
            }
            // Keep the old tail visible until all pages have been reconciled.
            threads = rows.values.filter { hasMore || seen.contains($0.id) || changed.contains($0.id) }
            sortThreads()
            phase = nil
            if !hasMore || seen.count <= 30 { persist() }
        } catch {
            guard request == generation else { return }
            phase = nil
            self.error = "对话列表加载失败：\(error.localizedDescription)"
        }
    }

    private func persist() {
        guard let cacheKey, !workspaces.isEmpty else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let self, self.cacheKey == cacheKey else { return }
            let snapshot = ConversationIndex.Snapshot(key: cacheKey, saved: Date(),
                workspaces: workspaces, threads: Array(threads.prefix(250)))
            await ConversationIndex.shared.write(snapshot)
        }
    }

    // MARK: Notification folding

    func upsertWorkspace(_ row: WorkspaceRow) {
        changedWorkspaces.insert(row.id)
        defer { persist() }
        if let index = workspaces.firstIndex(where: { $0.id == row.id }) {
            workspaces[index] = row
        } else {
            workspaces.append(row)
        }
    }

    func upsert(_ row: ThreadRow) {
        changed.insert(row.id)
        defer { persist() }
        guard row.hubHistory != true, row.archivedAt == nil || row.archivedAt == .null else {
            remove(threadId: row.id)
            return
        }
        if let index = threads.firstIndex(where: { $0.id == row.id }) {
            threads[index] = row
        } else {
            threads.append(row)
        }
        sortThreads()
    }

    func remove(threadId: String) {
        changed.insert(threadId)
        defer { persist() }
        threads.removeAll { $0.id == threadId }
    }

    func reset() {
        cancelLoading()
        saveTask?.cancel()
        cacheKey = nil
        changed = []
        changedWorkspaces = []
        seen = []
        error = nil
        workspaces = []
        threads = []
        hasMore = false
        selectedWorkspaceId = nil
        afterCursor = nil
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
