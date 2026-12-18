import SwiftUI
import MovieTrackerCore

/// 横版票根外形：正券与右侧存根之间是打孔线，上下边各挖一个半圆缺口
struct SideTicketShape: Shape {
    var stubWidth: CGFloat
    var notchRadius: CGFloat = 9
    var cornerRadius: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        let x = rect.maxX - stubWidth
        let d = notchRadius * 2
        var notches = Path()
        notches.addEllipse(in: CGRect(x: x - notchRadius, y: rect.minY - notchRadius, width: d, height: d))
        notches.addEllipse(in: CGRect(x: x - notchRadius, y: rect.maxY - notchRadius, width: d, height: d))
        return body.subtracting(notches)
    }
}

/// 竖向打孔虚线
struct VerticalPerforation: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0.5, y: 0))
                p.addLine(to: CGPoint(x: 0.5, y: geo.size.height))
            }
            .stroke(Palette.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
        }
        .frame(width: 1)
    }
}

/// 制式标签：品牌色描底的胶囊
struct FormatChip: View {
    let text: String
    let color: Color
    var size: CGFloat = 11

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// 票根卡片（大卡片布局）：左边海报，中间场次，打孔线右边是序号存根
struct TicketCard: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    var height: CGFloat = 188

    private var stubWidth: CGFloat { (height * 0.34).rounded() }
    private var shape: SideTicketShape { SideTicketShape(stubWidth: stubWidth) }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: (height * 2 / 3).rounded())
                .overlay { PosterArt(path: match?.poster, title: record.title) }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if record.isUpcoming {
                        Text("待看")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Palette.amber, in: Capsule())
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(8)
                    }
                }

            details
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            stub
                .frame(width: stubWidth)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .leading) {
                    VerticalPerforation().padding(.vertical, 14)
                }
        }
        .frame(height: height)
        .background(Palette.surface)
        .clipShape(shape)
        .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 7)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 窄的时候只留日期
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "ADMIT ONE").eyebrow(Palette.accent).fixedSize()
                    Spacer(minLength: 4)
                    dateLabel
                }
                dateLabel
            }
            Text(record.title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .padding(.top, 10)

            Spacer(minLength: 6)

            if !record.cinema.isEmpty {
                Text(record.cinema)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
            }
            let place = [record.region, record.hall, record.seat].filter { !$0.isEmpty }.joined(separator: " · ")
            if !place.isEmpty {
                Text(place)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            // 放不下两个制式标签时只留第一个；一个加票价还放不下（窄屏上的「3D/杜比全景声」），
            // 标签截断，不把卡片撑宽
            ViewThatFits(in: .horizontal) {
                tagRow(record.formatTags)
                tagRow(Array(record.formatTags.prefix(1)))
                tagRow(Array(record.formatTags.prefix(1)), chipsFixed: false)
            }
            .padding(.top, 10)
        }
    }

    private var dateLabel: some View {
        Text(verbatim: record.date.replacingOccurrences(of: "?", with: "？"))
            .font(Typeface.mono(11))
            .foregroundStyle(Palette.muted)
            .fixedSize()
    }

    private func tagRow(_ tags: [String], chipsFixed: Bool = true) -> some View {
        HStack(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                FormatChip(text: tag, color: record.brandColor)
                    .fixedSize(horizontal: chipsFixed, vertical: true)
            }
            Spacer(minLength: 4)
            if record.price != nil {
                Text(verbatim: formatPrice(record.price, currency: record.currency))
                    .font(Typeface.mono(12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
            }
        }
    }

    private var stub: some View {
        VStack(spacing: 1) {
            Text(verbatim: "No.")
                .font(Typeface.mono(9))
                .foregroundStyle(Palette.muted)
            Text(verbatim: ordinal.map(String.init) ?? "—")
                .font(Typeface.numeral(26))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Spacer(minLength: 8)
            // 竖排的装饰条码，像撕下来的存根
            let length = max(height - 100, 40)
            Barcode(seed: ticketNumber(for: record.id), unit: 0.5)
                .frame(width: length, height: 18)
                .rotationEffect(.degrees(-90))
                .frame(width: 18, height: length)
                .foregroundStyle(Palette.ink.opacity(0.8))
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 6)
    }
}
