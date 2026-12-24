import Foundation

/// Constants shared by the iOS client and the gateway.
public enum Contract {
    /// sha256 of the protocol schema this build was generated from. The
    /// server reports its own during `initialize`; a mismatch means the two
    /// sides disagree and the UI should warn.
    public static let protocolSHA256 = "7cee04ef75e38732516b8b4b7cbe1dddbbe722f8f4e2120998198a74c637a7a7"

    /// Subprotocol the token rides on: the WebSocket is opened with
    /// `["ollupi.token", <token>]`.
    public static let tokenProtocol = "ollupi.token"

    /// The client identity sent in `initialize`.
    public static var defaultClientInfo: ClientInfo {
        ClientInfo(name: "ollupi-ios", version: appVersion)
    }

    /// App version, from the main bundle when available.
    public static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        if let build, build != version { return "\(version) (\(build))" }
        return version
    }
}

/// Normalizes what the user typed (or stored) into the gateway WebSocket
/// URL. `http(s)://host[:port][/path]` becomes `ws(s)://…`; a bare
/// `ws(s)://` URL passes through with an empty path made root.
///
/// The gateway serves JSON-RPC over WebSocket at the root path.
public func gatewayWebSocketURL(from raw: String) throws -> URL {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw GatewayError.invalidURL(raw) }
    if !text.contains("://") { text = "wss://" + text }
    if text.hasPrefix("http://") {
        text = "ws://" + text.dropFirst("http://".count)
    } else if text.hasPrefix("https://") {
        text = "wss://" + text.dropFirst("https://".count)
    }
    guard text.hasPrefix("ws://") || text.hasPrefix("wss://") else {
        throw GatewayError.invalidURL(raw)
    }
    guard var components = URLComponents(string: text),
          let host = components.host, !host.isEmpty,
          components.user == nil, components.password == nil,
          components.fragment == nil, components.query == nil,
          components.scheme == "wss" || ["localhost","127.0.0.1","[::1]"].contains(host) else {
        throw GatewayError.invalidURL(raw)
    }
    if components.path.isEmpty { components.path = "/" }
    guard let url = components.url else { throw GatewayError.invalidURL(raw) }
    return url
}
