import Foundation
import Testing
@testable import OllupiProtocol

private actor FastReply: GatewayTransport {
    let (frames, writer) = AsyncStream.makeStream(of: Data.self)
    func send(_ data: Data) async throws {
        guard case .request(let req) = try JSONRPCMessage(data: data), req.method != "silent" else { return }
        writer.yield(try JSONRPCMessage.response(RPCResponse(id: req.id, result: .string(req.method))).json.data())
        try await Task.sleep(for: .milliseconds(80))
    }
    func receive() async throws -> Data {
        for await frame in frames { return frame }
        throw GatewayError.transportClosed
    }
    func close(code: CloseCode, reason: String) { writer.finish() }
}

@Test func earlyResponseAndTimeout() async throws {
    let peer = RpcPeer(transport: FastReply())
    await peer.start()
    let result = try await peer.call(method: "fast", timeout: .seconds(1))
    #expect(result == .string("fast"))
    await #expect(throws: URLError.self) {
        try await peer.call(method: "silent", timeout: .milliseconds(30))
    }
    await peer.close()
}

@Test func accessHeadersAndURL() throws {
    let url = try gatewayWebSocketURL(from: "https://example.org/gateway")
    #expect(url.absoluteString == "wss://example.org/gateway")
    #expect(try gatewayWebSocketURL(from: "example.org:123").scheme == "wss")
    #expect(throws: GatewayError.self) { try gatewayWebSocketURL(from: "ws://example.org") }
    let req = try WebSocketTransport.request(url: url, token: "test", clientID: "id", secret: "secret")
    #expect(req.value(forHTTPHeaderField: "CF-Access-Client-Secret") == "secret")
    #expect(req.value(forHTTPHeaderField: "CF-Access-Client-Id") == "id")
    #expect(req.value(forHTTPHeaderField: "Sec-WebSocket-Protocol") == "ollupi.token, test")
    #expect(throws: GatewayError.self) {
        try WebSocketTransport.request(url: url, token: "test", clientID: "id", secret: "")
    }
}

@Test func failedHandshakeDoesNotEnterChat() async {
    let session = GatewaySession { throw GatewayError.protocolError("fixture denied") }
    await session.start()
    var states = session.states.makeAsyncIterator()
    #expect(await states.next() == .connecting)
    #expect(await states.next() == .failed("protocol error: fixture denied"))
    await session.stop()
}

@Test func cancellingCallDoesNotClosePeer() async throws {
    let peer = RpcPeer(transport: FastReply())
    await peer.start()
    let call = Task { try await peer.call(method: "silent") }
    try await Task.sleep(for: .milliseconds(20))
    call.cancel()
    await #expect(throws: CancellationError.self) { try await call.value }
    #expect(try await peer.call(method: "next") == .string("next"))
    await peer.close()
}
