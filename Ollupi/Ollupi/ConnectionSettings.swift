import CryptoKit
import Foundation
import OllupiProtocol
import Security

struct ConnectionSettings: Codable {
    var address = ""
    var token = ""
    var clientID = ""
    var secret = ""

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Ollupi.gateway",
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }

    static func load() -> Self {
        if let data = read("connection-v2"),
           let saved = try? JSONDecoder().decode(Self.self, from: data) { return saved }
        guard let address = UserDefaults.standard.string(forKey: "ollupi.gatewayURL") else { return Self() }
        return Self(address: address, token: String(decoding: read("gateway-token") ?? Data(), as: UTF8.self))
    }

    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let request = Self.query("connection-v2")
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(request.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        Self.clearLegacy()
        return true
    }

    private static func clearLegacy() {
        SecItemDelete(query("gateway-token") as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "ollupi.gatewayURL")
    }

    static func forget() {
        try? ConversationCache.forgetAll()
        SecItemDelete(query("connection-v2") as CFDictionary)
        clearLegacy()
    }
}

extension ConnectionSettings {
    var cacheKey: String {
        let data = (try? JSONEncoder().encode([address, token, clientID, secret])) ?? Data()
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
}
