import SwiftUI
import UIKit

extension EdgeInsets {
    /// Duo 的状态栏只占右侧。普通 iPhone 横屏时两边都要避开屏幕开孔。
    var hasTrailingStatusRail: Bool {
        trailing >= 44 && leading < 44 && top < 36
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    func darkened(by amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * (1 - amount), green: g * (1 - amount), blue: b * (1 - amount), alpha: a)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }

    /// 随系统深浅色切换
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

/// 影见的配色：浅色是暖白的纸，深色是熄了灯的放映厅；点缀色沿用网页版票根的琥珀色
enum Palette {
    static let background = Color(light: 0xF3EEE5, dark: 0x0D0C0B)
    static let surface = Color(light: 0xFFFDF8, dark: 0x1A1816)
    static let ink = Color(light: 0x1C1917, dark: 0xF4F1EA)
    static let muted = Color(light: 0x78716C, dark: 0xA8A29E)
    static let accent = Color(light: 0xB45309, dark: 0xF59E0B)
    /// 不随深浅色变化的琥珀色，用在始终是深色底的地方
    static let amber = Color(hex: 0xF59E0B)
    static let hairline = Color(light: 0x1C1917, dark: 0xFFFFFF).opacity(0.1)
}

enum Typeface {
    /// 衬线数字：年份、序号、统计
    static func numeral(_ size: CGFloat, weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// 等宽：日期、票号
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension View {
    /// 字距加宽的小号标签：票根栏目名、品牌行
    func eyebrow(_ color: Color = Palette.muted) -> some View {
        font(.system(size: 10.5, weight: .semibold))
            .tracking(2)
            .foregroundStyle(color)
    }

    /// 海报墙 → 详情页的缩放转场（iOS 18 起）
    @ViewBuilder
    func zoomSource(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func zoomDestination(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}
