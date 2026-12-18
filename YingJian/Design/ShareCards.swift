import SwiftUI
import UIKit
import MovieTrackerCore

enum ShareCardStyle: String, CaseIterable, Identifiable {
    case dark = "深色"
    case paper = "纸质"
    var id: String { rawValue }

    var palette: ShareCardPalette {
        switch self {
        case .dark:
            ShareCardPalette(
                canvas: Color(hex: 0x0D0C0B),
                surface: Color(hex: 0x1A1816),
                surfaceAlt: Color(hex: 0x24211E),
                ink: Color(hex: 0xF4F1EA),
                muted: Color(hex: 0xA8A29E),
                accent: Color(hex: 0xF59E0B),
                hairline: Color.white.opacity(0.10),
                cellEmpty: Color.white.opacity(0.08),
                positive: Color(hex: 0x4ADE80),
                negative: Color(hex: 0xFB7185),
                isDark: true
            )
        case .paper:
            ShareCardPalette(
                canvas: Color(hex: 0xEAE3D7),
                surface: Color(hex: 0xFFFDF8),
                surfaceAlt: Color(hex: 0xF4EFE6),
                ink: Color(hex: 0x1C1917),
                muted: Color(hex: 0x78716C),
                accent: Color(hex: 0xB45309),
                hairline: Color(hex: 0x1C1917).opacity(0.10),
                cellEmpty: Color(hex: 0x1C1917).opacity(0.07),
                positive: Color(hex: 0x059669),
                negative: Color(hex: 0xE11D48),
                isDark: false
            )
        }
    }
}

enum TicketCardLayout: String, CaseIterable, Identifiable {
    case portrait = "竖版"
    case landscape = "横版"
    var id: String { rawValue }
}

struct ShareCardPalette {
    let canvas: Color
    let surface: Color
    let surfaceAlt: Color
    let ink: Color
    let muted: Color
    let accent: Color
    let hairline: Color
    let cellEmpty: Color
    let positive: Color
    let negative: Color
    let isDark: Bool

    func brandColor(_ hex: UInt32) -> Color {
        let color = UIColor(hex: hex)
        return Color(uiColor: isDark ? color : color.darkened(by: 0.34))
    }
}

// MARK: - 票根分享卡

struct TicketShareCardView: View {
    let record: MovieRecord
    let posterImage: UIImage?
    let ordinal: Int?
    let yearOrdinal: Int?
    let style: ShareCardStyle
    let layout: TicketCardLayout

    private var pal: ShareCardPalette { style.palette }
    private var ticketNo: Int { ticketNumber(for: record.id) }
    private var category: String { formatCategory(format: record.format, special: record.special) }
    private var catColor: Color { pal.brandColor(formatBrandColor(category)) }

    var body: some View {
        Group {
            switch layout {
            case .portrait: portraitBody
            case .landscape: landscapeBody
            }
        }
        .environment(\.colorScheme, style == .dark ? .dark : .light)
    }

    // MARK: 竖版 (400pt 宽, @3x -> 1200px)

    private var portraitBody: some View {
        let stubHeight: CGFloat = 92
        return ZStack {
            pal.canvas

            VStack(alignment: .leading, spacing: 0) {
                // 顶部海报舞台
                ZStack {
                    if let posterImage {
                        Image(uiImage: posterImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 364, height: 244)
                            .blur(radius: 24, opaque: true)
                            .overlay(pal.isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.28))
                            .clipped()
                    } else {
                        LinearGradient(
                            colors: [pal.surfaceAlt, pal.surface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: 364, height: 244)
                    }

                    VStack(spacing: 12) {
                        HStack {
                            Text(verbatim: "影见 · ADMIT ONE")
                                .font(.system(size: 10.5, weight: .semibold))
                                .tracking(2.2)
                                .foregroundStyle(posterImage != nil ? Color(hex: 0xF59E0B) : pal.accent)
                            Spacer()
                            Text(verbatim: String(format: "No.%08ld", ticketNo))
                                .font(Typeface.mono(10.5, weight: .medium))
                                .foregroundStyle(posterImage != nil ? Color.white.opacity(0.75) : pal.muted)
                        }

                        Group {
                            if let posterImage {
                                Image(uiImage: posterImage)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                TypographicPoster(title: record.title)
                            }
                        }
                        .frame(width: 124, height: 186)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 7)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .frame(height: 244)
                .clipped()

                // 信息主体
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(record.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(pal.ink)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            pill(category, color: catColor)
                            if let special = record.special, !special.isEmpty, special != category {
                                pill(special, color: pal.accent)
                            }
                        }
                    }

                    Rectangle().fill(pal.hairline).frame(height: 1)

                    VStack(alignment: .leading, spacing: 12) {
                        metaRow("日期", RecordDate.full(record.date), mono: true)
                        cinemaRow
                        HStack(alignment: .top, spacing: 14) {
                            metaRow("影厅", record.hall.isEmpty ? "—" : record.hall)
                            metaRow("座位", record.seat.isEmpty ? "—" : record.seat)
                        }
                        metaRow("票价", record.price != nil ? formatPrice(record.price, currency: record.currency) : "—", mono: true)
                        if let note = record.note, !note.isEmpty {
                            metaRow("备注", note)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 22)

                // 打孔虚线 + 票根副券
                ZStack(alignment: .top) {
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Barcode(seed: ticketNo)
                                .frame(width: 140, height: 32)
                                .foregroundStyle(pal.ink.opacity(0.85))
                            Text(verbatim: String(format: "NO.%08ld", ticketNo))
                                .font(Typeface.mono(10))
                                .tracking(1.6)
                                .foregroundStyle(pal.muted)
                        }
                        Spacer(minLength: 8)
                        if let ordinal {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text("第").font(.system(size: 11)).foregroundStyle(pal.muted)
                                    Text(verbatim: String(ordinal))
                                        .font(Typeface.numeral(34, weight: .regular))
                                        .foregroundStyle(pal.ink)
                                    Text("部").font(.system(size: 11)).foregroundStyle(pal.muted)
                                }
                                if let yearOrdinal, let year = RecordDate.parts(record.date)?.year {
                                    Text(verbatim: "\(year) 年第 \(yearOrdinal) 部")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(pal.muted)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .frame(height: stubHeight)

                    SharePerforation(color: pal.muted.opacity(0.45), horizontal: true)
                        .padding(.horizontal, 16)
                }
            }
            .frame(width: 364)
            .background(pal.surface)
            .clipShape(TicketShape(stubHeight: stubHeight, notchRadius: 11, cornerRadius: 20))
            .overlay(
                TicketShape(stubHeight: stubHeight, notchRadius: 11, cornerRadius: 20)
                    .stroke(pal.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(pal.isDark ? 0.35 : 0.10), radius: 18, y: 8)
            .padding(18)
        }
        .frame(width: 400)
    }

    // MARK: 横版 (600×315pt, @2x -> 1200×630px)

    private var landscapeBody: some View {
        ZStack {
            pal.canvas

            HStack(spacing: 0) {
                // 左侧海报副券
                Group {
                    if let posterImage {
                        Image(uiImage: posterImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        TypographicPoster(title: record.title)
                    }
                }
                .frame(width: 148, height: 222)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(pal.accent.opacity(0.35), lineWidth: 1.5)
                )
                .padding(.horizontal, 22)

                SharePerforation(color: pal.muted.opacity(0.45), horizontal: false)
                    .padding(.vertical, 16)

                // 右侧票面主区
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(verbatim: "影见 · CINEMA JOURNAL")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(2.2)
                            .foregroundStyle(pal.accent)
                        Spacer()
                        if let ordinal {
                            Text(verbatim: "第 \(ordinal) 部")
                                .font(Typeface.mono(10.5, weight: .semibold))
                                .foregroundStyle(pal.muted)
                        }
                    }

                    Text(record.title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(pal.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)

                    HStack(spacing: 6) {
                        pill(category, color: catColor)
                        if let special = record.special, !special.isEmpty, special != category {
                            pill(special, color: pal.accent)
                        }
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .leading, spacing: 6) {
                        compactRow("日期", RecordDate.full(record.date), mono: true)
                        compactRow("影院", record.cinema.isEmpty ? "—" : record.cinema)
                        compactRow("影厅", [record.hall, record.seat].filter { !$0.isEmpty }.joined(separator: " · "))
                        compactRow("票价", record.price != nil ? formatPrice(record.price, currency: record.currency) : "—", mono: true)
                    }

                    SharePerforation(color: pal.muted.opacity(0.40), horizontal: true)
                        .padding(.top, 2)

                    HStack(alignment: .center, spacing: 10) {
                        Barcode(seed: ticketNo)
                            .frame(width: 112, height: 22)
                            .foregroundStyle(pal.ink.opacity(0.85))
                        Text(verbatim: String(format: "NO.%08ld", ticketNo))
                            .font(Typeface.mono(9.5))
                            .foregroundStyle(pal.muted)
                        Spacer(minLength: 6)
                        if let note = record.note, !note.isEmpty {
                            Text(note)
                                .font(.system(size: 10.5))
                                .foregroundStyle(pal.accent)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            .frame(width: 564, height: 279)
            .background(pal.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(pal.hairline, lineWidth: 1)
            )
            .padding(18)
        }
        .frame(width: 600, height: 315)
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(color.opacity(pal.isDark ? 0.16 : 0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.75))
    }

    private func metaRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(pal.muted)
            Text(value)
                .font(mono ? Typeface.mono(14, weight: .medium) : .system(size: 14, weight: .medium))
                .foregroundStyle(pal.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cinemaRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("影院")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(pal.muted)
            HStack(spacing: 8) {
                if !isUnknownCinema(record.cinema) {
                    ChainBadge(chain: cinemaChain(record.cinema), size: 22, date: record.date)
                }
                Text(record.cinema.isEmpty ? "—" : record.cinema)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(pal.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !record.region.isEmpty {
                Text(record.region)
                    .font(.system(size: 11))
                    .foregroundStyle(pal.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compactRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(pal.muted)
                .frame(width: 28, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(mono ? Typeface.mono(12.5, weight: .medium) : .system(size: 12.5, weight: .medium))
                .foregroundStyle(pal.ink)
                .lineLimit(1)
        }
    }
}

// MARK: - 年度观影报告长图

struct AnnualReviewCardView: View {
    let year: Int
    let stats: MovieStats
    let posters: [(title: String, image: UIImage)]
    let style: ShareCardStyle
    var generatedDate: Date = .now

    private static let calendar = Calendar(identifier: .gregorian)
    private var pal: ShareCardPalette { style.palette }

    private var generatedDateString: String {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: generatedDate)
        return String(format: "%04ld.%02ld.%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    var body: some View {
        let stubHeight: CGFloat = 78
        let formats = Array(stats.formats.prefix(5))
        let cinemas = Array(stats.topCinemas.prefix(3))
        let rewatched = Array(stats.rewatched.prefix(5))

        ZStack {
            pal.canvas

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    kpiGrid
                    if let yoy = stats.yoy, yoy.previousCount > 0 || yoy.previousCNYSpend > 0 {
                        yoyBanner(yoy)
                    }
                    if !formats.isEmpty {
                        sectionDivider
                        formatsSection(formats)
                    }
                    sectionDivider
                    heatmapSection
                    if !cinemas.isEmpty || !rewatched.isEmpty {
                        sectionDivider
                        ranksSection(cinemas: cinemas, rewatched: rewatched)
                    }
                    if !posters.isEmpty {
                        sectionDivider
                        postersSection
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 22)
                .padding(.bottom, 24)

                // 底部票根条码
                ZStack(alignment: .top) {
                    HStack(alignment: .center, spacing: 12) {
                        Barcode(seed: year)
                            .frame(width: 118, height: 28)
                            .foregroundStyle(pal.ink.opacity(0.85))
                        Text(verbatim: "NO.\(year)")
                            .font(Typeface.mono(10.5, weight: .medium))
                            .foregroundStyle(pal.muted)
                        Spacer()
                        Text("影见 · 每一次影院之旅")
                            .font(.system(size: 10.5))
                            .foregroundStyle(pal.muted)
                    }
                    .padding(.horizontal, 22)
                    .frame(height: stubHeight)

                    SharePerforation(color: pal.muted.opacity(0.45), horizontal: true)
                        .padding(.horizontal, 16)
                }
            }
            .frame(width: 364)
            .background(pal.surface)
            .clipShape(TicketShape(stubHeight: stubHeight, notchRadius: 11, cornerRadius: 20))
            .overlay(
                TicketShape(stubHeight: stubHeight, notchRadius: 11, cornerRadius: 20)
                    .stroke(pal.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(pal.isDark ? 0.35 : 0.10), radius: 18, y: 8)
            .padding(18)
        }
        .frame(width: 400)
        .environment(\.colorScheme, style == .dark ? .dark : .light)
    }

    private var sectionDivider: some View {
        Rectangle().fill(pal.hairline).frame(height: 1)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "影见 · CINEMA JOURNAL")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(pal.accent)
                Spacer()
                Text(verbatim: "生成于 \(generatedDateString)")
                    .font(Typeface.mono(10))
                    .foregroundStyle(pal.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: String(year))
                    .font(Typeface.numeral(44, weight: .regular))
                    .foregroundStyle(pal.ink)
                Text("年度观影报告")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(pal.ink)
            }
        }
    }

    private var kpiGrid: some View {
        let primarySpend = stats.spending.first
        let extraCurrencies = stats.spending.dropFirst()
        let spendValue = primarySpend.map { formatPrice($0.total, currency: $0.currency) } ?? "—"
        let spendFootnote: String? = extraCurrencies.isEmpty
            ? nil
            : "另有 " + extraCurrencies.map { formatPrice($0.total, currency: $0.currency) }.joined(separator: " · ")

        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            kpiTile(label: "观影场次", value: String(stats.totalScreenings), accent: true)
            kpiTile(label: "不同影片", value: String(stats.uniqueFilms))
            kpiTile(label: "打卡影院", value: String(stats.uniqueCinemas))
            kpiTile(label: "累计花费", value: spendValue, footnote: spendFootnote)
        }
    }

    private func kpiTile(label: String, value: String, footnote: String? = nil, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(Typeface.numeral(value.count > 7 ? 20 : 26, weight: .regular))
                .foregroundStyle(accent ? pal.accent : pal.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(pal.muted)
            if let footnote {
                Text(footnote)
                    .font(.system(size: 9.5))
                    .foregroundStyle(pal.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(pal.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func yoyBanner(_ yoy: MovieStats.YearOverYear) -> some View {
        let diff = yoy.countDelta
        let up = diff > 0
        let pct = yoy.countPercent.map { "（\(up ? "+" : "")\($0)%）" } ?? ""
        return HStack(spacing: 6) {
            Text(verbatim: "较 \(yoy.previousYear) 年同期（1–\(yoy.maxMonth)月）")
                .font(.system(size: 11.5))
                .foregroundStyle(pal.muted)
            Text(verbatim: "\(yoy.count) vs \(yoy.previousCount) 场")
                .font(Typeface.mono(11.5, weight: .semibold))
                .foregroundStyle(pal.ink)
            if diff != 0 {
                Text(verbatim: "\(up ? "↑" : "↓")\(abs(diff))\(pct)")
                    .font(Typeface.mono(11.5, weight: .semibold))
                    .foregroundStyle(up ? pal.positive : pal.negative)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(pal.surfaceAlt, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func formatsSection(_ formats: [MovieStats.FormatSlice]) -> some View {
        let maxCount = max(1, formats.map(\.count).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("制式偏好")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(pal.ink)
            VStack(spacing: 8) {
                ForEach(formats) { slice in
                    HStack(spacing: 8) {
                        Text(slice.category)
                            .font(.system(size: 11.5))
                            .foregroundStyle(pal.muted)
                            .frame(width: 82, alignment: .trailing)
                            .lineLimit(1)

                        GeometryReader { geo in
                            let w = max(6, geo.size.width * CGFloat(slice.count) / CGFloat(maxCount))
                            ZStack(alignment: .leading) {
                                Capsule().fill(pal.hairline)
                                Capsule()
                                    .fill(pal.brandColor(slice.colorHex))
                                    .frame(width: w)
                            }
                        }
                        .frame(height: 8)

                        Text(verbatim: "\(slice.count)")
                            .font(Typeface.mono(11.5, weight: .semibold))
                            .foregroundStyle(pal.ink)
                            .frame(width: 24, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var heatmapSection: some View {
        let cellSize: CGFloat = 7.2
        let cellGap: CGFloat = 2.0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("观影日历")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(pal.ink)
                Spacer()
                if stats.activeDays > 0 {
                    Text(verbatim: "共观影 \(stats.activeDays) 天")
                        .font(.system(size: 11))
                        .foregroundStyle(pal.muted)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(1...12, id: \.self) { month in
                    let dim = daysInMonth(year: year, month: month)
                    HStack(spacing: 6) {
                        Text(verbatim: "\(month)月")
                            .font(Typeface.mono(9.5))
                            .foregroundStyle(pal.muted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(width: 28, alignment: .trailing)

                        HStack(spacing: cellGap) {
                            ForEach(1...31, id: \.self) { day in
                                if day <= dim {
                                    let c = stats.dayCounts[.init(month: month, day: day)] ?? 0
                                    RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                        .fill(heatColor(c))
                                        .frame(width: cellSize, height: cellSize)
                                } else {
                                    Color.clear
                                        .frame(width: cellSize, height: cellSize)
                                }
                            }
                        }
                    }
                }
            }

            HStack(spacing: 3) {
                Spacer()
                Text("少")
                ForEach([0, 1, 2, 3], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                        .fill(heatColor(level))
                        .frame(width: cellSize, height: cellSize)
                }
                Text("多")
            }
            .font(.system(size: 9.5))
            .foregroundStyle(pal.muted)
        }
    }

    private func ranksSection(
        cinemas: [MovieStats.CinemaRank],
        rewatched: [MovieStats.RewatchRank]
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !cinemas.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("常去影院")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(pal.ink)
                    VStack(spacing: 8) {
                        ForEach(cinemas) { cinema in
                            HStack(spacing: 8) {
                                ChainBadge(chain: cinema.chain, size: 22, date: cinema.latestDate)
                                Text(cinema.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(verbatim: "\(cinema.count) 场")
                                    .font(Typeface.mono(11.5, weight: .semibold))
                                    .foregroundStyle(pal.accent)
                            }
                        }
                    }
                }
            }

            if !rewatched.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("二刷影片")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(pal.ink)
                    VStack(spacing: 7) {
                        ForEach(rewatched) { item in
                            HStack(spacing: 8) {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(pal.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(verbatim: "×\(item.count)")
                                    .font(Typeface.mono(11.5, weight: .semibold))
                                    .foregroundStyle(pal.accent)
                            }
                        }
                    }
                }
            }
        }
    }

    private var postersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("这一年看过的")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(pal.ink)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                spacing: 8
            ) {
                ForEach(Array(posters.enumerated()), id: \.offset) { _, item in
                    Image(uiImage: item.image)
                        .resizable()
                        .scaledToFill()
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(pal.hairline, lineWidth: 0.75)
                        )
                }
            }
        }
    }

    private func daysInMonth(year: Int, month: Int) -> Int {
        guard let date = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = Self.calendar.range(of: .day, in: .month, for: date) else {
            return 30
        }
        return range.count
    }

    private func heatColor(_ count: Int) -> Color {
        switch count {
        case ...0: pal.cellEmpty
        case 1: pal.accent.opacity(0.42)
        case 2: pal.accent.opacity(0.72)
        default: pal.accent
        }
    }
}

private struct SharePerforation: View {
    let color: Color
    let horizontal: Bool

    var body: some View {
        GeometryReader { geo in
            Path { p in
                if horizontal {
                    p.move(to: CGPoint(x: 0, y: 0.5))
                    p.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
                } else {
                    p.move(to: CGPoint(x: 0.5, y: 0))
                    p.addLine(to: CGPoint(x: 0.5, y: geo.size.height))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
        }
        .frame(width: horizontal ? nil : 1, height: horizontal ? 1 : nil)
    }
}

// MARK: - 离线渲染器

@MainActor
enum ShareCardRenderer {
    static func renderTicket(
        record: MovieRecord,
        library: Library,
        style: ShareCardStyle,
        layout: TicketCardLayout
    ) async -> UIImage? {
        let posterPath = library.poster(for: record)?.poster
        let posterImage = await loadPoster(path: posterPath, preferredSizes: ["w500", "w342"])
        let view = TicketShareCardView(
            record: record,
            posterImage: posterImage,
            ordinal: library.ordinal(of: record.id),
            yearOrdinal: library.yearOrdinal(of: record.id),
            style: style,
            layout: layout
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = layout == .portrait ? 3.0 : 2.0
        renderer.isOpaque = true
        return renderer.uiImage
    }

    static func renderAnnualReview(
        records: [MovieRecord],
        year: Int,
        library: Library,
        style: ShareCardStyle
    ) async -> UIImage? {
        let stats = MovieStats(records: records, year: year)
        let yearRecords = records
            .filter { MovieStats.viewingYear(of: $0) == year }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.title < $1.title }

        var candidateFilms: [(index: Int, title: String, path: String)] = []
        var seenTitles: Set<String> = []
        for record in yearRecords {
            let trimmed = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenTitles.insert(trimmed).inserted else { continue }
            if let path = library.poster(for: record)?.poster {
                candidateFilms.append((candidateFilms.count, trimmed, path))
            }
            if candidateFilms.count >= 8 { break }
        }

        let loadedImages: [(index: Int, title: String, image: UIImage)] = await withTaskGroup(
            of: (Int, String, UIImage?).self
        ) { group in
            for item in candidateFilms {
                group.addTask {
                    let img = await loadPoster(path: item.path, preferredSizes: ["w342", "w154"])
                    return (item.index, item.title, img)
                }
            }
            var collected: [(Int, String, UIImage)] = []
            for await (idx, title, img) in group {
                if let img { collected.append((idx, title, img)) }
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        let view = AnnualReviewCardView(
            year: year,
            stats: stats,
            posters: loadedImages.map { ($0.title, $0.image) },
            style: style
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private static func loadPoster(path: String?, preferredSizes: [String]) async -> UIImage? {
        guard let path else { return nil }
        for size in preferredSizes {
            if let url = PosterLoader.url(path, size: size),
               let img = await PosterLoader.shared.load(url) {
                return img
            }
        }
        return nil
    }
}
