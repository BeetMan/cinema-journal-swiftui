import Foundation

public struct SyncConfig: Codable, Sendable {
    /// WebDAV 服务器根地址，如 https://dav.jianguoyun.com/dav/
    public var url: String
    public var username: String
    /// 应用密码（坚果云等用单独应用密码，不是登录密码）
    public var password: String
    /// 加密口令，只存本地，所有设备填同一个
    public var passphrase: String
    public var autoSync: Bool

    public init(url: String, username: String, password: String, passphrase: String, autoSync: Bool = false) {
        self.url = url
        self.username = username
        self.password = password
        self.passphrase = passphrase
        self.autoSync = autoSync
    }
}
