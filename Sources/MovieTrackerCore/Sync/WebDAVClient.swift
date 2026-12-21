import Foundation

private let remoteDir  = "movie-tracker"
private let remoteFile = "movie-tracker/snapshot.json.enc"

public enum WebDAVError: LocalizedError {
    case notFound
    case httpError(Int)
    case badURL
    case missingVersion
    case conflict

    public var errorDescription: String? {
        switch self {
        case .notFound: "远端文件不存在"
        case .httpError(let status): "WebDAV 请求失败（HTTP \(status)）"
        case .badURL: "WebDAV 地址格式不正确"
        case .missingVersion: "网盘未返回可用于更新的 ETag，已停止覆盖远端文件"
        case .conflict: "其他设备正在更新观影记录，请稍后重新同步"
        }
    }
}

public struct WebDAVClient: Sendable {
    private let config: SyncConfig
    private let session: URLSession

    public init(config: SyncConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    // MARK: - Public

    /// 完整同步：下载 → 合并 → 上传（内容未变则不上传）
    public func sync(local: SyncPayload) async throws -> SyncPayload {
        try await mkcol()

        for _ in 0..<3 {
            let merged: SyncPayload
            let tag: String?
            if let file = try await get(path: remoteFile) {
                let decrypted = try decryptText(file.body, passphrase: config.passphrase)
                let remote = try parseSyncPayload(Data(decrypted.utf8))
                merged = mergeSyncPayloads(remote, local)
                if syncPayloadKey(merged) == syncPayloadKey(remote) {
                    return merged
                }
                guard let etag = file.etag else { throw WebDAVError.missingVersion }
                tag = etag
            } else {
                merged = local
                tag = nil
            }
            let json = try JSONEncoder().encode(merged)
            let encrypted = try encryptText(String(decoding: json, as: UTF8.self), passphrase: config.passphrase)
            try Task.checkCancellation()
            if try await put(path: remoteFile, body: encrypted, tag: tag) { return merged }
        }
        throw WebDAVError.conflict
    }

    // MARK: - Private requests

    private func mkcol() async throws {
        let url = try resolve(path: remoteDir + "/")
        var req = URLRequest(url: url)
        req.httpMethod = "MKCOL"
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        let (_, resp) = try await session.data(for: req)
        let code = httpStatus(resp)
        // 201 = created, 405 = already exists — both OK
        guard code == 201 || code == 405 || code == 409 else { throw WebDAVError.httpError(code) }
    }

    private func get(path: String) async throws -> (body: String, etag: String?)? {
        let url = try resolve(path: path)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        let code = httpStatus(resp)
        if code == 404 { return nil }
        guard code == 200 else { throw WebDAVError.httpError(code) }
        let etag = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        return (String(decoding: data, as: UTF8.self), Self.updateTag(etag, host: url.host))
    }

    private static func updateTag(_ value: String?, host: String?) -> String? {
        guard let tag = value?.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) else { return nil }
        if tag.wholeMatch(of: #/"[\x21\x23-\x7E\x80-\xFF]*"/#) != nil { return tag }
        // 坚果云的裸 ETag 必须原样回传，补引号会导致 If-Match 不匹配。
        guard host?.lowercased() == "dav.jianguoyun.com",
              !tag.lowercased().hasPrefix("w/"),
              tag.wholeMatch(of: #/[a-zA-Z0-9._~+/=-]+/#) != nil else { return nil }
        return tag
    }

    private func put(path: String, body: String, tag: String?) async throws -> Bool {
        let url = try resolve(path: path)
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue(tag ?? "*", forHTTPHeaderField: tag == nil ? "If-None-Match" : "If-Match")
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.utf8)
        let (_, resp) = try await session.data(for: req)
        let code = httpStatus(resp)
        if code == 412 { return false }
        guard (200..<300).contains(code) else { throw WebDAVError.httpError(code) }
        return true
    }

    // MARK: - Helpers

    private func resolve(path: String) throws -> URL {
        let base = config.url.hasSuffix("/") ? config.url : config.url + "/"
        guard let url = URL(string: base + path) else { throw WebDAVError.badURL }
        return url
    }

    private func authHeader() -> String {
        let cred = "\(config.username):\(config.password)"
        return "Basic " + Data(cred.utf8).base64EncodedString()
    }

    private func httpStatus(_ response: URLResponse) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}
