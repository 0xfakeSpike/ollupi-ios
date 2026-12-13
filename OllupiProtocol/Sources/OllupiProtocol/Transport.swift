import Foundation
import Synchronization

/// The byte pipe between the RPC peer and whatever carries it. The
/// protocol package ships a WebSocket implementation; tests can fake one.
public protocol GatewayTransport: Sendable {
    /// Sends one frame.
    func send(_ data: Data) async throws
    /// Receives one frame, throwing ``GatewayError/closed(code:reason:)``
    /// (or ``GatewayError/transportClosed``) when the socket ends.
    func receive() async throws -> Data
    /// Closes the socket with a close code and reason.
    func close(code: CloseCode, reason: String) async
}

extension GatewayTransport {
    /// The socket went away without a close handshake we could read.
    public var transportClosed: GatewayError { .transportClosed }
}

/// A ``GatewayTransport`` over `URLSessionWebSocketTask`, authenticated the
/// way the gateway expects: the token travels as the second subprotocol.
public final class WebSocketTransport: GatewayTransport, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let closed = Mutex(false)

    public init(url: URL, token: String, clientID: String = "", secret: String = "") throws {
        let request = try Self.request(url: url, token: token, clientID: clientID, secret: secret)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        task.resume()
        session.finishTasksAndInvalidate()
    }

    static func request(url: URL, token: String, clientID: String, secret: String) throws -> URLRequest {
        guard url.scheme == "wss" || url.scheme == "ws",
              try gatewayWebSocketURL(from: url.absoluteString).host == url.host,
              !token.isEmpty, clientID.isEmpty == secret.isEmpty,
              [token, clientID, secret].allSatisfy({ $0.utf8.allSatisfy { (33...126).contains($0) } })
        else { throw GatewayError.protocolError("Check URL, token and Access credential pair.") }
        var request = URLRequest(url: url)
        request.setValue([Contract.tokenProtocol, token].joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
        if !clientID.isEmpty {
            request.setValue(clientID, forHTTPHeaderField: "CF-Access-Client-Id")
            request.setValue(secret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        request.timeoutInterval = 20
        return request
    }

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    public func send(_ data: Data) async throws {
        do { try await task.send(.string(String(decoding: data, as: UTF8.self))) }
        catch { throw failure(error) }
    }

    public func receive() async throws -> Data {
        let message: URLSessionWebSocketTask.Message
        do { message = try await task.receive() }
        catch { throw failure(error) }
        switch message {
        case let .data(data):
            return data
        case let .string(text):
            return Data(text.utf8)
        @unknown default:
            throw GatewayError.protocolError("unknown WebSocket message kind")
        }
    }

    private func failure(_ error: Error) -> GatewayError {
        if let response = task.response as? HTTPURLResponse, response.statusCode >= 300 {
            return .protocolError("HTTP \(response.statusCode) · Check gateway URL, token and Cloudflare Access.")
        }
        if let code = CloseCode(rawValue: task.closeCode.rawValue) {
            return .closed(code: code, reason: nil)
        }
        return .protocolError(error.localizedDescription)
    }

    public func close(code: CloseCode, reason: String) async {
        let alreadyClosed = closed.withLock { value -> Bool in
            let previous = value
            value = true
            return previous
        }
        guard !alreadyClosed else { return }
        // URLSessionWebSocketTask sends the close frame through
        // cancel(withCloseCode:reason:); plain cancel() sends no reason.
        let closeCode = URLSessionWebSocketTask.CloseCode(rawValue: code.rawValue) ?? .normalClosure
        task.cancel(with: closeCode, reason: reason.data(using: .utf8))
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
