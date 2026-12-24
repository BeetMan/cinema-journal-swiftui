import Foundation
import SwiftUI
import MovieTrackerCore

/// 记录日期（"YYYY.MM.DD"，日未知时末位为 "?"）的解析与中文显示
enum RecordDate {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "zh_Hans_CN")
        return c
    }()

    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    struct Parts {
        let year: Int
        let month: Int
        let day: Int?
    }

    static func parts(_ s: String) -> Parts? {
        let comps = s.split(separator: ".", omittingEmptySubsequences: false)
        guard comps.count == 3, let y = Int(comps[0]), let m = Int(comps[1]) else { return nil }
        return Parts(year: y, month: m, day: Int(comps[2]))
    }

    static func date(_ s: String) -> Date? {
        guard let p = parts(s), let d = p.day else { return nil }
        return calendar.date(from: DateComponents(year: p.year, month: p.month, day: d))
    }

    /// 表单的日期选择器用：日未知时取当月 1 日
    static func pickerDate(_ s: String) -> Date? {
        guard let p = parts(s) else { return nil }
        return calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day ?? 1))
    }

    /// 存储格式：2026.07.04；日未知时 2026.07.?
    static func string(from date: Date, dayUnknown: Bool) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let yearMonth = String(format: "%04ld.%02ld", c.year ?? 0, c.month ?? 0)
        return dayUnknown ? yearMonth + ".?" : yearMonth + String(format: ".%02ld", c.day ?? 0)
    }

    /// 海报墙上的短日期：12.20；日未知时为「12 月」
    static func short(_ s: String) -> String {
        guard let p = parts(s) else { return s }
        if let d = p.day { return String(format: "%02ld.%02ld", p.month, d) }
        return "\(p.month) 月"
    }

    /// 票根上的完整日期：2026.12.20 周六
    static func full(_ s: String) -> String {
        guard let date = date(s) else { return s.replacingOccurrences(of: "?", with: "？") }
        return "\(s) \(weekday(date))"
    }

    /// 中文月日：12月20日 周六
    static func monthDay(_ s: String) -> String {
        guard let p = parts(s) else { return s }
        guard let d = p.day, let date = date(s) else { return "\(p.year)年\(p.month)月" }
        return "\(p.month)月\(d)日 \(weekday(date))"
    }

    /// 与今天相差的天数，将来为正；日未知时为 nil
    static func daysFromToday(_ s: String) -> Int? {
        guard let date = date(s) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: date).day
    }

    static func relative(days: Int) -> String {
        switch days {
        case 0: "今天"
        case 1: "明天"
        case -1: "昨天"
        case 2...: "\(days) 天后"
        default: "\(-days) 天前"
        }
    }

    private static func weekday(_ date: Date) -> String {
        weekdays[calendar.component(.weekday, from: date) - 1]
    }
}

extension MovieRecord {
    var category: String { formatCategory(format: format, special: special) }

    /// 海报墙的简称和色点共用一次制式归类。
    var posterFormat: (name: String, color: Color)? {
        let category = self.category
        let name = shortFormat(for: category)
        guard !name.isEmpty else { return nil }
        let color = formatBrandColor(name.hasPrefix("杜比") ? "杜比视界" : category)
        return (name, brandTint(color))
    }

    /// 海报墙上的短制式名：杜比系列写具体名称，普通拷贝不冒用杜比影院标
    private func shortFormat(for category: String) -> String {
        switch category {
        case "CINITY":
            let hasLED = [formatTag.extra, hallTag?.variant].compactMap { $0 }.contains {
                $0.range(of: "LED", options: .caseInsensitive) != nil
            }
            return hasLED ? "CINITY LED" : "CINITY"
        case "杜比视界":
            let film = formatTag
            let hall = hallTag
            let isDolbySeries: (FormatBrand?) -> Bool = {
                $0 == .dolbyCinema || $0 == .dolbyVisionAtmos || $0 == .dolbyVision
            }
            if isDolbySeries(film.brand), let hb = hall?.brand, isDolbySeries(hb) {
                return Self.dolbyShortName(hb)
            }
            if let fb = film.brand, isDolbySeries(fb) {
                return Self.dolbyShortName(fb)
            }
            // 普通 2D/3D 拷贝放杜比厅时，只显示普通制式（若有全景声则显示杜比全景声）
            if film.sound.contains(.dolbyAtmos) { return "杜比全景声" }
            if let dim = film.dimension { return dim }
            return hall?.brand.map(Self.dolbyShortName) ?? "杜比视界"
        case "中国巨幕":
            return "巨幕"
        case "LUXE 巨幕":
            return "LUXE"
        case "Onyx LED":
            return "Onyx"
        case "普通 2D", "普通 3D", "其他":
            if hallTag?.brand == .dolbyAtmos || formatTag.sound.contains(.dolbyAtmos) {
                return "杜比全景声"
            }
            if category == "其他" { return "" }
            return category == "普通 3D" ? "3D" : "2D"
        default:
            return category
        }
    }

    private static func dolbyShortName(_ brand: FormatBrand) -> String {
        switch brand {
        case .dolbyCinema: "杜比影院"
        case .dolbyVisionAtmos: "杜比视界+全景声"
        case .dolbyVision: "杜比视界"
        case .dolbyAtmos: "杜比全景声"
        default: brand.spokenName
        }
    }

    /// 拷贝制式 + 特效厅标注
    var formatTags: [String] {
        [format, special ?? ""].filter { !$0.isEmpty }
    }

    var daysFromToday: Int? { RecordDate.daysFromToday(date) }

    var isUpcoming: Bool { (daysFromToday ?? -1) > 0 }

    /// TMDB 片名与本地不同时附上，再加上映年份
    func tmdbCaption(_ match: PosterMatch?) -> String? {
        guard let match else { return nil }
        var parts: [String] = []
        if match.title != title { parts.append(match.title) }
        if let year = match.year { parts.append("\(year) 年上映") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 地区 · 影厅 · 座位，空的跳过
    var placeLine: String {
        [region, hall, seat].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
