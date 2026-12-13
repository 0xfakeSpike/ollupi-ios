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

    public static func timeline(_ items: [ItemRow]) -> [ConversationEntry] {
        // Only tuck away interim narration when a later answer actually exists.
        // Start a fresh segment at a new user message, including mid-turn steering.
        var interim = Set<String>()
        var answerTurn: String?
        var hasWork = false
        for item in items.reversed() {
            if item.turnId != answerTurn { answerTurn = nil; hasWork = false }
            switch item.type {
            case .agentMessage where !(item.text ?? "").isEmpty:
                if hasWork && answerTurn == item.turnId && item.status == .completed {
                    interim.insert(item.id)
                }
                answerTurn = item.turnId
            case .toolCall, .reasoning:
                hasWork = true
            case .contextCompaction, .memoryContext: break
            default: answerTurn = nil; hasWork = false
            }
        }
        var result: [ConversationEntry] = []
        var start: Int?
        for (index, item) in items.enumerated() {
            let fold: Bool
            switch item.type {
            case .toolCall, .reasoning, .contextCompaction, .memoryContext: fold = true
            case .agentMessage: fold = interim.contains(item.id)
            default: fold = false
            }
            let pending = item.status == .pending || item.status == .inProgress
            let interactive = pending && (item.approval != nil || item.input != nil || item.client != nil)
            let group = fold && !interactive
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
