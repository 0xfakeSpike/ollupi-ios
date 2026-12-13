import Foundation
import Testing
@testable import OllupiProtocol

private func row(_ n: Int, _ type: ItemKind, _ turn: String = "a", _ status: ItemStatus = .completed) -> ItemRow {
    ItemRow(id: String(n), seq: n, startedAt: Date(), status: status, text: "text", turnId: turn, type: type, updated: n)
}

@Test func groupActivityPreservingFinalAnswer() {
    let rows = [row(1,.userMessage), row(2,.reasoning), row(3,.agentMessage), row(4,.toolCall,"a",.failed),
                row(5,.memoryContext), row(6,.agentMessage), row(7,.toolCall)]
    let entries = ConversationEntry.timeline(rows)
    #expect(entries.map(\.id) == ["message-1", "activity-2", "message-6", "activity-7"])
    if case let .activity(steps) = entries[1] {
        #expect(steps.count == 4)
        #expect(steps.contains { $0.status == .failed })
    }
    #expect(ConversationEntry.timeline(Array(rows.prefix(4))).map(\.id) == ["message-1","activity-2","message-3","activity-4"])
}

@Test func messagesSurviveErrorsAndTurnBoundaries() {
    let rows = [row(1,.agentMessage),row(2,.toolCall),row(3,.toolCall,"b"),row(4,.error,"b"),
                row(5,.notice,"b"),row(6,.agentReport,"b"),row(7,.userMessage,"b"),row(8,.agentMessage,"b",.inProgress)]
    #expect(ConversationEntry.timeline(rows).map(\.id) ==
        ["message-1","activity-2","activity-3","message-4","message-5","message-6","message-7","message-8"])
    #expect(ConversationEntry.timeline([]).isEmpty)
}

@Test func radarRequiresProvenanceAndValidLink() {
    var post = row(1,.userMessage)
    post.text = "prompt\n" + #"{"post":{"author":"demo","id":"123","text":"example","photos":3},"match":"reason"}"#
    #expect(RadarSource.read(post) == nil)
    post.fromRadar = true
    #expect(RadarSource.read(post)?.url?.absoluteString == "https://x.com/demo/status/123")
    post.text = post.text?.replacingOccurrences(of: "demo", with: "path/else")
    #expect(RadarSource.read(post)?.url == nil)
    post.text = "legacy"
    #expect(RadarSource.read(post) == nil)
}

@Test func keepRequestsVisibleUntilResolved() {
    var approval = row(2, .toolCall, "a", .pending)
    approval.approval = Approval(approvalId: "approval", askedAt: Date(), availableDecisions: [])
    var input = row(3, .toolCall, "a", .inProgress)
    input.input = Input(answered: false, askedAt: Date(), request: .null)
    let start = row(1, .reasoning)
    #expect(ConversationEntry.timeline([start, approval, input]).map(\.id) ==
            ["activity-1", "message-2", "message-3"])
    approval.status = .completed
    input.status = .completed
    #expect(ConversationEntry.timeline([start, approval, input]).map(\.id) == ["activity-1"])
}
