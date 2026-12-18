import Foundation

/// 同步配置（含应用密码与加密口令）整份存进钥匙串
public struct SyncConfigStore {
    private let item: KeychainItem

    public init(service: String = "app.yingjian.sync") {
        item = KeychainItem(service: service, account: "config")
    }

    public func load() -> SyncConfig? {
        item.read().flatMap { try? JSONDecoder().decode(SyncConfig.self, from: $0) }
    }

    public func save(_ config: SyncConfig) throws {
        try item.write(JSONEncoder().encode(config))
    }
}
