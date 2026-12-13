import Foundation

/// A JSON-RPC 2.0 error object as the gateway reports it.
public struct RPCError: Codable, Hashable, Sendable {
    public var code: Int
    public var message: String
    public var data: JSONValue?

    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
}

/// Standard JSON-RPC codes used by the gateway.
public enum RPCErrorCode {
    public static let methodNotFound = -32601
}

public struct RPCRequest: Hashable, Sendable {
    public var id: Int
    public var method: String
    public var params: JSONValue?

    public init(id: Int, method: String, params: JSONValue? = nil) {
        self.id = id
        self.method = method
        self.params = params
    }
}

public struct RPCResponse: Hashable, Sendable {
    public var id: Int
    public var result: JSONValue?
    public var error: RPCError?

    public init(id: Int, result: JSONValue? = nil, error: RPCError? = nil) {
        self.id = id
        self.result = result
        self.error = error
    }
}

public struct RPCNotification: Hashable, Sendable {
    public var method: String
    public var params: JSONValue?

    public init(method: String, params: JSONValue? = nil) {
        self.method = method
        self.params = params
    }
}

/// One classified JSON-RPC message travelling over the wire.
public enum JSONRPCMessage: Hashable, Sendable {
    case request(RPCRequest)
    case response(RPCResponse)
    case notification(RPCNotification)
}

extension JSONRPCMessage {
    /// Sorts a decoded JSON document into request, response or notification.
    public init(json: JSONValue) throws {
        guard let object = json.objectValue else {
            throw GatewayError.protocolError("JSON-RPC message is not an object")
        }
        let id = object["id"]
        let method = object["method"]?.stringValue
        if let idValue = id, method != nil {
            guard let id = Self.id(of: idValue) else {
                throw GatewayError.protocolError("JSON-RPC request has a non-numeric id")
            }
            self = .request(RPCRequest(
                id: id,
                method: method!,
                params: object["params"]
            ))
        } else if id != nil, method == nil {
            guard let id = Self.id(of: id!) else {
                throw GatewayError.protocolError("JSON-RPC response has a non-numeric id")
            }
            self = .response(RPCResponse(
                id: id,
                result: object["result"],
                error: object["error"].flatMap { try? RPCError(json: $0) }
            ))
        } else if let method {
            self = .notification(RPCNotification(method: method, params: object["params"]))
        } else {
            throw GatewayError.protocolError("JSON-RPC message has neither id nor method")
        }
    }

    private static func id(of value: JSONValue) -> Int? {
        if case let .int(int) = value { return int }
        if case let .double(double) = value, let int = Int(exactly: double) { return int }
        if case let .string(string) = value, let int = Int(string) { return int }
        return nil
    }

    /// Decodes a raw frame and classifies it.
    public init(data: Data) throws {
        try self.init(json: try JSONValue.parse(data))
    }
}

extension RPCError {
    init(json: JSONValue) throws {
        guard let object = json.objectValue,
              let code = object["code"]?.intValue,
              let message = object["message"]?.stringValue
        else {
            throw GatewayError.protocolError("malformed JSON-RPC error object")
        }
        self.init(code: code, message: message, data: object["data"])
    }
}

extension JSONRPCMessage {
    /// The wire form of a request or notification we send.
    var json: JSONValue {
        switch self {
        case let .request(request):
            var object: [String: JSONValue] = [
                "jsonrpc": "2.0",
                "id": .int(request.id),
                "method": .string(request.method),
            ]
            if let params = request.params { object["params"] = params }
            return .object(object)
        case let .notification(notification):
            var object: [String: JSONValue] = [
                "jsonrpc": "2.0",
                "method": .string(notification.method),
            ]
            if let params = notification.params { object["params"] = params }
            return .object(object)
        case let .response(response):
            var object: [String: JSONValue] = [
                "jsonrpc": "2.0",
                "id": .int(response.id),
            ]
            if let error = response.error {
                var errorObject: [String: JSONValue] = [
                    "code": .int(error.code),
                    "message": .string(error.message),
                ]
                if let data = error.data { errorObject["data"] = data }
                object["error"] = .object(errorObject)
            } else {
                object["result"] = response.result ?? .null
            }
            return .object(object)
        }
    }
}

/// Anything that went wrong talking to the gateway.
public enum GatewayError: Error, Hashable, Sendable {
    /// The server answered with a JSON-RPC error.
    case remote(RPCError)
    /// The socket closed (or failed) while a call was in flight.
    case transportClosed
    /// The peer closed with a given code and reason.
    case closed(code: CloseCode, reason: String?)
    /// A frame did not parse or did not match the expected shape.
    case protocolError(String)
    /// A server request arrived for a method we have no handler for.
    case methodNotFound(String)
    /// The connection URL could not be built.
    case invalidURL(String)
}

extension GatewayError: LocalizedError {
    public var errorDescription: String? { description }

    /// The error's description for logs and alerts.
    public var description: String {
        switch self {
        case let .remote(error):
            return "gateway error \(error.code): \(error.message)"
        case .transportClosed:
            return "gateway connection closed"
        case let .closed(code, reason):
            var text = "gateway closed with code \(code.rawValue)"
            if let reason, !reason.isEmpty { text += ": \(reason)" }
            return text
        case let .protocolError(text):
            return "protocol error: \(text)"
        case let .methodNotFound(method):
            return "unhandled server request: \(method)"
        case let .invalidURL(text):
            return "invalid gateway URL: \(text)"
        }
    }
}

/// WebSocket close codes the gateway can use, per the desktop client's
/// reconnect policy.
public enum CloseCode: Int, Hashable, Sendable {
    /// Normal closure; treat like going away.
    case normal = 1000
    case goingAway = 1001
    /// Server is shutting down or the link broke: reconnect with backoff.
    case abnormal = 1006
    case badData = 1007
    case policy = 1008
    case tooLarge = 1009
    case internalError = 1011
    /// The gateway replaced this connection with a newer one: do not reconnect.
    case replaced = 4000

    /// Whether the client should reconnect after seeing this code.
    public var isReconnectable: Bool {
        switch self {
        case .replaced: false
        default: true
        }
    }
}
