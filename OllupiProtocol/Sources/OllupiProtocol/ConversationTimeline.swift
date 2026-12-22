import Foundation

/// Preserve the wire order. Collapse only process items, never the last answer,
/// an agent report, a notice, or an actionable request.
public enum ConversationEntry: Identifiable, Sendable {
    case message(ItemRow)
    case activity(ArraySlice<ItemRow>)

    public var id: String {
        switch self {
        case .message(let item): "message-" + item.id
        case .activity(let steps): "activity-" + steps[steps.startIndex].id
        }
    }

    /// The phone shows the conversation without expandable activity rows.
    /// Requests pinned above the composer already have an action there.
    public static func visibleItems(_ items: [ItemRow], pinnedRequestIDs: Set<String> = []) -> [ItemRow] {
        let interim = interimMessages(in: items)
        return items.filter { isMessage($0, interim: interim) && !pinnedRequestIDs.contains($0.id) }
    }

    private static func isMessage(_ item: ItemRow, interim: Set<String>) -> Bool {
        switch item.type {
        case .reasoning, .contextCompaction, .memoryContext:
            return false
        case .toolCall:
            guard item.status == .pending || item.status == .inProgress else { return false }
            if let approval = item.approval, approval.decision == nil { return true }
            return item.input?.answered == false || item.client != nil
        case .agentMessage:
            return !interim.contains(item.id)
        case .userMessage, .agentReport, .notice, .error:
            return true
        }
    }

    private static func interimMessages(in items: [ItemRow]) -> Set<String> {
        // Text accompanying a tool call describes work, even before the answer arrives.
        // For older rows without response IDs, require a later answer after the work.
        var interim = Set<String>()
        var turn: String?
        var toolResponses = Set<String>()
        var hasAnswer = false
        var workBeforeAnswer = false
        for item in items.reversed() {
            if item.turnId != turn || item.type == .userMessage {
                turn = item.turnId
                toolResponses.removeAll(keepingCapacity: true)
                hasAnswer = false
                workBeforeAnswer = false
            }
            switch item.type {
            case .agentMessage where !(item.text ?? "").isEmpty:
                let callsTool = item.responseId.map { !$0.isEmpty && toolResponses.contains($0) } ?? false
                if callsTool || (workBeforeAnswer && item.status == .completed) {
                    interim.insert(item.id)
                } else {
                    hasAnswer = true
                }
                workBeforeAnswer = false
            case .toolCall:
                if let response = item.responseId { toolResponses.insert(response) }
                workBeforeAnswer = hasAnswer
            case .reasoning:
                workBeforeAnswer = hasAnswer
            case .contextCompaction, .memoryContext: break
            default:
                hasAnswer = false
                workBeforeAnswer = false
            }
        }
        return interim
    }

    public static func timeline(_ items: [ItemRow]) -> [ConversationEntry] {
        let interim = interimMessages(in: items)
        var result: [ConversationEntry] = []
        var start: Int?
        for (index, item) in items.enumerated() {
            let group = !isMessage(item, interim: interim)
            if let first = start, !group || items[first].turnId != item.turnId {
                result.append(.activity(items[first..<index]))
                start = nil
            }
            if group {
                if start == nil { start = index }
            } else {
                result.append(.message(item))
            }
        }
        if let start { result.append(.activity(items[start...])) }
        return result
    }
}

/// Gateway Radar handoffs end in a single JSON line. Keep the original message
/// accessible even when newer gateways send a different envelope.
public struct RadarSource: Decodable, Sendable {
    public struct Post: Decodable, Sendable {
        public let id: String
        public let author: String
        public let text: String
        public let photos: Int?
    }
    public let post: Post
    public let match: String?
    public var url: URL? {
        guard post.id.range(of: #"^[0-9]{1,24}$"#, options: .regularExpression) != nil,
              post.author.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://x.com/\(post.author)/status/\(post.id)")
    }

    public static func read(_ item: ItemRow) -> Self? {
        guard item.fromRadar == true, item.type == .userMessage,
              let line = item.text?.split(separator: "\n").last else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(line.utf8))
    }
}
