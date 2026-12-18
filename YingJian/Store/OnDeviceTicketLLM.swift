import Foundation
import MovieTrackerCore

#if canImport(FoundationModels)
import FoundationModels
#endif

/// 本机 Apple 智能提取器（iOS 26+ FoundationModels）：
/// 结合 Vision OCR 读出的文字，在设备端离线提取结构化电影票信息；旧系统或未开启 Apple 智能时自动回退规则解析。
enum OnDeviceTicketLLM {
    enum Status: Equatable {
        case available
        case unavailable(String)
    }

    static var isAvailable: Bool {
        if case .available = status { return true }
        return false
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable("系统设置中尚未开启 Apple 智能，当前使用离线规则解析")
            case .unavailable(.modelNotReady):
                return .unavailable("Apple 智能本机模型正在下载准备中，当前暂用离线规则解析")
            case .unavailable(.deviceNotEligible):
                return .unavailable("当前设备不支持 Apple 智能，使用离线规则解析")
            case .unavailable:
                return .unavailable("Apple 智能暂不可用，使用离线规则解析")
            }
        }
        #endif
        return .unavailable("需要 iOS 26 及支持 Apple 智能的设备，当前使用离线规则解析")
    }

    /// 用本机系统大模型将 OCR 文本结构化为 TicketDraft；不可用或失败时返回 nil 由规则解析兜底
    static func parse(ocrText: String, knownRegions: [String], today: Date = .now) async -> TicketDraft? {
        let trimmed = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await parseWithFoundationModels(ocrText: trimmed, knownRegions: knownRegions, today: today)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct ExtractedTicketFields {
    @Guide(description: "电影片名，不含广告语、影院名或场次信息；看不出留空字符串")
    var title: String

    @Guide(description: "放映日期，严格使用 YYYY.MM.DD 格式（如 2026.03.15），不要填购票下单日期；看不出留空字符串")
    var date: String

    @Guide(description: "影片放映制式，优先从 2D、3D、IMAX 2D、IMAX 3D、杜比视界 2D、杜比视界 3D、CINITY 2D、CINITY 3D 中选；默认 2D")
    var format: String

    @Guide(description: "影院全称，尽量包含括号分店名；看不出留空字符串")
    var cinema: String

    @Guide(description: "影厅名称，如 3号厅、激光IMAX厅；看不出留空字符串")
    var hall: String

    @Guide(description: "座位号，如 5排13座，多张用空格分隔；看不出留空字符串")
    var seat: String

    @Guide(description: "实际支付总金额的数字字符串，不含货币符号（如 59.9）；通兑券或无金额留空字符串")
    var price: String

    @Guide(description: "币种代码：CNY、HKD、MOP、TWD、USD、EUR、JPY、KRW，默认 CNY")
    var currency: String

    @Guide(description: "特效厅标签（如 IMAX GT、IMAX GT 胶片、IMAX COLA、IMAX 球幕、杜比视界·全景声厅、杜比全景声厅、CINITY LED、CINITY、中国巨幕、4DX、ScreenX、球幕影院、飞行影院）；普通厅留空字符串")
    var special: String

    @Guide(description: "影院所在城市名，不带市字（如 深圳、北京）；看不出留空字符串")
    var city: String

    @Guide(description: "点映、路演、观影团、国语配音、零点场等简短备注；没有留空字符串")
    var note: String
}

@available(iOS 26.0, *)
private extension OnDeviceTicketLLM {
    static func parseWithFoundationModels(
        ocrText: String,
        knownRegions: [String],
        today: Date
    ) async -> TicketDraft? {
        guard SystemLanguageModel.default.isAvailable else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: today)
        let todayText = "\(c.year ?? 0)年\(c.month ?? 0)月\(c.day ?? 0)日"

        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(
            model: model,
            instructions: """
            你是电影票信息提取助手。根据手机 OCR 识别出的电影票/取票页面文字，提取结构化观影记录字段。
            规则：
            - date 必须是放映日期（不是购票/下单日期），格式 YYYY.MM.DD；只有月日时结合今天（\(todayText)）推断年份。
            - 票面写「杜比影院」时 format 填「杜比视界 2D」或「杜比视界 3D」。
            - 看不出或没有的字段一律留空字符串，不要编造。
            """
        )

        let prompt = """
        请从以下 OCR 识别文本中提取电影票信息：
        \(String(ocrText.prefix(1800)))
        """

        do {
            let response = try await session.respond(to: prompt, generating: ExtractedTicketFields.self)
            let out = response.content
            var draft = TicketDraft()
            draft.title = out.title.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.date = normalizeDate(out.date.trimmingCharacters(in: .whitespacesAndNewlines))
            let fmt = out.format.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.format = fmt.isEmpty ? "2D" : fmt
            draft.cinema = out.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.hall = out.hall.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.seat = out.seat.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.price = TicketReader.price(out.price)
            let cur = out.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            draft.currency = supportedCurrencies.contains(cur) ? cur : "CNY"
            let special = out.special.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.special = (special.isEmpty || special == "普通厅" || special.lowercased() == "null") ? nil : special
            let note = out.note.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.note = (note.isEmpty || note.lowercased() == "null") ? nil : note
            let rawCity = out.city
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "市$", with: "", options: .regularExpression)
            if !rawCity.isEmpty {
                draft.city = rawCity
            } else {
                draft.city = knownRegions
                    .filter { $0.count >= 2 }
                    .sorted { $0.count > $1.count }
                    .first { ocrText.contains($0) } ?? ""
            }
            return draft.hasContent ? draft : nil
        } catch {
            return nil
        }
    }
}
#endif
