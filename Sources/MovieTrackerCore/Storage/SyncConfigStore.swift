import Foundation
import Security

/// 同步配置（含应用密码与加密口令）整份存进钥匙串
public struct SyncConfigStore {
    private let service: String

    public init(service: String = "app.yingjian.sync") {
        self.service = service
    }

    public func load() -> SyncConfig? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SyncConfig.self, from: data)
    }

    public func save(_ config: SyncConfig) throws {
        let data = try JSONEncoder().encode(config)
        var status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "config",
            // macOS 上也走 iOS 式钥匙串，免得弹出钥匙串授权框
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

public struct KeychainError: LocalizedError {
    public let status: OSStatus

    public var errorDescription: String? {
        "钥匙串保存失败：" + ((SecCopyErrorMessageString(status, nil) as String?) ?? "错误码 \(status)")
    }
}
