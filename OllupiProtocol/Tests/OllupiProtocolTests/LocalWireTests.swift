import Foundation
import Testing
@testable import OllupiProtocol

@Test(.enabled(if: ProcessInfo.processInfo.environment["OLLUPI_FIXTURE"] == "1")) func wire() async throws {
    let client = GatewayClient()
    try await client.connect(transport: WebSocketTransport(url: gatewayWebSocketURL(from: "ws://127.0.0.1:49381"), token: "fixture-token", clientID: "fixture-id", secret: "fixture-secret"))
    let models = try await client.modelList()
    #expect(models.default == "main/test")
    #expect(models.data.last?.connection == "main/review")
    let work = try await client.workspaceList()
    let threads = try await client.threadList(workspaceId: work.data.first?.id)
    let id = try #require(threads.data.first?.id)
    let page = try await client.threadResume(threadId: id)
    #expect(page.thread.nextConnection == "main/review")
    for _ in 0..<100 {
        let ready = await client.currentApprovals().count == 1
        if ready, await client.currentUserInputs().count == 1 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    try await client.resolveApproval(approvalId: "approve", decision: .decline)
    try await client.resolveUserInput(itemId: "q", answers: ["q1": UserInputAnswer(answers: ["yes"])])
    let created = try await client.threadStart(workspaceId: "w")
    let result = try await client.turnStart(threadId: created.thread.id, input: [UserInput(text: "你好", type: "text")], connection: "main/review")
    #expect(result.turn.model.connection == "main/review")
    let watchdog = Task {
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
        await client.close()
    }
    defer { watchdog.cancel() }
    var received = false
    var changed: String?
    for await event in client.events {
        if case .threadChanged(let note) = event { changed = note.thread?.nextConnection }
        guard case .itemDelta(let note) = event else { continue }
        received = true
        #expect(note.delta == "你好")
        break
    }
    #expect(changed == "main/review")
    #expect(received)
    await client.close()
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["OLLUPI_FIXTURE"] == "1"))
func superAgentFirstMessage() async throws {
    let client = GatewayClient()
    try await client.connect(transport: WebSocketTransport(
        url: gatewayWebSocketURL(from: "ws://127.0.0.1:49381"),
        token: "fixture-token", clientID: "fixture-id", secret: "fixture-secret"
    ))
    let hub = try await client.startHub()
    #expect(hub.kind == .hub)
    #expect(try await client.currentHubThread(workspaceID: hub.id) == nil)
    let id = UUID().uuidString.lowercased()
    let row = try await client.startConversation(workspaceID: hub.id, id: id, text: "汇总进展")
    #expect(row.id == id)
    #expect(row.workspaceId == hub.id)
    #expect(try await client.currentHubThread(workspaceID: hub.id)?.id == id)
    let other = try await client.startConversation(workspaceID: hub.id, id: UUID().uuidString.lowercased(), text: "继续")
    #expect(other.id == id)
    await client.close()
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["OLLUPI_FIXTURE"] == "1"))
func remoteAnswerAndInterruptClearOnlyResolvedActions() async throws {
    let client = GatewayClient()
    try await client.connect(transport: WebSocketTransport(
        url: gatewayWebSocketURL(from: "ws://127.0.0.1:49381"),
        token: "fixture-token", clientID: "fixture-id", secret: "fixture-secret"
    ))
    let watchdog = Task {
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
        await client.close()
    }
    defer { watchdog.cancel() }
    let page = try await client.threadResume(threadId: "t")
    for _ in 0..<100 {
        if await client.currentApprovals().count == 1, await client.currentUserInputs().count == 1 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await client.currentUserInputs().count == 1)
    var events = client.events.makeAsyncIterator()
    _ = try await client.threadRead(threadId: page.thread.id, beforeSeq: 10)
    guard case .itemChanged(let note) = await events.next() else {
        Issue.record("Missing remote answer")
        return
    }
    #expect(note.item.input?.answered == true)
    #expect(await client.currentUserInputs().isEmpty)
    #expect(await client.currentApprovals().count == 1)
    try await client.turnInterrupt(threadId: page.thread.id, turnId: note.item.turnId)
    guard case .turnChanged(let update) = await events.next() else {
        Issue.record("Missing stop confirmation")
        return
    }
    #expect(update.turn.status == .interrupted)
    #expect(await client.currentApprovals().isEmpty)
    await client.close()
}
