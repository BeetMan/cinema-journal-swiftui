import Foundation
import MovieTrackerCore

/// 读取与恢复本机设置（随完整备份 JSON 导入导出；可选含明文 TMDB / OMDb Key，不含云端 AI Key 与 WebDAV 密码/口令）
enum AppBackupBridge {
    @MainActor
    static func capture(tmdbKey: String = "", omdbKey: String = "") -> AppBackupSettings {
        let defaults = UserDefaults.standard
        var models: [String: String] = [:]
        for provider in VisionProvider.all {
            let model = VisionSettings.savedModel(for: provider)
            if !model.isEmpty { models[provider.id] = model }
        }
        let cinemaIgnores = IgnoreList(rawValue: defaults.string(forKey: IgnoreList.cinemaMerges) ?? "")?.ids.sorted()
        let titleIgnores = IgnoreList(rawValue: defaults.string(forKey: IgnoreList.titleFixes) ?? "")?.ids.sorted()
        let aliases = VisionSettings.aliases
        let hasAliases = !aliases.titles.isEmpty || !aliases.cinemas.isEmpty || !aliases.halls.isEmpty
        let trimmedTMDB = tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOMDb = omdbKey.trimmingCharacters(in: .whitespacesAndNewlines)

        return AppBackupSettings(
            appearance: defaults.string(forKey: Appearance.storageKey),
            homeLayout: defaults.string(forKey: HomeLayout.storageKey),
            visionMode: defaults.string(forKey: VisionSettings.modeKey),
            visionProvider: defaults.string(forKey: VisionSettings.providerKey),
            visionCustomBaseURL: defaults.string(forKey: VisionSettings.customBaseURLKey),
            visionModels: models.isEmpty ? nil : models,
            ignoredCinemaMerges: (cinemaIgnores?.isEmpty == false) ? cinemaIgnores : nil,
            ignoredTitleFixes: (titleIgnores?.isEmpty == false) ? titleIgnores : nil,
            ignoredMatchReviews: nil,
            ticketAliases: hasAliases ? aliases : nil,
            tmdbKey: trimmedTMDB.isEmpty ? nil : trimmedTMDB,
            omdbKey: trimmedOMDb.isEmpty ? nil : trimmedOMDb
        )
    }

    @MainActor
    static func apply(_ settings: AppBackupSettings) {
        let defaults = UserDefaults.standard
        if let raw = settings.appearance, let appearance = Appearance(rawValue: raw) {
            defaults.set(appearance.rawValue, forKey: Appearance.storageKey)
            appearance.apply()
        }
        if let raw = settings.homeLayout, let layout = HomeLayout(rawValue: raw) {
            defaults.set(layout.rawValue, forKey: HomeLayout.storageKey)
        }
        if let raw = settings.visionMode, let mode = VisionRecognitionMode(rawValue: raw) {
            VisionSettings.mode = mode
        }
        if let providerID = settings.visionProvider {
            defaults.set(VisionProvider.find(providerID).id, forKey: VisionSettings.providerKey)
        }
        if let customURL = settings.visionCustomBaseURL,
           VisionSettings.apiKey(for: .custom).isEmpty ||
            TicketReader.normalizeBaseURL(customURL) == TicketReader.normalizeBaseURL(VisionSettings.customBaseURL) {
            VisionSettings.customBaseURL = customURL
        }
        if let models = settings.visionModels {
            for provider in VisionProvider.all {
                if let model = models[provider.id] {
                    VisionSettings.saveModel(model, for: provider)
                }
            }
        }
        if let cinemaIgnores = settings.ignoredCinemaMerges {
            var current = IgnoreList(rawValue: defaults.string(forKey: IgnoreList.cinemaMerges) ?? "") ?? IgnoreList()
            current.ids.formUnion(cinemaIgnores)
            defaults.set(current.rawValue, forKey: IgnoreList.cinemaMerges)
        }
        if let titleIgnores = settings.ignoredTitleFixes {
            var current = IgnoreList(rawValue: defaults.string(forKey: IgnoreList.titleFixes) ?? "") ?? IgnoreList()
            current.ids.formUnion(titleIgnores)
            defaults.set(current.rawValue, forKey: IgnoreList.titleFixes)
        }
        if let aliases = settings.ticketAliases {
            var merged = VisionSettings.aliases
            for (k, v) in aliases.titles { merged.titles[k] = v }
            for (k, v) in aliases.cinemas { merged.cinemas[k] = v }
            for (k, v) in aliases.halls { merged.halls[k] = v }
            VisionSettings.aliases = merged
        }
    }
}
