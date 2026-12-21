import Foundation
import Testing
@testable import MovieTrackerCore

// 与其他网络测试共用串行的 StubProtocol。
extension KeyCheckNetworkTests {
    private var nutstore: SyncConfig {
        SyncConfig(url: "https://dav.jianguoyun.com/dav/", username: "user", password: "test", passphrase: "test")
    }

    private func encrypted(_ payload: SyncPayload) throws -> String {
        try encryptText(String(decoding: JSONEncoder().encode(payload), as: UTF8.self), passphrase: nutstore.passphrase)
    }

    @Test func enablingKeySyncUsesNutstoreTagAndRetriesAfterConflict() async throws {
        let initial = try encrypted(.empty)
        let newer = try encrypted(SyncPayload(records: [MovieRecord(id: "other", title: "新场次", date: "2026.12.22")]))
        var conflict = false
        let session = StubProtocol.sessionWithHeaders { request, _ in
            switch request.httpMethod {
            case "MKCOL": return (405, "", [:])
            case "GET":
                return conflict ? (200, newer, ["ETag": "v2._~+/=-"]) : (200, initial, ["ETag": "v1"])
            case "PUT":
                if conflict { return (204, "", [:]) }
                conflict = true
                return (412, "", [:])
            default: return (400, "", [:])
            }
        }
        var config = nutstore
        var local = try await WebDAVClient(config: config, session: session).sync(local: .empty)
        #expect(StubProtocol.requests.map { $0.0.httpMethod } == ["MKCOL", "GET"])

        config.syncAPIKeys = true
        local.seedAPIKeys(tmdb: "local-key", omdb: "")
        let result = try await WebDAVClient(config: config, session: session).sync(local: local)
        let writes = StubProtocol.requests.filter { $0.0.httpMethod == "PUT" }
        #expect(writes.map { $0.0.value(forHTTPHeaderField: "If-Match") } == ["v1", "v2._~+/=-"])
        #expect(writes.allSatisfy { $0.0.value(forHTTPHeaderField: "If-None-Match") == nil })
        let body = try #require(writes.last?.1)
        let json = try decryptText(String(decoding: body, as: UTF8.self), passphrase: config.passphrase)
        let uploaded = try parseSyncPayload(Data(json.utf8))
        #expect(uploaded.schema == 5)
        #expect(uploaded.records.map(\.id) == ["other"])
        #expect(uploaded.apiKeys == local.apiKeys)
        #expect(result.records == uploaded.records)
    }

    @Test func webDAVOnlyUsesSingleValidVersionForUpdates() async throws {
        let body = try encrypted(.empty)
        let local = SyncPayload(records: [MovieRecord(title: "本机", date: "2026.12.22")])
        let standardURL = "https://dav.example.com/dav/"
        func session(tag: String?) -> URLSession {
            StubProtocol.sessionWithHeaders { request, _ in
                switch request.httpMethod {
                case "MKCOL": return (405, "", [:])
                case "GET": return (200, body, tag.map { ["ETag": $0] } ?? [:])
                case "PUT": return (204, "", [:])
                default: return (400, "", [:])
                }
            }
        }
        let cases: [(String, String?)] = [
            (nutstore.url, nil), (nutstore.url, "*"), (nutstore.url, #"W/"v1""#),
            (nutstore.url, "W/v1"), (nutstore.url, "v1,v2"), (nutstore.url, #""v1", "v2""#),
            (standardURL, "v1")
        ]
        for (url, tag) in cases {
            var config = nutstore
            config.url = url
            do {
                _ = try await WebDAVClient(config: config, session: session(tag: tag)).sync(local: local)
                Issue.record("无有效版本号时不应上传")
            } catch WebDAVError.missingVersion {}
            #expect(StubProtocol.requests.map { $0.0.httpMethod } == ["MKCOL", "GET"])
        }
        var config = nutstore
        config.url = standardURL
        _ = try await WebDAVClient(config: config, session: session(tag: #""v1""#)).sync(local: local)
        #expect(StubProtocol.requests.last?.0.value(forHTTPHeaderField: "If-Match") == #""v1""#)
    }
}
