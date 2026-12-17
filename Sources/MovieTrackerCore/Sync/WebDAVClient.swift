import Foundation

private let remoteDir  = "movie-tracker"
private let remoteFile = "movie-tracker/snapshot.json.enc"

public enum WebDAVError: Error {
    case notFound
    case httpError(Int)
    case badURL
}

public struct WebDAVClient: Sendable {
    private let config: SyncConfig

    public init(config: SyncConfig) {
        self.config = config
    }

    // MARK: - Public

    /// 完整同步：下载 → 合并 → 上传（内容未变则不上传）
    public func sync(local: SyncPayload) async throws -> SyncPayload {
        try await mkcol()

        let remote: SyncPayload?
        do {
            let encrypted  = try await get(path: remoteFile)
            let decrypted  = try decryptText(encrypted, passphrase: config.passphrase)
            let jsonData   = Data(decrypted.utf8)
            remote = try parseSyncPayload(jsonData)
        } catch WebDAVError.notFound {
            remote = nil
        }

        let merged = remote.map { mergeSyncPayloads($0, local) } ?? local

        let mergedKey = syncPayloadKey(merged)
        let remoteKey = remote.map { syncPayloadKey($0) }
        if mergedKey != remoteKey {
            let jsonData  = try JSONEncoder().encode(merged)
            let json      = String(data: jsonData, encoding: .utf8)!
            let encrypted = try encryptText(json, passphrase: config.passphrase)
            try await put(path: remoteFile, body: encrypted)
        }

        return merged
    }

    // MARK: - Private requests

    private func mkcol() async throws {
        let url = try resolve(path: remoteDir + "/")
        var req = URLRequest(url: url)
        req.httpMethod = "MKCOL"
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = httpStatus(resp)
        // 201 = created, 405 = already exists — both OK
        guard code == 201 || code == 405 else { throw WebDAVError.httpError(code) }
    }

    private func get(path: String) async throws -> String {
        let url = try resolve(path: path)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = httpStatus(resp)
        if code == 404 { throw WebDAVError.notFound }
        guard code == 200 else { throw WebDAVError.httpError(code) }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func put(path: String, body: String) async throws {
        let url = try resolve(path: path)
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue(authHeader(), forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.utf8)
        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = httpStatus(resp)
        guard (200..<300).contains(code) else { throw WebDAVError.httpError(code) }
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
