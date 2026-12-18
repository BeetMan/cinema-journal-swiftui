import Foundation
import Testing
@testable import MovieTrackerCore

@Test func ticketDraftParsesFencedJSON() throws {
    let content = """
    好的，识别结果如下：
    ```json
    {"title":" 疯狂动物城2 ","date":"2025.11.26","format":"IMAX 3D","cinema":"万达影城（华南MALL店）",
     "hall":"IMAX厅","seat":"7排10座 7排11座","price":98.5,"currency":"cny","note":null,"special":"IMAX GT"}
    ```
    """
    let draft = try TicketReader.parseDraft(content)
    #expect(draft.title == "疯狂动物城2")
    #expect(draft.date == "2025.11.26")
    #expect(draft.format == "IMAX 3D")
    #expect(draft.cinema == "万达影城（华南MALL店）")
    #expect(draft.price == 98.5)
    #expect(draft.currency == "CNY")
    #expect(draft.note == nil)
    #expect(draft.special == "IMAX GT")
    #expect(draft.filledFields == ["片名", "日期", "影院", "影厅", "座位", "票价", "特效厅"])
}

@Test func ticketDraftFillsDefaultsForUnknownFields() throws {
    let draft = try TicketReader.parseDraft(
        #"{"title":"","date":"2026.3.5","format":"","price":null,"currency":"XYZ","note":"","special":""}"#
    )
    #expect(draft.date == "2026.03.05")
    #expect(draft.format == "2D")
    #expect(draft.price == nil)
    #expect(draft.currency == "CNY")
    #expect(draft.note == nil)
    #expect(draft.special == nil)
    #expect(draft.filledFields == ["日期"])
}

@Test func ticketPriceAcceptsNumbersAndPriceText() {
    #expect(TicketReader.price(45) == 45)
    #expect(TicketReader.price(NSNumber(value: 39.9)) == 39.9)
    #expect(TicketReader.price("¥45.9") == 45.9)
    #expect(TicketReader.price("120元") == 120)
    #expect(TicketReader.price("HK$１２０") == 120)
    #expect(TicketReader.price(true) == nil)
    #expect(TicketReader.price("兑换券") == nil)
    #expect(TicketReader.price(-3) == nil)
    #expect(TicketReader.price(nil) == nil)
}

@Test func ticketDraftRejectsAnswersWithoutJSON() {
    #expect(throws: TicketReaderError.noResult) { try TicketReader.parseDraft("看不清，请换一张") }
    #expect(throws: TicketReaderError.unparsable) { try TicketReader.parseDraft("{title: 不是 JSON}") }
}

@Test func chatResponseContentIsExtracted() throws {
    let json = #"{"choices":[{"index":0,"message":{"role":"assistant","content":"{\"title\":\"沙丘\"}"}}]}"#
    #expect(try TicketReader.content(of: Data(json.utf8)) == #"{"title":"沙丘"}"#)
    #expect(throws: TicketReaderError.noResult) { try TicketReader.content(of: Data("oops".utf8)) }
}

@Test func lockedTemperatureModels() {
    #expect(TicketReader.temperatureLocked("kimi-k2.5"))
    #expect(TicketReader.temperatureLocked("kimi-k3"))
    #expect(TicketReader.temperatureLocked("kimi-thinking-preview"))
    #expect(TicketReader.temperatureLocked("o3-mini"))
    #expect(TicketReader.temperatureLocked("gpt-5"))
    #expect(!TicketReader.temperatureLocked("deepseek-flash"))
    #expect(!TicketReader.temperatureLocked("qwen3.6-flash"))
    #expect(!TicketReader.temperatureLocked("gemini-2.5-flash"))
}

@Test func chatRequestSendsImageThenPrompt() throws {
    let request = try TicketReader.chatRequest(
        provider: .deepseek, apiKey: "sk-test", model: "deepseek-flash",
        jpeg: Data([0xFF, 0xD8, 0xFF]), prompt: "提取", temperature: 0.1
    )
    #expect(request.url?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
    let body = try #require(request.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["model"] as? String == "deepseek-flash")
    #expect(json["temperature"] as? Double == 0.1)
    let messages = try #require(json["messages"] as? [[String: Any]])
    #expect(messages.first?["role"] as? String == "user")
    let parts = try #require(messages.first?["content"] as? [[String: Any]])
    #expect(parts.count == 2)
    #expect(parts[0]["type"] as? String == "image_url")
    #expect((parts[0]["image_url"] as? [String: Any])?["url"] as? String == "data:image/jpeg;base64,/9j/")
    #expect(parts[0]["text"] == nil)
    #expect(parts[1]["type"] as? String == "text")
    #expect(parts[1]["text"] as? String == "提取")
}

@Test func promptListsOptionsAndToday() throws {
    let today = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 17)))
    let prompt = TicketReader.prompt(today: today)
    #expect(prompt.contains("IMAX 2D、IMAX 3D"))
    #expect(prompt.contains("CNY、HKD"))
    #expect(prompt.contains("杜比视界·全景声厅"))
    #expect(prompt.contains("今天是 2026 年 12 月 17 日"))
}

@Test func modelListParses() throws {
    let json = #"{"object":"list","data":[{"id":"kimi-k2.7-code","object":"model"},{"id":"moonshot-v1-8k-vision-preview"}]}"#
    #expect(try TicketReader.parseModels(Data(json.utf8)) == ["kimi-k2.7-code", "moonshot-v1-8k-vision-preview"])
}

@Test func providerFallsBackToDeepSeek() {
    #expect(VisionProvider.find("moonshot") == .moonshot)
    #expect(VisionProvider.find("qwen") == .qwen)
    #expect(VisionProvider.find("ark") == .ark)
    #expect(VisionProvider.find("gemini") == .gemini)
    #expect(VisionProvider.find("openai") == .openai)
    #expect(VisionProvider.find("custom") == .custom)
    #expect(VisionProvider.find(nil) == .deepseek)
    #expect(VisionProvider.find("other") == .deepseek)
}

@Test func emptyModelUsesProviderDefault() {
    let reader = TicketReader(provider: .moonshot, apiKey: " k ", model: "  ")
    #expect(reader.model == "kimi-k2.5")
    #expect(reader.apiKey == "k")
}

@Test func normalizeBaseURLStripsEndpointSuffixes() {
    #expect(TicketReader.normalizeBaseURL("https://openrouter.ai/api/v1/")?.absoluteString == "https://openrouter.ai/api/v1")
    #expect(TicketReader.normalizeBaseURL("https://api.example.com/v1/chat/completions")?.absoluteString == "https://api.example.com/v1")
    #expect(TicketReader.normalizeBaseURL("https://api.example.com/v1/models")?.absoluteString == "https://api.example.com/v1")
    #expect(TicketReader.normalizeBaseURL("ftp://bad.example.com") == nil)
    #expect(TicketReader.normalizeBaseURL("   ") == nil)
}

@Test func tmdbKeyCheckUsesConfigurationEndpoint() {
    let url = TMDBClient.configurationRequestURL(apiKey: "abc123").absoluteString
    #expect(url == "https://api.tmdb.org/3/configuration?api_key=abc123")
}

@Test func promptCarriesOCRTextAndAsksForCityAndDoubts() throws {
    let today = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 17)))
    let plain = TicketReader.prompt(today: today)
    #expect(plain.contains("\"city\""))
    #expect(plain.contains("\"uncertain\""))
    #expect(!plain.contains("<<<"))
    let hinted = TicketReader.prompt(today: today, ocrText: "星海归途\n示例影城（测试广场店）")
    #expect(hinted.contains("<<<\n星海归途\n示例影城（测试广场店）\n>>>"))
    #expect(hinted.contains("以截图为准"))
    // 空白的识别结果不附
    #expect(!TicketReader.prompt(today: today, ocrText: "  \n").contains("<<<"))
}

@Test func ticketDraftReadsCityAndUncertainFields() throws {
    let draft = try TicketReader.parseDraft(
        #"{"title":"星海归途","date":"2026.12.20","cinema":"示例影城","city":"东莞市","uncertain":["Date","price","bogus",3]}"#
    )
    #expect(draft.city == "东莞")
    #expect(draft.uncertain == [.date, .price])
    #expect(try TicketReader.parseDraft(#"{"title":"星海归途"}"#).uncertain.isEmpty)
}

@Test func aiDraftGapsAreFilledFromLocalReading() {
    var ai = TicketDraft()
    ai.title = "星海归途"
    ai.cinema = "示例影城（测试广场店）"
    var local = TicketDraft()
    local.title = "星海归"
    local.date = "2026.12.20"
    local.seat = "7排8座"
    local.price = 45
    ai.fillGaps(from: local)
    #expect(ai.title == "星海归途")
    #expect(ai.date == "2026.12.20")
    #expect(ai.seat == "7排8座")
    #expect(ai.price == 45)
    #expect(ai.uncertain == [.date, .seat, .price])
}

@Test func coreGapFillingDoesNotPollutePriceOrSpecial() {
    var ai = TicketDraft()
    ai.title = "星海归途"
    ai.price = nil
    ai.special = nil
    var local = TicketDraft()
    local.title = "广告语"
    local.date = "2026.12.20"
    local.cinema = "示例影城"
    local.price = 88
    local.special = "中国巨幕"
    ai.fillMissingCoreFields(from: local)
    #expect(ai.title == "星海归途")
    #expect(ai.date == "2026.12.20")
    #expect(ai.cinema == "示例影城")
    #expect(ai.price == nil)
    #expect(ai.special == nil)
    #expect(ai.uncertain == [.date, .cinema])
}
