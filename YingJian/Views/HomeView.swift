import SwiftUI
import MovieTrackerCore

/// 首页：刊头 + 最近一场 + 按年份分组的海报墙
struct HomeView: View {
    @Environment(MovieStore.self) private var store
    let zoom: Namespace.ID

    @State private var pendingDelete: MovieRecord?

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 14, alignment: .top)]

    var body: some View {
        let library = store.library
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Masthead(library: library)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)

                if let featured = library.featured {
                    let source = "featured-\(featured.id)"
                    NavigationLink(value: DetailRoute(recordID: featured.id, sourceID: source)) {
                        FeaturedCard(record: featured, match: library.poster(for: featured))
                    }
                    .buttonStyle(.plain)
                    .zoomSource(source, in: zoom)
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                }

                ForEach(library.sections) { section in
                    YearHeader(section: section)
                        .padding(.horizontal, 20)
                        .padding(.top, 36)
                        .padding(.bottom, 16)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(section.records) { record in
                            tile(record, match: library.poster(for: record))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 40)
        }
        .background(Palette.background)
        .confirmationDialog(
            "删除这条记录？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { record in
            Button("删除", role: .destructive) { store.delete(id: record.id) }
        } message: { record in
            Text("「\(record.title)」会从所有同步的设备上删除")
        }
    }

    private func tile(_ record: MovieRecord, match: PosterMatch?) -> some View {
        let source = "wall-\(record.id)"
        return NavigationLink(value: DetailRoute(recordID: record.id, sourceID: source)) {
            PosterTile(record: record, match: match, zoom: zoom, sourceID: source)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = record }
        }
    }
}

// MARK: - 刊头

private struct Masthead: View {
    let library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 12) {
                Text("影见")
                    .font(.system(size: 38, weight: .heavy))
                    .foregroundStyle(Palette.ink)
                Rectangle()
                    .fill(Palette.accent)
                    .frame(width: 1.5, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "CINEMA")
                    Text(verbatim: "JOURNAL")
                }
                .font(.system(size: 10, weight: .bold))
                .tracking(3)
                .foregroundStyle(Palette.accent)
            }

            HStack(spacing: 0) {
                stat(library.records.count, "部电影")
                stat(library.cinemaCount, "家影院")
                stat(library.regionCount, "座城市")
            }
        }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: String(value))
                .font(Typeface.numeral(30, weight: .regular))
                .foregroundStyle(Palette.ink)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 最近一场

private struct FeaturedCard: View {
    let record: MovieRecord
    let match: PosterMatch?

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            PosterArt(path: match?.poster, title: record.title)
                .frame(width: 92, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 7) {
                Text(label).eyebrow(Palette.amber)
                Text(record.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                if !record.formatTags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(record.formatTags, id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .foregroundStyle(.white.opacity(0.9))
                                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 196, alignment: .bottomLeading)
        .background {
            PosterArt(path: match?.poster, title: record.title)
                .scaleEffect(1.6)
                .blur(radius: 30, opaque: true)
                .overlay(
                    LinearGradient(
                        colors: [.black.opacity(0.2), .black.opacity(0.78)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
    }

    private var label: String {
        guard let days = record.daysFromToday else { return "最近一场" }
        if days > 0 { return "下一场 · \(RecordDate.relative(days: days))" }
        if days == 0 { return "今天" }
        return "最近一场 · \(RecordDate.relative(days: days))"
    }

    private var subtitle: String {
        [RecordDate.monthDay(record.date), record.cinema].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - 年份

private struct YearHeader: View {
    let section: YearSection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                Text(verbatim: String(section.year))
                    .font(Typeface.numeral(46))
                    .foregroundStyle(Palette.ink)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: "\(section.records.count) 部")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    if section.spend > 0 {
                        Text(verbatim: spend)
                            .font(Typeface.mono(11))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
        }
    }

    private var spend: String {
        (section.hasForeignCurrency ? "约 ¥" : "¥") + Int(section.spend.rounded()).formatted()
    }
}

// MARK: - 海报格

private struct PosterTile: View {
    let record: MovieRecord
    let match: PosterMatch?
    let zoom: Namespace.ID
    let sourceID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { PosterArt(path: match?.poster, title: record.title) }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.5)
                }
                // 放右上角：文字海报的片名从左上角开始排
                .overlay(alignment: .topTrailing) {
                    if record.isUpcoming {
                        Text("待看")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Palette.amber, in: Capsule())
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(6)
                    }
                }
                .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                .zoomSource(sourceID, in: zoom)

            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(verbatim: RecordDate.short(record.date))
                        .font(Typeface.mono(11))
                    if !record.shortFormat.isEmpty {
                        Circle()
                            .fill(record.brandColor)
                            .frame(width: 5, height: 5)
                        Text(record.shortFormat)
                            .font(.system(size: 11))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
