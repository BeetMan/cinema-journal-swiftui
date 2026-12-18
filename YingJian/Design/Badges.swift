import SwiftUI
import MovieTrackerCore

/// 院线的代表色：由名字决定，同一院线在各处颜色一样
func chainColor(_ chain: String) -> Color {
    guard !chain.isEmpty else { return Palette.muted }
    let hue = Double(ticketNumber(for: chain) % 360) / 360
    return Color(uiColor: UIColor { traits in
        UIColor(hue: hue, saturation: 0.5, brightness: traits.userInterfaceStyle == .dark ? 0.62 : 0.5, alpha: 1)
    })
}

/// 院线徽标：圆角方块里写院线名的前两个字
struct ChainBadge: View {
    let chain: String
    var size: CGFloat = 42

    var body: some View {
        let mark = chain.isEmpty ? "?" : String(chain.prefix(chain.first?.isASCII == true ? 3 : 2))
        Text(mark)
            .font(.system(size: size * (mark.count > 2 ? 0.26 : 0.32), weight: .bold))
            .foregroundStyle(.white)
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .padding(4)
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [chainColor(chain), chainColor(chain).opacity(0.75)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            )
            .accessibilityHidden(true)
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
