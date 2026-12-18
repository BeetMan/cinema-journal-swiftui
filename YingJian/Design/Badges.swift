import SwiftUI
import MovieTrackerCore

private let chainBrandHex: [String: UInt32] = [
    "万达": 0x005BAC, "万象": 0x292524, "CGV": 0xD91E2A, "卢米埃": 0x5B2C82, "博纳": 0xC8102E,
    "奥斯卡": 0xB45309, "幸福蓝海": 0x0369A1, "沃美": 0x0F766E, "寰映": 0xC8102E, "上影": 0xC8102E,
    "横店": 0xB91C1C, "中影": 0xC8102E, "英皇": 0xA16207, "UME": 0x1D4ED8, "金逸": 0xDC2626,
    "大地": 0xB91C1C, "耀莱成龙": 0x92400E, "星轶": 0xBE123C, "华夏": 0xB91C1C, "保利": 0x991B1B,
    "百老汇": 0xEA580C, "嘉禾": 0xEA580C, "MCL": 0xCA8A04, "星美": 0x1D4ED8, "太平洋": 0x0284C7,
    "苏宁": 0x1E40AF, "文投": 0x991B1B, "喜满客": 0xDC2626, "海岸": 0x0E7490, "宝能": 0xB45309,
    "银兴": 0x0369A1, "新天地": 0xB91C1C, "嘉华": 0xBE123C, "百丽宫": 0x7F1D1D, "飞扬": 0x2563EB,
    "Cinema City": 0xBE123C, "AMC": 0xDC2626, "Cinemark": 0xB91C1C,
]

/// 院线的代表色：知名院线用品牌色，其余由名字稳定生成
func chainColor(_ chain: String) -> Color {
    guard !chain.isEmpty else { return Palette.muted }
    if let hex = chainBrandHex[chain] {
        return Color(hex: hex)
    }
    let hue = Double(ticketNumber(for: chain) % 360) / 360
    return Color(uiColor: UIColor { traits in
        UIColor(hue: hue, saturation: 0.5, brightness: traits.userInterfaceStyle == .dark ? 0.62 : 0.5, alpha: 1)
    })
}

/// 院线徽标：有内置 Logo 用 Logo，没有就在圆角方块里写院线名的前两个字
struct ChainBadge: View {
    let chain: String
    var size: CGFloat = 42
    var date: String? = nil

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
    }

    private var tile: LinearGradient {
        LinearGradient(
            colors: [chainColor(chain), chainColor(chain).opacity(0.75)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    var body: some View {
        if let assetName = chainLogoName(chain, on: date), let logo = BrandArt.image(assetName) {
            if logo.renderingMode == .alwaysTemplate {
                // 单色 Logo：白色画在院线色的方块上
                Image(uiImage: logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .padding(size * 0.17)
                    .frame(width: size, height: size)
                    .background(tile, in: shape)
                    .accessibilityHidden(true)
            } else if isFullBleedChainLogo(assetName) {
                // 满铺 App 图标 / 黑底全幅徽标：直接铺满圆角方块，不加多余白框
                Image(uiImage: logo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
                    .accessibilityHidden(true)
            } else {
                // 彩色 Logo：原样放在白底上，像 App 图标
                Image(uiImage: logo)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.14)
                    .frame(width: size, height: size)
                    .background(Color.white, in: shape)
                    .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
                    .accessibilityHidden(true)
            }
        } else {
            initials
        }
    }

    @ViewBuilder
    private var initials: some View {
        let mark = chainWordmark(chain)
        let fontScale: CGFloat = switch mark.count {
        case ...2: 0.34
        case 3: 0.27
        case 4: 0.23
        default: 0.20
        }
        Text(mark)
            .font(.system(size: size * fontScale, weight: .bold, design: chain == "百丽宫" ? .serif : .default))
            .tracking(mark.allSatisfy(\.isASCII) ? 0.6 : 0)
            .foregroundStyle(.white)
            .minimumScaleFactor(0.55)
            .lineLimit(1)
            .padding(3)
            .frame(width: size, height: size)
            .background(tile, in: shape)
            .accessibilityHidden(true)
    }

    private func chainWordmark(_ chain: String) -> String {
        switch chain {
        case "": "?"
        case "百丽宫": "PALACE"
        case "星轶": "STARX"
        case "幸福蓝海": "蓝海"
        case "耀莱成龙": "耀莱"
        case "太平洋": "太平洋"
        case "新天地": "新天地"
        case "喜满客": "喜满客"
        default: String(chain.prefix(chain.first?.isASCII == true ? 3 : 2))
        }
    }
}

/// 筛选用的胶囊按钮
struct FilterChip: View {
    let title: String
    var count: Int?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let count {
                    Text(verbatim: String(count))
                        .font(Typeface.mono(11))
                        .opacity(0.7)
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Color.black.opacity(0.85) : Palette.ink)
            .background(selected ? AnyShapeStyle(Palette.amber) : AnyShapeStyle(Palette.surface), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? .clear : Palette.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 卡片底：工具箱、整理页的各个块
struct CardBackground: ViewModifier {
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func card(radius: CGFloat = 18) -> some View { modifier(CardBackground(radius: radius)) }
}

/// 年月：2023.04.05 → 2023.04；用在时间范围上
func yearMonth(_ date: String) -> String {
    String(date.prefix(7))
}

/// 时间范围：同一个月只写一次
func dateSpan(_ first: String, _ last: String) -> String {
    let (a, b) = (yearMonth(first), yearMonth(last))
    return a == b ? a : "\(a) – \(b)"
}
