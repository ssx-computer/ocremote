import Foundation
import Security

// MARK: - Keychain（保存服务器与 Token）

enum KeychainStore {
    private static let service = "cn.ocremote.app"

    static func save(_ data: Data, key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 服务器配置（Token 存 Keychain，其余存 UserDefaults）

struct ServerConfig: Codable, Equatable {
    var host: String
    var port: Int
    var name: String?
    var directory: String?
    var opencodeVersion: String?
}

enum ServerStore {
    private static let configKey = "server_config"

    static func load() -> (config: ServerConfig, token: String)? {
        guard let cfgData = UserDefaults.standard.data(forKey: configKey),
              let config = try? JSONDecoder().decode(ServerConfig.self, from: cfgData),
              let tokenData = KeychainStore.load(key: "bridge_token"),
              let token = String(data: tokenData, encoding: .utf8), !token.isEmpty
        else { return nil }
        return (config, token)
    }

    static func save(config: ServerConfig, token: String) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
        KeychainStore.save(Data(token.utf8), key: "bridge_token")
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: configKey)
        KeychainStore.delete(key: "bridge_token")
    }
}
