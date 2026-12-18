import SwiftUI
import MovieTrackerCore

/// 点顶栏搜索按钮进入的搜索页：使用系统原生 `.searchable`，默认不占用首页空间
struct SearchView: View {
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @State private var query = ""
    @State private var searchActive = false
    @State private var didAutoFocus = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if trimmed.isEmpty {
                suggestions
            } else {
                SearchResultsView(query: trimmed, zoom: zoom)
            }
        }
        .background(Palette.background)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            isPresented: $searchActive,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "片名、影院、城市、制式、备注"
        )
        .onAppear {
            guard !didAutoFocus, trimmed.isEmpty else { return }
            didAutoFocus = true
            DispatchQueue.main.async {
                searchActive = true
            }
        }
    }

    /// 还没输入时列出常用城市与制式，点一下直接搜
    private var suggestions: some View {
        let library = store.library
        let regions = Array(library.regions.prefix(8))
        let formats = Array(rankedValues(library.records.map { $0.special ?? "" } + library.records.map(\.format)).prefix(8))
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !regions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("城市").eyebrow()
                        FlowLayout(spacing: 8) {
                            ForEach(regions, id: \.self) { city in
                                suggestionChip(city)
                            }
                        }
                    }
                }
                if !formats.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("制式与特效厅").eyebrow()
                        FlowLayout(spacing: 8) {
                            ForEach(formats, id: \.self) { fmt in
                                suggestionChip(fmt)
                            }
                        }
                    }
                }
                Text("支持空格分隔多个词同时搜索，例如「深圳 IMAX」")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func suggestionChip(_ text: String) -> some View {
        Button {
            query = text
            searchActive = false
        } label: {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// 搜索结果：片名、影院、城市、影厅、座位、制式、特效厅、备注、日期都能搜，
/// 空格隔开的几个词要同时命中（比如「深圳 IMAX」）。点进详情后左右滑动只在结果里切换
struct SearchResultsView: View {
    let query: String
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store

    var body: some View {
        let library = store.library
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let records = library.records.filter { r in
            let fields = Self.fields(r, library: library)
            return tokens.allSatisfy { token in fields.contains { $0.localizedStandardContains(token) } }
        }
        let cinemas = library.cinemaSummaries().filter { c in
            !c.isUnknown && tokens.allSatisfy { c.name.localizedStandardContains($0) || c.region.localizedStandardContains($0) }
        }
        let ids = records.map(\.id)

        List {
            if !cinemas.isEmpty {
                Section {
                    ForEach(cinemas.prefix(6)) { cinema in
                        NavigationLink(value: ToolRoute.cinema(cinema.name)) {
                            CinemaResultRow(cinema: cinema)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Text("影院").eyebrow()
                }
            }
            if !records.isEmpty {
                Section {
                    ForEach(records) { record in
                        let source = "search-\(record.id)"
                        NavigationLink(value: DetailRoute(recordID: record.id, sourceID: source, scope: .list(ids))) {
                            RecordResultRow(record: record, match: library.poster(for: record), zoom: zoom, sourceID: source)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Text("\(records.count) 场").eyebrow()
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.background)
        .overlay {
            if records.isEmpty && cinemas.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    /// 一条记录里能搜的字段；TMDB 上的片名也算（比如记的是简称）
    private static func fields(_ r: MovieRecord, library: Library) -> [String] {
        [r.title, r.cinema, r.region, r.hall, r.seat, r.format, r.special ?? "", r.note ?? "", r.date,
         library.poster(for: r)?.title ?? ""]
    }
}

private struct RecordResultRow: View {
    let record: MovieRecord
    let match: PosterMatch?
    let zoom: Namespace.ID
    let sourceID: String

    var body: some View {
        HStack(spacing: 14) {
            PosterArt(path: match?.poster, title: record.title)
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.5)
                }
                .zoomSource(sourceID, in: zoom)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(record.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if record.isUpcoming {
                        Text("待看")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Palette.amber, in: Capsule())
                            .foregroundStyle(.black.opacity(0.85))
                    }
                }
                Text(verbatim: RecordDate.full(record.date))
                    .font(Typeface.mono(12))
                    .foregroundStyle(Palette.muted)
                if !place.isEmpty {
                    Text(verbatim: place)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var place: String {
        [record.cinema, record.hall, record.format].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct CinemaResultRow: View {
    let cinema: CinemaSummary

    var body: some View {
        HStack(spacing: 14) {
            ChainBadge(chain: cinema.chain, size: 40, date: cinema.lastDate)
            VStack(alignment: .leading, spacing: 4) {
                Text(cinema.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(verbatim: "\(cinema.region.isEmpty ? "城市未填" : cinema.region) · 去过 \(cinema.visits) 次")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 2)
    }
}
