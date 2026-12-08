import Foundation
import Security

/// App 与通知扩展共用的本机钥匙串条目（同一钥匙串访问组，均为 ThisDeviceOnly）。
struct SavedConnection: Codable {
    let address: String
    let key: String
    var disconnected: Bool? = nil
    var shouldAutoRestore: Bool { disconnected != true }
}

enum SharedKeychain {
    static func item(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Suixinghao.AppConnection",
         kSecAttrAccount as String: account]
    }
    static var connectionQuery: [String: Any] { item(account: "current-server") }
    static func read(account: String) -> Data? {
        var request = item(account: account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    /// Returns the Security status so callers can report failures in their own words.
    static func write(_ data: Data, account: String) -> OSStatus {
        let query = item(account: account)
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        return status
    }
    static func loadConnection() -> SavedConnection? {
        read(account: "current-server").flatMap { try? JSONDecoder().decode(SavedConnection.self, from: $0) }
    }
}

/// “通知中显示验证码”开关；未设置时默认开启（与系统短信一致）。
enum NotificationCodePreference {
    private static let account = "notification-code-preview"
    static var enabled: Bool { SharedKeychain.read(account: account).map { $0 != Data("0".utf8) } ?? true }
    static func set(_ enabled: Bool) -> Bool {
        SharedKeychain.write(Data((enabled ? "1" : "0").utf8), account: account) == errSecSuccess
    }
}
