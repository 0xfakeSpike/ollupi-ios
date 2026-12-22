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

@Test func phoneHidesProcessDuringStreamingAndReplay() {
    let work = [row(2, .memoryContext), row(3, .reasoning, "a", .inProgress),
                row(4, .toolCall, "a", .pending), row(5, .toolCall, "a", .inProgress),
                row(6, .toolCall), row(7, .contextCompaction)]
    #expect(ConversationEntry.visibleItems(work).isEmpty)
    let rows = [row(1, .userMessage)] + work + [row(8, .agentMessage, "a", .inProgress)]
    #expect(ConversationEntry.visibleItems(rows).map(\.id) == ["1", "8"])
    let history = rows + [row(9, .reasoning), row(10, .notice), row(11, .agentReport), row(12, .error)]
    #expect(ConversationEntry.visibleItems(history).map(\.id) == ["1", "8", "10", "11", "12"])
}

@Test func phoneHidesToolNarrationAsSoonAsTheCallArrives() {
    var narration = row(2, .agentMessage)
    narration.responseId = "r1"
    var call = row(3, .toolCall, "a", .inProgress)
    call.responseId = "r1"
    let rows = [row(1, .userMessage), narration, call]
    #expect(ConversationEntry.visibleItems(rows).map(\.id) == ["1"])
    var reply = row(4, .agentMessage)
    reply.responseId = "r2"
    #expect(ConversationEntry.visibleItems(rows + [reply]).map(\.id) == ["1", "4"])
}

@Test func phoneKeepsUnpairedRepliesAndRespectsSteering() {
    let rows = [row(1, .agentMessage), row(2, .toolCall), row(3, .userMessage),
                row(4, .agentMessage), row(5, .toolCall), row(6, .agentMessage),
                row(7, .toolCall), row(8, .agentMessage, "b")]
    #expect(ConversationEntry.visibleItems(rows).map(\.id) == ["1", "3", "6", "8"])
    #expect(ConversationEntry.visibleItems(Array(rows.prefix(2))).map(\.id) == ["1"])
}

@Test func phoneShowsOnlyOutstandingRequests() {
    var approval = row(1, .toolCall, "a", .pending)
    approval.approval = Approval(approvalId: "request", askedAt: Date(), availableDecisions: [])
    var input = row(2, .toolCall, "a", .inProgress)
    input.input = Input(answered: false, askedAt: Date(), request: .null)
    var device = row(3, .toolCall, "a", .inProgress)
    device.client = ClientRow(askedAt: Date(), deadline: Date(), deviceId: "1", deviceName: "Mac", stage: .call)
    #expect(ConversationEntry.visibleItems([approval, input, device]).map(\.id) == ["1", "2", "3"])
    let pinned = ConversationEntry.visibleItems([approval, input, device], pinnedRequestIDs: ["1", "2"])
    #expect(pinned.map(\.id) == ["3"])
    approval.approval?.decision = .accept
    input.input?.answered = true
    device.status = .completed
    #expect(ConversationEntry.visibleItems([approval, input, device]).isEmpty)
}
