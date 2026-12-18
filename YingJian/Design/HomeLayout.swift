import Foundation

/// 首页的排布方式，只存在本机，不同步
enum HomeLayout: String, CaseIterable, Identifiable {
    case wall
    case tickets

    static let storageKey = "homeLayout"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .wall: "海报墙"
        case .tickets: "票根卡片"
        }
    }

    var icon: String {
        switch self {
        case .wall: "square.grid.3x3"
        case .tickets: "ticket"
        }
    }
}
