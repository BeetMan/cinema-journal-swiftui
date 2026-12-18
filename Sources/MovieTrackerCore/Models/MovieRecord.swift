import Foundation

public struct MovieRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// "YYYY.MM.DD"，日未知时末位为 "?"
    public var date: String
    public var format: String
    public var cinema: String
    public var hall: String
    public var seat: String
    public var price: Double?
    /// 币种代码，缺省 CNY
    public var currency: String
    public var note: String?
    public var special: String?
    public var region: String
    public var year: Int
    /// 毫秒时间戳；0 表示旧数据迁移
    public var updatedAt: Int64

    public init(
        id: String = UUID().uuidString,
        title: String,
        date: String,
        format: String = "",
        cinema: String = "",
        hall: String = "",
        seat: String = "",
        price: Double? = nil,
        currency: String = "CNY",
        note: String? = nil,
        special: String? = nil,
        region: String = "",
        year: Int? = nil,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.format = format
        self.cinema = cinema
        self.hall = hall
        self.seat = seat
        self.price = price
        self.currency = currency
        self.note = note
        self.special = special
        self.region = region
        self.year = year ?? Self.deriveYear(from: date)
        self.updatedAt = updatedAt
    }

    public static func deriveYear(from date: String) -> Int {
        let trimmed = date.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 4, let y = Int(trimmed.prefix(4)) else {
            return Calendar.current.component(.year, from: .now)
        }
        return y
    }
}

public let supportedCurrencies = ["CNY", "HKD", "MOP", "TWD", "USD", "EUR", "JPY", "KRW"]

public let currencySymbols: [String: String] = [
    "CNY": "¥", "HKD": "HK$", "MOP": "MOP$", "TWD": "NT$",
    "USD": "US$", "EUR": "€", "JPY": "JP¥", "KRW": "₩",
]

public func currencySymbol(for code: String?) -> String {
    currencySymbols[code ?? "CNY"] ?? "\(code ?? "") "
}

public func formatPrice(_ price: Double?, currency: String?) -> String {
    guard let price else { return "—" }
    let formatted = String(format: price.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.2f", price)
    return "\(currencySymbol(for: currency))\(formatted)"
}

/// 粗略汇率（1 单位 → 人民币），仅用于跨币种排序
private let approxCNYRate: [String: Double] = [
    "CNY": 1, "HKD": 0.92, "MOP": 0.89, "TWD": 0.22,
    "USD": 7.1, "EUR": 7.7, "JPY": 0.047, "KRW": 0.0052,
]

public func approxCNY(price: Double?, currency: String?) -> Double? {
    guard let price else { return nil }
    return price * (approxCNYRate[currency ?? "CNY"] ?? 1)
}
