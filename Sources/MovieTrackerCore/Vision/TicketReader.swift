import Foundation

/// 识别电影票用的视觉模型服务商（OpenAI 兼容接口）
public struct VisionProvider: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// 简短名称，用在扫描区状态徽章与设置摘要
    public let shortName: String
    /// 不含 /chat/completions；自定义服务商为占位地址
    public let baseURL: URL
    /// 申请 Key 的控制台提示
    public let console: String
    public let defaultModel: String
    /// 设置页推荐模型（支持视觉理解）
    public let models: [String]
    /// 是否为自定义 OpenAI 兼容端点
    public let isCustom: Bool

    public init(
        id: String,
        name: String,
        shortName: String,
        baseURL: URL,
        console: String,
        defaultModel: String,
        models: [String],
        isCustom: Bool = false
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.baseURL = baseURL
        self.console = console
        self.defaultModel = defaultModel
        self.models = models
        self.isCustom = isCustom
    }

    public static let deepseek = VisionProvider(
        id: "deepseek",
        name: "DeepSeek",
        shortName: "DeepSeek",
        baseURL: URL(string: "https://api.deepseek.com/v1")!,
        console: "platform.deepseek.com",
        defaultModel: "deepseek-flash",
        models: ["deepseek-flash"]
    )

    public static let moonshot = VisionProvider(
        id: "moonshot",
        name: "Moonshot（Kimi）",
        shortName: "Kimi",
        baseURL: URL(string: "https://api.moonshot.cn/v1")!,
        console: "platform.moonshot.cn",
        defaultModel: "kimi-k2.5",
        models: [
            "kimi-k2.5",
            "kimi-k3",
            "kimi-k3.1-pro",
            "kimi-k3.1-pro-highspeed",
        ]
    )

    public static let qwen = VisionProvider(
        id: "qwen",
        name: "通义千问（百炼）",
        shortName: "通义千问",
        baseURL: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1")!,
        console: "bailian.console.aliyun.com",
        defaultModel: "qwen3.6-flash",
        models: [
            "qwen3.6-flash",
            "qwen3.6-plus",
            "qwen4-max",
            "qwen-vl-max",
        ]
    )

    public static let ark = VisionProvider(
        id: "ark",
        name: "火山方舟（豆包）",
        shortName: "豆包",
        baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/v3")!,
        console: "console.volcengine.com/ark",
        defaultModel: "doubao-seed-1-6-vision-250815",
        models: [
            "doubao-seed-1-6-vision-250815",
            "doubao-1-5-vision-pro-32k-250115",
        ]
    )

    public static let gemini = VisionProvider(
        id: "gemini",
        name: "Google Gemini",
        shortName: "Gemini",
        baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
        console: "aistudio.google.com",
        defaultModel: "gemini-2.5-flash",
        models: [
            "gemini-2.5-flash",
            "gemini-2.5-flash-lite",
            "gemini-2.5-pro",
        ]
    )

    public static let openai = VisionProvider(
        id: "openai",
        name: "OpenAI",
        shortName: "OpenAI",
        baseURL: URL(string: "https://api.openai.com/v1")!,
        console: "platform.openai.com",
        defaultModel: "gpt-4.1-mini",
        models: [
            "gpt-4.1-mini",
            "gpt-4.1",
            "gpt-4o-mini",
        ]
    )

    public static let custom = VisionProvider(
        id: "custom",
        name: "自定义（OpenAI 兼容）",
        shortName: "自定义 AI",
        baseURL: URL(string: "https://api.openai.com/v1")!,
        console: "任意支持 /chat/completions 的服务",
        defaultModel: "",
        models: [],
        isCustom: true
    )

    public static let all = [deepseek, moonshot, qwen, ark, gemini, openai, custom]

    /// 找不到时用第一个（DeepSeek）
    public static func find(_ id: String?) -> VisionProvider {
        all.first { $0.id == id } ?? deepseek
    }
}

/// 票面上的各栏，标「没把握」用
public enum TicketField: String, CaseIterable, Sendable {
    case title, date, format, cinema, hall, seat, price, currency, note, special, city
}

/// 从票面认出来的字段；认不出的字符串为空，票价、备注、特效厅为 nil
public struct TicketDraft: Equatable, Sendable {
    public var title = ""
    /// 已补零的 YYYY.MM.DD
    public var date = ""
    public var format = "2D"
    public var cinema = ""
    public var hall = ""
    public var seat = ""
    public var price: Double?
    public var currency = "CNY"
    public var note: String?
    public var special: String?
    /// 影院所在城市；认不出为空
    public var city = ""
    /// 认了但没把握的栏，表单里提示核对
    public var uncertain: Set<TicketField> = []

    public init() {}

    /// 认出了能用的东西（片名、日期、影院有一样）
    public var hasContent: Bool { !title.isEmpty || !date.isEmpty || !cinema.isEmpty }

    /// AI 漏掉的栏用本机认出的补上；补上的都算没把握
    public mutating func fillGaps(from local: TicketDraft) {
        func take(_ path: WritableKeyPath<TicketDraft, String>, _ field: TicketField) {
            guard self[keyPath: path].isEmpty, !local[keyPath: path].isEmpty else { return }
            self[keyPath: path] = local[keyPath: path]
            uncertain.insert(field)
        }
        take(\.title, .title)
        take(\.date, .date)
        take(\.cinema, .cinema)
        take(\.hall, .hall)
        take(\.seat, .seat)
        take(\.city, .city)
        if price == nil, let p = local.price {
            price = p
            uncertain.insert(.price)
        }
    }

    /// 仅在 AI 漏掉最基础的「片名 / 日期 / 影院」时才用本机 OCR 兜底，
    /// 不覆盖 AI 明确留空的票价、特效厅、备注等（例如通兑票无票价、普通厅无特效厅）
    public mutating func fillMissingCoreFields(from local: TicketDraft) {
        func take(_ path: WritableKeyPath<TicketDraft, String>, _ field: TicketField) {
            guard self[keyPath: path].isEmpty, !local[keyPath: path].isEmpty else { return }
            self[keyPath: path] = local[keyPath: path]
            uncertain.insert(field)
        }
        take(\.title, .title)
        take(\.date, .date)
        take(\.cinema, .cinema)
    }

    /// 填上了哪些栏，提示用（与网页版的提示一致）
    public var filledFields: [String] {
        var filled: [String] = []
        if !title.isEmpty { filled.append("片名") }
        if !date.isEmpty { filled.append("日期") }
        if !cinema.isEmpty { filled.append("影院") }
        if !hall.isEmpty { filled.append("影厅") }
        if !seat.isEmpty { filled.append("座位") }
        if price != nil { filled.append("票价") }
        if special != nil { filled.append("特效厅") }
        if note != nil { filled.append("备注") }
        return filled
    }
}

public enum TicketReaderError: LocalizedError, Equatable {
    case missingKey
    case missingBaseURL
    case missingModel
    case invalidKey(provider: String)
    case modelNotFound(model: String, suggestion: String)
    case http(status: Int, message: String)
    case noResult
    case unparsable

    public var errorDescription: String? {
        switch self {
        case .missingKey: "还没填 AI 识别的 API Key"
        case .missingBaseURL: "还没填自定义接口地址（Base URL）"
        case .missingModel: "还没填要使用的模型名称"
        case .invalidKey(let provider): "\(provider) API Key 无效，请检查设置"
        case .modelNotFound(let model, let suggestion):
            suggestion.isEmpty
                ? "模型「\(model)」不存在或当前 Key 无权限，请到设置中更换模型"
                : "模型「\(model)」不存在或当前 Key 无权限，请到设置中更换模型（如 \(suggestion)）"
        case .http(let status, let message): "识别请求失败（\(status)）\(message)"
        case .noResult: "模型未返回有效结果，请换一张更清晰的截图"
        case .unparsable: "结果解析失败，请重试"
        }
    }
}

/// 把取票截图发给视觉模型，认出片名、日期、影院等
public struct TicketReader: Sendable {
    public let provider: VisionProvider
    public let baseURL: URL?
    let apiKey: String
    let model: String
    let session: URLSession

    /// 实际用的模型：没填时是服务商的默认模型
    public var modelName: String { model }
    public var hasKey: Bool { !apiKey.isEmpty }
    /// 配置是否完整可发起请求
    public var isConfigured: Bool { !apiKey.isEmpty && baseURL != nil && !model.isEmpty }

    public init(
        provider: VisionProvider,
        baseURL: String? = nil,
        apiKey: String,
        model: String,
        session: URLSession = .shared
    ) {
        self.provider = provider
        if provider.isCustom {
            self.baseURL = baseURL.flatMap(Self.normalizeBaseURL)
        } else if let custom = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            self.baseURL = Self.normalizeBaseURL(custom)
        } else {
            self.baseURL = provider.baseURL
        }
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.isEmpty ? provider.defaultModel : model
        self.session = session
    }

    /// 规范化自定义 Base URL：去掉末尾斜杠与误粘的 /chat/completions 或 /models 后缀
    public static func normalizeBaseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        for suffix in ["/chat/completions", "/models"] {
            if s.lowercased().hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count))
            }
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// jpeg：压缩好的图片（最长边 1600、质量 0.92）。
    /// ocrText：本机文字识别读出的字，一起发过去帮模型认截图里的小字；没有为 nil
    public func read(jpeg: Data, ocrText: String? = nil, today: Date = .now) async throws -> TicketDraft {
        guard !apiKey.isEmpty else { throw TicketReaderError.missingKey }
        guard let baseURL else { throw TicketReaderError.missingBaseURL }
        guard !model.isEmpty else { throw TicketReaderError.missingModel }
        let prompt = Self.prompt(today: today, ocrText: ocrText)
        // 部分推理/新代模型（K2.5 / K3 / thinking / o-series / GPT-5+）锁死 temperature=1，直接发 1；
        // 其余模型先带 0.1，服务端明确说 temperature 不支持时再用 1 重试
        let locked = Self.temperatureLocked(model)
        var (data, status) = try await send(jpeg, baseURL: baseURL, prompt: prompt, temperature: locked ? 1 : 0.1)
        if status == 400, !locked {
            if Self.text(data).range(of: "temperature", options: .caseInsensitive) != nil {
                (data, status) = try await send(jpeg, baseURL: baseURL, prompt: prompt, temperature: 1)
            } else {
                throw TicketReaderError.http(status: 400, message: Self.snippet(data))
            }
        }
        if status == 401 { throw TicketReaderError.invalidKey(provider: provider.name) }
        if status == 404 { throw TicketReaderError.modelNotFound(model: model, suggestion: provider.defaultModel) }
        guard (200..<300).contains(status) else {
            throw TicketReaderError.http(status: status, message: Self.snippet(data))
        }
        return try Self.parseDraft(Self.content(of: data))
    }

    /// 检查 Key：列出这个 Key 能用的模型（不花额度）
    public func availableModels() async throws -> [String] {
        guard !apiKey.isEmpty else { throw TicketReaderError.missingKey }
        guard let baseURL else { throw TicketReaderError.missingBaseURL }
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TicketReaderError.invalidKey(provider: provider.name) }
        guard (200..<300).contains(status) else {
            throw TicketReaderError.http(status: status, message: Self.snippet(data))
        }
        return try Self.parseModels(data)
    }

    // MARK: - 请求

    private func send(_ jpeg: Data, baseURL: URL, prompt: String, temperature: Double) async throws -> (Data, Int) {
        let request = try Self.chatRequest(
            baseURL: baseURL, apiKey: apiKey, model: model,
            jpeg: jpeg, prompt: prompt, temperature: temperature
        )
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func chatRequest(
        provider: VisionProvider, apiKey: String, model: String,
        jpeg: Data, prompt: String, temperature: Double
    ) throws -> URLRequest {
        try chatRequest(baseURL: provider.baseURL, apiKey: apiKey, model: model, jpeg: jpeg, prompt: prompt, temperature: temperature)
    }

    static func chatRequest(
        baseURL: URL, apiKey: String, model: String,
        jpeg: Data, prompt: String, temperature: Double
    ) throws -> URLRequest {
        struct Body: Encodable {
            struct Message: Encodable {
                let role: String
                let content: [Part]
            }
            struct Part: Encodable {
                struct ImageURL: Encodable { let url: String }
                let type: String
                var text: String?
                var image_url: ImageURL?
            }
            let model: String
            let temperature: Double
            let messages: [Message]
        }
        let body = Body(model: model, temperature: temperature, messages: [
            .init(role: "user", content: [
                .init(type: "image_url", image_url: .init(url: "data:image/jpeg;base64," + jpeg.base64EncodedString())),
                .init(type: "text", text: prompt),
            ]),
        ])
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // 看图的模型慢，思考型的更慢
        request.timeoutInterval = 120
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    static func temperatureLocked(_ model: String) -> Bool {
        model.range(of: #"thinking|reasoner|k2\.\d|k3|\bo[134](-|$)|gpt-[56]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 与网页版的 PROMPT 一致，另外：告诉模型今天的日期（票面只有月日时好推断年份），
    /// 多要城市（新影院好填地区）和没把握的栏（表单里提示核对）；有本机读出的文字就附在后面
    static func prompt(today: Date, ocrText: String? = nil) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: today)
        let todayText = "\(c.year ?? 0) 年 \(c.month ?? 0) 月 \(c.day ?? 0) 日"
        var hint = ""
        if let ocrText = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocrText.isEmpty {
            hint = """


            下面是手机本机文字识别（OCR）从这张图里读出的文字，可能有错字、顺序也可能乱，\
            只用来对照截图里看不清的小字，以截图为准：
            <<<
            \(String(ocrText.prefix(2000)))
            >>>
            """
        }
        return """
        这是一张电影取票/购票页面的截图（可能来自淘票票、猫眼、影院小程序或取票机照片）。请提取观影信息，严格只输出 JSON，不要输出任何其他文字：

        {
          "title": "影片名（字符串）",
          "date": "放映日期，格式 YYYY.MM.DD（月日不足两位补零），如 2026.03.15（字符串）",
          "format": "影片拷贝版本，优先从这些值中选：\(formatOptions.joined(separator: "、"))（字符串）",
          "cinema": "影院全称，含分店名（字符串）",
          "hall": "影厅名称（字符串）",
          "seat": "座位，如 5排13座；多张票用空格分隔（字符串）",
          "price": "实际支付总价的数字，不含货币符号；截图中只有积分/通兑/兑换码而无金额时填 null",
          "currency": "price 的币种代码，从 \(supportedCurrencies.joined(separator: "、")) 中选；人民币填 CNY，港币填 HKD，以此类推；无法确定填 CNY",
          "note": "有价值的信息：点映、路演、观影团、国语配音等，没有则填 null",
          "special": "特效厅标注，仅当影厅为特效厅时填写，优先从这些值中选：\(specialHallOptions.joined(separator: "、"))；普通厅填 null",
          "city": "影院所在城市，如 深圳、东莞，不带「市」字（字符串）",
          "uncertain": "你没把握的字段名数组，如 [\\"date\\", \\"price\\"]；都有把握填 []"
        }

        注意：
        - date 是放映日期，不是购票日期；只有月日没有年份时，结合截图中的购票时间或当前年份推断（今天是 \(todayText)）
        - format 注意区分新旧标注：票面写「杜比影院」也按新标注填「杜比视界 2D / 杜比视界 3D」
        - 无法确定的字段：字符串填 ""，price/note/special 填 null\(hint)
        """
    }

    // MARK: - 解析

    static func content(of data: Data) throws -> String {
        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
            }
            let choices: [Choice]?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw TicketReaderError.noResult
        }
        return response.choices?.first?.message?.content ?? ""
    }

    /// 模型的回答里取出 JSON（可能包在 ``` 里，前后带说明文字）
    static func parseDraft(_ content: String) throws -> TicketDraft {
        let cleaned = content
            .replacingOccurrences(of: #"```(?:json)?"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end else {
            throw TicketReaderError.noResult
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(cleaned[start...end].utf8)) as? [String: Any] else {
            throw TicketReaderError.unparsable
        }
        func string(_ key: String) -> String {
            (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        var draft = TicketDraft()
        draft.title = string("title")
        draft.date = normalizeDate(string("date"))
        draft.format = string("format").isEmpty ? "2D" : string("format")
        draft.cinema = string("cinema")
        draft.hall = string("hall")
        draft.seat = string("seat")
        draft.price = price(object["price"])
        let currency = string("currency").uppercased()
        draft.currency = supportedCurrencies.contains(currency) ? currency : "CNY"
        draft.note = string("note").isEmpty ? nil : string("note")
        draft.special = string("special").isEmpty ? nil : string("special")
        draft.city = string("city").replacingOccurrences(of: "市$", with: "", options: .regularExpression)
        draft.uncertain = Set(((object["uncertain"] as? [Any]) ?? []).compactMap {
            ($0 as? String).flatMap { TicketField(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
        })
        return draft
    }

    /// 票价：数字；也接受「45.9」「¥45」「120元」这样的字符串（网页版只认数字）
    public static func price(_ value: Any?) -> Double? {
        var number: Double?
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            number = n.doubleValue
        } else if let s = value as? String {
            let halfwidth = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
            if let match = halfwidth.range(of: #"\d+(\.\d+)?"#, options: .regularExpression) {
                number = Double(halfwidth[match])
            }
        }
        guard let number, number.isFinite, number >= 0 else { return nil }
        return number
    }

    static func parseModels(_ data: Data) throws -> [String] {
        struct Response: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]?
        }
        return (try JSONDecoder().decode(Response.self, from: data).data ?? []).map(\.id)
    }

    private static func text(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
    }

    private static func snippet(_ data: Data) -> String {
        String(text(data).prefix(120))
    }
}
