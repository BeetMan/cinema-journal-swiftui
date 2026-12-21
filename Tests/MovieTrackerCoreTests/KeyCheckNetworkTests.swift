import Foundation
import Testing
@testable import MovieTrackerCore

/// 假的网络：按请求返回预设的状态码和内容，不连真的服务器
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest, Data?) -> (Int, String, [String: String]))?
    nonisolated(unsafe) static var requests: [(URLRequest, Data?)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        Self.requests.append((request, body))
        let (status, text, headers) = Self.handler?(request, body) ?? (500, "", [:])
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session(_ handler: @escaping (URLRequest, Data?) -> (Int, String)) -> URLSession {
        sessionWithHeaders { request, body in
            let (status, text) = handler(request, body)
            return (status, text, [:])
        }
    }

    static func sessionWithHeaders(_ handler: @escaping (URLRequest, Data?) -> (Int, String, [String: String])) -> URLSession {
        self.handler = handler
        requests = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

private func temperature(_ body: Data?) -> Double? {
    guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
    return json["temperature"] as? Double
}

/// 共用一个假网络，按顺序跑
@Suite(.serialized) struct KeyCheckNetworkTests {
    @Test func tmdbKeyCheckReportsInvalidKey() async throws {
        let rejected = StubProtocol.session { _, _ in (401, #"{"status_code":7}"#) }
        await #expect(throws: TMDBError.invalidAPIKey) {
            try await TMDBClient(apiKey: "bad", session: rejected).checkKey()
        }
        let accepted = StubProtocol.session { _, _ in (200, #"{"images":{}}"#) }
        try await TMDBClient(apiKey: "good", session: accepted).checkKey()
        #expect(StubProtocol.requests.first?.0.url?.path == "/3/configuration")
    }

    @Test func modelListNeedsValidKey() async throws {
        let session = StubProtocol.session { request, _ in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer good"
                ? (200, #"{"data":[{"id":"kimi-k2.5"}]}"#)
                : (401, #"{"error":{"message":"Invalid Authentication"}}"#)
        }
        let models = try await TicketReader(provider: .moonshot, apiKey: "good", model: "", session: session).availableModels()
        #expect(models == ["kimi-k2.5"])
        #expect(StubProtocol.requests.last?.0.url?.absoluteString == "https://api.moonshot.cn/v1/models")
        await #expect(throws: TicketReaderError.invalidKey(provider: "Moonshot（Kimi）")) {
            try await TicketReader(provider: .moonshot, apiKey: "bad", model: "", session: session).availableModels()
        }
    }

    @Test func readRetriesWithTemperatureOneWhenServerAsks() async throws {
        let answer = #"{"choices":[{"message":{"content":"{\"title\":\"沙丘3\",\"date\":\"2026.12.18\",\"price\":59}"}}]}"#
        let session = StubProtocol.session { _, body in
            temperature(body) == 1 ? (200, answer) : (400, #"{"error":{"message":"invalid temperature: only 1 is allowed"}}"#)
        }
        let reader = TicketReader(provider: .deepseek, apiKey: "k", model: "deepseek-flash", session: session)
        let draft = try await reader.read(jpeg: Data([0xFF, 0xD8]))
        #expect(draft.title == "沙丘3")
        #expect(draft.price == 59)
        #expect(StubProtocol.requests.map { temperature($0.1) } == [0.1, 1])
    }

    @Test func readSendsTemperatureOneToLockedModels() async throws {
        let session = StubProtocol.session { _, _ in (200, #"{"choices":[{"message":{"content":"{\"title\":\"x\"}"}}]}"#) }
        _ = try await TicketReader(provider: .moonshot, apiKey: "k", model: "", session: session).read(jpeg: Data([1]))
        #expect(StubProtocol.requests.map { temperature($0.1) } == [1])
    }

    @Test func readExplainsKeyAndModelErrors() async throws {
        let unknownModel = StubProtocol.session { _, _ in (404, "not found") }
        await #expect(throws: TicketReaderError.modelNotFound(model: "kimi-k9", suggestion: "kimi-k2.5")) {
            try await TicketReader(provider: .moonshot, apiKey: "k", model: "kimi-k9", session: unknownModel).read(jpeg: Data([1]))
        }
        let badKey = StubProtocol.session { _, _ in (401, "") }
        await #expect(throws: TicketReaderError.invalidKey(provider: "DeepSeek")) {
            try await TicketReader(provider: .deepseek, apiKey: "k", model: "", session: badKey).read(jpeg: Data([1]))
        }
        let noKey = StubProtocol.session { _, _ in (200, "") }
        await #expect(throws: TicketReaderError.missingKey) {
            try await TicketReader(provider: .deepseek, apiKey: " ", model: "", session: noKey).read(jpeg: Data([1]))
        }
        await #expect(throws: TicketReaderError.missingBaseURL) {
            try await TicketReader(provider: .custom, baseURL: "  ", apiKey: "k", model: "m", session: noKey).read(jpeg: Data([1]))
        }
        await #expect(throws: TicketReaderError.missingModel) {
            try await TicketReader(provider: .custom, baseURL: "https://example.com/v1", apiKey: "k", model: " ", session: noKey).read(jpeg: Data([1]))
        }
        #expect(StubProtocol.requests.isEmpty)
    }
}
