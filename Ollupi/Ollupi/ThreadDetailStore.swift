import Foundation
import Observation
import OllupiProtocol

/// The open thread: its page of items and turns, kept in sync with
/// `itemChanged` / `itemDelta` / `turnChanged` notifications.
@Observable
@MainActor
final class ThreadDetailStore {
    private(set) var threadId: String?
    private(set) var thread: ThreadRow?
    private(set) var items: [ItemRow] = []
    private(set) var turns: [TurnRow] = []
    var chosenConnection: String?
    var inheritedConnection: String? { thread?.nextConnection ?? turns.last?.model.connection }
    var error: String?
    private var generation = 0
    var storage: ConversationCache?
    var lastLoadMS: Int?
    var cacheError: String?
    private var saveTask: Task<Void, Never>?
    private var lastSequence = 0
    var visible = false
    var needsRefresh = false
    private(set) var showingCache = false
    private(set) var revision = 0

    func clearSession() {
        reset()
        storage = nil
        lastLoadMS = nil
        cacheError = nil
        visible = false
    }

    func forget(_ id: String) {
        if threadId == id { thread = nil; reset() }
    }

    private func remember() {
        guard let storage, let thread, !showingCache, !isLoading else { return }
        let tail = Array(items.suffix(24))
        let ids = Set(tail.map(\.turnId))
        let page = ThreadPageResult(hasMore: hasMore || items.count > tail.count, items: tail,
                                    seq: lastSequence, thread: thread, turns: turns.filter { ids.contains($0.id) })
        Task { [weak self] in
            do { try await storage.save(page) }
            catch { self?.cacheError = "对话缓存写入失败" }
        }
    }

    func cancelLoad() {
        generation += 1
        isLoading = false
        buffered = []
        if threadId != nil { needsRefresh = true }
    }

    private var buffered: [GatewayEvent] = []
    private(set) var hasMore = false
    private(set) var isLoading = false

    /// The turn currently running, if any — drives the composer and stop button.
    var activeTurn: TurnRow? {
        turns.first(where: { $0.status == .inProgress }) ?? turns.first(where: { $0.status == .queued })
    }

    // MARK: Loading

    func load(client: GatewayClient?, threadId: String) async {
        if self.threadId == threadId && isLoading && client != nil { return }
        if self.threadId != threadId { reset() }
        needsRefresh = false
        self.threadId = threadId
        generation += 1
        let request = generation
        isLoading = true
        error = nil
        buffered = []
        if thread == nil, let saved = await storage?.page(threadId), request == generation {
            thread = saved.thread
            items = saved.items
            turns = saved.turns
            lastSequence = saved.seq
            hasMore = saved.hasMore
            showingCache = true
        }
        guard request == generation else { return }
        guard let client else {
            isLoading = false
            needsRefresh = true
            if thread == nil { error = "此对话尚未缓存，联网后会自动加载。" }
            return
        }
        let begin = ContinuousClock.now
        do {
            let page = try await client.threadResume(threadId: threadId)
            guard request == generation else { return }
            lastLoadMS = begin.elapsedMS
            lastSequence = page.seq
            thread = page.thread
            let fresh = page.items.sorted { $0.seq < $1.seq }
            // Retain previously paged history only when the two windows overlap.
            let earlier: [ItemRow]
            if page.hasMore, let first = fresh.first,
               let index = items.firstIndex(where: { $0.id == first.id }) {
                earlier = Array(items.prefix(index))
            } else { earlier = [] }
            let oldTurns = Set(earlier.map(\.turnId)).subtracting(page.turns.map(\.id))
            turns = turns.filter { oldTurns.contains($0.id) } + page.turns
            items = earlier + fresh
            if earlier.isEmpty { hasMore = page.hasMore }
            showingCache = false
            revision += 1
            isLoading = false
            for event in buffered { receive(event, after: page.seq) }
            remember()
        } catch {
            guard request == generation else { return }
            isLoading = false
            self.error = "加载对话失败：\(error.localizedDescription)"
            for event in buffered { receive(event) }
        }
        buffered = []
    }

    func receive(_ event: GatewayEvent, after seq: Int = -1) {
        if isLoading { buffered.append(event); return }
        switch event {
        case .threadChanged(let note) where note.seq > seq && note.threadId == threadId:
            lastSequence = max(lastSequence, note.seq)
            thread = note.thread
        case .itemChanged(let note) where note.seq > seq:
            lastSequence = max(lastSequence, note.seq)
            upsert(note.item)
        case .turnChanged(let note) where note.seq > seq:
            lastSequence = max(lastSequence, note.seq)
            upsertTurn(note.turn)
        case .itemDelta(let note): apply(delta: note); return
        default: return
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.remember()
        }
    }

    /// Merges an older page fetched via `threadRead(beforeSeq:)`.
    func prepend(page: ThreadPageResult) {
        hasMore = page.hasMore
        let knownTurns = Set(turns.map(\.id))
        turns = page.turns.filter { !knownTurns.contains($0.id) } + turns
        let known = Set(items.map(\.id))
        items.append(contentsOf: page.items.filter { !known.contains($0.id) })
        items.sort { $0.seq < $1.seq }
    }

    // MARK: Notification folding

    func upsert(_ item: ItemRow) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
            items.sort { $0.seq < $1.seq }
        }
    }

    func apply(delta: DeltaNotification) {
        guard let index = items.firstIndex(where: { $0.id == delta.itemId }) else {
            // The server can stream text before storing the first item snapshot.
            items.append(ItemRow(id: delta.itemId, seq: (items.last?.seq ?? 0) + 1,
                                 startedAt: Date(), status: .inProgress, text: delta.delta,
                                 turnId: delta.turnId, type: delta.type, updated: 0))
            return
        }
        guard items[index].status == .inProgress || items[index].status == .pending else { return }
        let existing = items[index].text ?? ""
        guard delta.offset >= 0 else { return }
        let overlap = existing.utf16.count - delta.offset
        guard overlap >= 0, overlap < delta.delta.utf16.count else { return }
        items[index].text = existing + String(decoding: delta.delta.utf16.dropFirst(overlap), as: UTF16.self)
    }

    func upsertTurn(_ turn: TurnRow) {
        if let index = turns.firstIndex(where: { $0.id == turn.id }) {
            turns[index] = turn
        } else {
            turns.append(turn)
        }
    }

    func reset() {
        saveTask?.cancel()
        remember()
        lastSequence = 0
        needsRefresh = false
        showingCache = false
        generation += 1
        error = nil
        buffered = []
        hasMore = false
        chosenConnection = nil
        threadId = nil
        thread = nil
        items = []
        turns = []
        isLoading = false
    }
}
