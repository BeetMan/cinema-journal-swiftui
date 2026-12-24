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

/// 只有封面订阅落点变化，起手和松手都无需重新排版右边的场次与存根。
private struct TicketPosterVisibility: ViewModifier {
    let controller: TicketTransitionController?
    let recordID: String

    func body(content: Content) -> some View {
        let hidden = controller?.hidesHomePoster(at: .list(recordID)) == true
        content.opacity(hidden ? 0 : 1)
    }
}

/// 票根卡片（大卡片布局）：左边海报，中间场次，打孔线右边是序号存根
struct TicketCard: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    var height: CGFloat = 188
    var controller: TicketTransitionController? = nil

    var stubWidth: CGFloat { Self.stubWidth(for: height) }
    var posterWidth: CGFloat { Self.posterWidth(for: height) }
    private var shape: SideTicketShape { SideTicketShape(stubWidth: stubWidth) }

    static func stubWidth(for height: CGFloat) -> CGFloat { (height * 0.34).rounded() }
    static func posterWidth(for height: CGFloat) -> CGFloat { (height * 2 / 3).rounded() }

    var body: some View {
        HStack(spacing: 0) {
            posterPanel
                .modifier(TicketPosterVisibility(controller: controller, recordID: record.id))
            detailsPanel
            stubPanel
        }
        .frame(height: height)
        // 整张票只裁切一次，避免给每个文字、徽标图层分别加异形遮罩。
        .compositingGroup()
        .clipShape(shape)
        .background {
            // 阴影只跟随纸张轮廓，海报加载和转场隐藏都不改变投影。
            shape.fill(Palette.surface)
                .shadow(color: .black.opacity(0.12), radius: 14, y: 7)
        }
        .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    /// 左侧海报区（转场拆票时复用同一布局）
    var posterPanel: some View {
        Color.clear
            .frame(width: posterWidth)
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
    }

    /// 中间场次信息区（转场拆票时复用同一布局）
    var detailsPanel: some View {
        details
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 右侧存根区（含打孔线）
    var stubPanel: some View {
        stubContent
            .overlay(alignment: .leading) {
                VerticalPerforation().padding(.vertical, 14)
            }
    }

    /// 右侧存根内容（不含打孔线，撕票动画拆开后独立渲染）
    var stubContent: some View {
        stub
            .frame(width: stubWidth)
            .frame(maxHeight: .infinity)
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
            let place = record.placeLine
            if !place.isEmpty {
                Text(place)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            tagsAndPrice.padding(.top, 10)
        }
    }

    private var dateLabel: some View {
        Text(verbatim: record.date.replacingOccurrences(of: "?", with: "？"))
            .font(Typeface.mono(11))
            .foregroundStyle(Palette.muted)
            .fixedSize()
    }

    private var tagsAndPrice: some View {
        // 所有候选宽度和旁白共用同一份制式、影厅解析结果。
        let film = record.formatTag
        let hall = record.hallTag
        let price = record.price.map { formatPrice($0, currency: record.currency) }
        func row(
            parts: [FormatTags.Part] = [.film, .sound, .hall],
            single: Bool = false, brief: Bool = false, compressible: Bool = false
        ) -> some View {
            HStack(spacing: 6) {
                FormatTags(film: film, hall: hall, date: record.date, look: .tinted, fontSize: 11,
                           parts: parts, single: single, brief: brief, compressible: compressible, compactIMAX: true)
                Spacer(minLength: 4)
                if let price {
                    Text(verbatim: price)
                        .font(Typeface.mono(12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .fixedSize()
                }
            }
        }

        // 放不下时先省声音和影厅型号，再只留第一个标签，最后才截断。
        return ViewThatFits(in: .horizontal) {
            row()
            row(parts: [.film, .hall])
            row(parts: [.film, .hall], brief: true)
            row(single: true)
            row(single: true, brief: true)
            row(single: true, brief: true, compressible: true)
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
