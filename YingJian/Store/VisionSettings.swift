import Foundation
import MovieTrackerCore

/// AI 识别电影票的设置：服务商、模型存 UserDefaults，Key 存钥匙串。只在本机，不同步（与网页版一样各设备各填）
enum VisionSettings {
    static let providerKey = "visionProvider"
    /// 只在本机识别：截图不上传（与网页版的 OCR 模式「本地」一致）
    static let localOnlyKey = "visionLocalOnly"
    private static let aliasesKey = "ticketAliases"

    static var provider: VisionProvider {
        .find(UserDefaults.standard.string(forKey: providerKey))
    }

    static var localOnly: Bool { UserDefaults.standard.bool(forKey: localOnlyKey) }

    /// 记下的识别改法（只在本机）
    static var aliases: TicketAliases {
        get {
            UserDefaults.standard.data(forKey: aliasesKey)
                .flatMap { try? JSONDecoder().decode(TicketAliases.self, from: $0) } ?? TicketAliases()
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: aliasesKey)
        }
    }

    static func apiKey(for provider: VisionProvider) -> String {
        keyItem(provider).read().flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func saveAPIKey(_ key: String, for provider: VisionProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != apiKey(for: provider) else { return }
        if trimmed.isEmpty {
            keyItem(provider).delete()
        } else {
            try keyItem(provider).write(Data(trimmed.utf8))
        }
    }

    /// 填过的模型；没填为空（用服务商的默认模型）
    static func savedModel(for provider: VisionProvider) -> String {
        UserDefaults.standard.string(forKey: modelKey(provider)) ?? ""
    }

    static func saveModel(_ model: String, for provider: VisionProvider) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == provider.defaultModel {
            UserDefaults.standard.removeObject(forKey: modelKey(provider))
        } else {
            UserDefaults.standard.set(trimmed, forKey: modelKey(provider))
        }
    }

    /// 当前服务商的识别器
    static func reader() -> TicketReader {
        let provider = provider
        return TicketReader(provider: provider, apiKey: apiKey(for: provider), model: savedModel(for: provider))
    }

    private static func modelKey(_ provider: VisionProvider) -> String { "visionModel.\(provider.id)" }

    private static func keyItem(_ provider: VisionProvider) -> KeychainItem {
        KeychainItem(service: "app.yingjian.vision.\(provider.id)", account: "apiKey")
    }
}
