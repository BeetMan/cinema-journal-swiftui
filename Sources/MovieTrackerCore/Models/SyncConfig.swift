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
    /// 是否随 WebDAV 加密同步 TMDB / OMDb API Key（默认关闭，需手动开启）
    public var syncAPIKeys: Bool

    public init(
        url: String,
        username: String,
        password: String,
        passphrase: String,
        autoSync: Bool = false,
        syncAPIKeys: Bool = false
    ) {
        self.url = url
        self.username = username
        self.password = password
        self.passphrase = passphrase
        self.autoSync = autoSync
        self.syncAPIKeys = syncAPIKeys
    }

    enum CodingKeys: String, CodingKey {
        case url, username, password, passphrase, autoSync, syncAPIKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        username = try c.decode(String.self, forKey: .username)
        password = try c.decode(String.self, forKey: .password)
        passphrase = try c.decode(String.self, forKey: .passphrase)
        autoSync = try c.decodeIfPresent(Bool.self, forKey: .autoSync) ?? false
        syncAPIKeys = try c.decodeIfPresent(Bool.self, forKey: .syncAPIKeys) ?? false
    }
}
