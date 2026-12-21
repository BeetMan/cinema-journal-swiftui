import Foundation
import MovieTrackerCore

/// 电影票识别模式：清晰区分「本机离线」与「云端视觉模型」
enum VisionRecognitionMode: String, CaseIterable, Identifiable {
    case local
    case cloud

    var id: String { rawValue }

    var label: String {
        switch self {
        case .local: "本机识别"
        case .cloud: "云端 AI"
        }
    }
}

/// 识别电影票的设置：模式、服务商、模型、自定义 Base URL 存 UserDefaults，Key 存钥匙串。只在本机，不同步
enum VisionSettings {
    static let modeKey = "visionRecognitionMode"
    static let providerKey = "visionProvider"
    static let customBaseURLKey = "visionCustomBaseURL"
    /// 兼容旧版本开关
    static let legacyLocalOnlyKey = "visionLocalOnly"
    private static let aliasesKey = "ticketAliases"

    /// 当前识别模式（老用户无缝迁移：已填过 Key 且未关云端时保留云端模式，新用户默认本机即用）
    static var mode: VisionRecognitionMode {
        get {
            if let raw = UserDefaults.standard.string(forKey: modeKey),
               let parsed = VisionRecognitionMode(rawValue: raw) {
                return parsed
            }
            if UserDefaults.standard.bool(forKey: legacyLocalOnlyKey) {
                return .local
            }
            return reader().isConfigured ? .cloud : .local
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: modeKey)
            UserDefaults.standard.set(newValue == .local, forKey: legacyLocalOnlyKey)
        }
    }

    static var provider: VisionProvider {
        .find(UserDefaults.standard.string(forKey: providerKey))
    }

    static var customBaseURL: String {
        get { UserDefaults.standard.string(forKey: customBaseURLKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: customBaseURLKey) }
    }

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
            try keyItem(provider).delete()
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
        if trimmed.isEmpty || (!provider.isCustom && trimmed == provider.defaultModel) {
            UserDefaults.standard.removeObject(forKey: modelKey(provider))
        } else {
            UserDefaults.standard.set(trimmed, forKey: modelKey(provider))
        }
    }

    /// 当前服务商的识别器
    static func reader(
        for provider: VisionProvider = VisionSettings.provider,
        baseURL: String? = nil,
        apiKey: String? = nil,
        model: String? = nil
    ) -> TicketReader {
        let resolvedURL = provider.isCustom ? (baseURL ?? customBaseURL) : nil
        return TicketReader(
            provider: provider,
            baseURL: resolvedURL,
            apiKey: apiKey ?? Self.apiKey(for: provider),
            model: model ?? savedModel(for: provider)
        )
    }

    /// 扫描区显示的简短引擎标签
    static var activeEngineBadge: String {
        switch mode {
        case .local:
            return OnDeviceTicketLLM.isAvailable ? "Apple 智能" : "本机规则"
        case .cloud:
            let r = reader()
            guard r.isConfigured else { return "云端未配置" }
            return r.modelName.isEmpty ? r.provider.shortName : r.modelName
        }
    }

    /// 设置页摘要
    static var settingsSummary: String {
        switch mode {
        case .local:
            return OnDeviceTicketLLM.isAvailable ? "本机 · Apple 智能" : "本机 · 离线规则"
        case .cloud:
            let r = reader()
            guard r.isConfigured else { return "云端 AI（待配置）" }
            return "\(r.provider.shortName) · \(r.modelName)"
        }
    }

    private static func modelKey(_ provider: VisionProvider) -> String { "visionModel.\(provider.id)" }

    private static func keyItem(_ provider: VisionProvider) -> KeychainItem {
        KeychainItem(service: "app.yingjian.vision.\(provider.id)", account: "apiKey")
    }
}
