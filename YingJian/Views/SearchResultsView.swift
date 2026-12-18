import SwiftUI
import MovieTrackerCore

/// 点顶栏搜索按钮进入的搜索与多维筛选页：使用系统原生 `.searchable` + 结构化筛选条，默认不占用首页空间
struct SearchView: View {
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @State private var filter = RecordFilter()
    @State private var searchActive = false
    @State private var didAutoFocus = false

    var body: some View {
        let library = store.library
        let photoIDs = store.ticketPhotoIDs()
        let availableYears = library.sections.map(\.year)
        let availableRegions = library.regions
        let availableFormats = rankedValues(library.records.map { formatCategory(format: $0.format, special: $0.special) })
        let availableCinemas = library.cinemas

        VStack(spacing: 0) {
            filterBar(
                years: availableYears,
                regions: availableRegions,
                formats: availableFormats,
                cinemas: availableCinemas,
                hasAnyPhotos: !photoIDs.isEmpty
            )
            Divider().overlay(Palette.hairline)

            if filter.isActive {
                SearchResultsView(filter: filter, photoIDs: photoIDs, zoom: zoom)
            } else {
                suggestions(regions: availableRegions, formats: availableFormats)
            }
        }
        .background(Palette.background)
        .navigationTitle("搜索与筛选")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $filter.query,
            isPresented: $searchActive,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "片名、影院、城市、制式、备注"
        )
        .onAppear {
            guard !didAutoFocus, !filter.isActive else { return }
            didAutoFocus = true
            DispatchQueue.main.async {
                searchActive = true
            }
        }
    }

    private func filterBar(
        years: [Int],
        regions: [String],
        formats: [String],
        cinemas: [String],
        hasAnyPhotos: Bool
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button {
                        filter.year = nil
                    } label: {
                        menuOption("全部年份", selected: filter.year == nil)
                    }
                    ForEach(years, id: \.self) { year in
                        Button {
                            filter.year = year
                        } label: {
                            menuOption("\(year) 年", selected: filter.year == year)
                        }
                    }
                } label: {
                    filterPill(filter.year.map { "\($0) 年" } ?? "年份", active: filter.year != nil)
                }

                if !regions.isEmpty {
                    Menu {
                        Button {
                            filter.region = nil
                        } label: {
                            menuOption("全部城市", selected: filter.region == nil)
                        }
                        ForEach(regions, id: \.self) { city in
                            Button {
                                filter.region = city
                            } label: {
                                menuOption(city, selected: filter.region == city)
                            }
                        }
                    } label: {
                        filterPill(filter.region ?? "地区", active: filter.region != nil)
                    }
                }

                if !formats.isEmpty {
                    Menu {
                        Button {
                            filter.formatCategory = nil
                        } label: {
                            menuOption("全部制式", selected: filter.formatCategory == nil)
                        }
                        ForEach(formats, id: \.self) { fmt in
                            Button {
                                filter.formatCategory = fmt
                            } label: {
                                menuOption(fmt, selected: filter.formatCategory == fmt)
                            }
                        }
                    } label: {
                        filterPill(filter.formatCategory ?? "制式", active: filter.formatCategory != nil)
                    }
                }

                if !cinemas.isEmpty {
                    Menu {
                        Button {
                            filter.cinema = nil
                        } label: {
                            menuOption("全部影院", selected: filter.cinema == nil)
                        }
                        ForEach(cinemas, id: \.self) { cinema in
                            Button {
                                filter.cinema = cinema
                            } label: {
                                menuOption(cinema, selected: filter.cinema == cinema)
                            }
                        }
                    } label: {
                        filterPill(filter.cinema.map(shortCinemaName) ?? "影院", active: filter.cinema != nil)
                    }
                }

                if hasAnyPhotos || filter.onlyWithPhoto {
                    Button {
                        filter.onlyWithPhoto.toggle()
                        searchActive = false
                    } label: {
                        filterPill("有原图", icon: "ticket", active: filter.onlyWithPhoto, showsChevron: false)
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    ForEach(RecordSort.allCases) { option in
                        Button {
                            filter.sort = option
                        } label: {
                            menuOption(option.label, selected: filter.sort == option)
                        }
                    }
                } label: {
                    filterPill(filter.sort == .dateDesc ? "排序" : filter.sort.label, icon: "arrow.up.arrow.down", active: filter.sort != .dateDesc)
                }

                if filter.hasActiveConstraints || filter.sort != .dateDesc {
                    Button {
                        filter.resetConstraints()
                    } label: {
                        Label("重置", systemImage: "xmark.circle.fill")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func menuOption(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func filterPill(
        _ title: String,
        icon: String? = nil,
        active: Bool,
        showsChevron: Bool = true
    ) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            Text(title)
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.7)
            }
        }
        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? Palette.accent : Palette.ink)
        .padding(.horizontal, 11)
        .padding(.vertical, 6.5)
        .background(active ? Palette.accent.opacity(0.14) : Palette.surface, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(active ? Palette.accent.opacity(0.45) : Palette.hairline, lineWidth: 1)
        )
        .contentShape(Capsule())
    }

    private func shortCinemaName(_ name: String) -> String {
        name.count > 8 ? String(name.prefix(7)) + "…" : name
    }

    /// 还没输入且未选筛选时列出常用城市与制式，点一下直接套用对应筛选条件
    private func suggestions(regions: [String], formats: [String]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !regions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("城市").eyebrow()
                        FlowLayout(spacing: 8) {
                            ForEach(regions.prefix(8), id: \.self) { city in
                                suggestionChip(city) {
                                    filter.region = city
                                    searchActive = false
                                }
                            }
                        }
                    }
                }
                if !formats.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("制式与特效厅").eyebrow()
                        FlowLayout(spacing: 8) {
                            ForEach(formats.prefix(8), id: \.self) { fmt in
                                suggestionChip(fmt) {
                                    filter.formatCategory = fmt
                                    searchActive = false
                                }
                            }
                        }
                    }
                }
                Text("支持空格分隔多个词同时搜索，并可叠加年份、地区、制式、影院筛选与排序")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func suggestionChip(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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

/// 搜索与筛选结果：支持空格分词与结构化条件组合，点进详情后左右滑动只在结果里切换
struct SearchResultsView: View {
    let filter: RecordFilter
    let photoIDs: Set<String>
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store

    var body: some View {
        let library = store.library
        let query = filter.trimmedQuery
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let records = filter.apply(
            to: library.records,
            posterTitle: { library.poster(for: $0)?.title },
            photoIDs: photoIDs
        )
        let cinemas: [CinemaSummary] = {
            guard !filter.hasActiveConstraints, !tokens.isEmpty else { return [] }
            return library.cinemaSummaries().filter { c in
                !c.isUnknown && tokens.allSatisfy { c.name.localizedStandardContains($0) || c.region.localizedStandardContains($0) }
            }
        }()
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
                            RecordResultRow(
                                record: record,
                                match: library.poster(for: record),
                                hasPhoto: photoIDs.contains(record.id),
                                zoom: zoom,
                                sourceID: source
                            )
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
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView(
                        "没有符合条件的记录",
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("换个筛选条件或点上方「重置」试试")
                    )
                }
            }
        }
    }
}

private struct RecordResultRow: View {
    let record: MovieRecord
    let match: PosterMatch?
    let hasPhoto: Bool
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
                    if hasPhoto {
                        Image(systemName: "ticket.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.accent.opacity(0.85))
                            .accessibilityLabel("已留档票根原图")
                    }
                }
                HStack(spacing: 8) {
                    Text(verbatim: RecordDate.full(record.date))
                        .font(Typeface.mono(12))
                        .foregroundStyle(Palette.muted)
                    if let price = record.price {
                        Text(verbatim: formatPrice(price, currency: record.currency))
                            .font(Typeface.mono(11.5))
                            .foregroundStyle(Palette.muted)
                    }
                }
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
