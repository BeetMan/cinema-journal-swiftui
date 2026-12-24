import SwiftUI
import MovieTrackerCore

/// 点顶栏搜索按钮进入的搜索与多维筛选页：使用系统原生 `.searchable` + 结构化筛选条，默认不占用首页空间
struct SearchView: View {
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        layout = layout == .wall ? .tickets : .wall
                    }
                } label: {
                    Image(systemName: layout == .wall ? HomeLayout.tickets.icon : HomeLayout.wall.icon)
                        .foregroundStyle(Palette.ink)
                }
                .accessibilityLabel(layout == .wall ? "切换为票根卡片" : "切换为海报墙")
            }
        }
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
        .highRefreshWhileScrolling()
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
        .highRefreshWhileScrolling()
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

/// 搜索与筛选结果：与首页共用海报墙 / 票根卡片布局，点进详情后左右滑动只在结果里切换
struct SearchResultsView: View {
    let filter: RecordFilter
    let photoIDs: Set<String>
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    @State private var contentWidth: CGFloat = 0

    private var wide: Bool { sizeClass == .regular }

    private var spacing: CGFloat {
        switch layout {
        case .wall: wide ? 18 : 14
        case .tickets: 18
        }
    }

    private var rowSpacing: CGFloat { layout == .wall ? 22 : 18 }
    private var ticketHeight: CGFloat { wide ? 196 : 180 }

    private var columns: Int {
        let measured = switch layout {
        case .wall: HomeFeed.columns(width: contentWidth, minimum: wide ? 150 : 104, spacing: spacing)
        case .tickets: wide ? HomeFeed.columns(width: contentWidth, minimum: 380, spacing: spacing) : 1
        }
        if measured > 0 { return measured }
        return layout == .tickets ? (wide ? 2 : 1) : (wide ? 5 : 3)
    }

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
        let cols = max(columns, 1)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !cinemas.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("影院").eyebrow()
                            .padding(.horizontal, wide ? 24 : 20)
                        VStack(spacing: 0) {
                            ForEach(Array(cinemas.prefix(6).enumerated()), id: \.element.id) { index, cinema in
                                NavigationLink(value: ToolRoute.cinema(cinema.name)) {
                                    CinemaResultRow(cinema: cinema)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if index < min(cinemas.count, 6) - 1 {
                                    Divider().overlay(Palette.hairline).padding(.leading, 68)
                                }
                            }
                        }
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Palette.hairline, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 16)
                    }
                    .padding(.top, 16)
                }

                if !records.isEmpty {
                    Text("\(records.count) 场").eyebrow()
                        .padding(.horizontal, wide ? 24 : 20)
                        .padding(.top, cinemas.isEmpty ? 16 : 24)
                        .padding(.bottom, 12)

                    if layout == .tickets, cols == 1 {
                        ForEach(records) { record in
                            resultCell(record, library: library, ids: ids)
                                .frame(height: ticketHeight)
                                .padding(.horizontal, 16)
                                .padding(.top, record.id == ids.first ? 0 : rowSpacing)
                        }
                    } else {
                        // 只在懒加载排到这一行时取切片，输入关键词时不用复制整份结果。
                        let rowCount = (records.count + cols - 1) / cols
                        ForEach(0..<rowCount, id: \.self) { rowIndex in
                            let start = rowIndex * cols
                            let rowRecords = records[start..<min(start + cols, records.count)]
                            HStack(alignment: .top, spacing: spacing) {
                                ForEach(rowRecords) { record in
                                    resultCell(record, library: library, ids: ids)
                                        .frame(maxWidth: .infinity, alignment: .topLeading)
                                }
                                ForEach(rowRecords.count..<cols, id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, rowIndex == 0 ? 0 : rowSpacing)
                        }
                    }
                }
            }
            .padding(.bottom, 32)
        }
        .highRefreshWhileScrolling()
        .onGeometryChange(for: CGFloat.self) { $0.size.width - 32 } action: { contentWidth = $0 }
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

    @ViewBuilder
    private func resultCell(_ record: MovieRecord, library: Library, ids: [String]) -> some View {
        let source = "search-\(record.id)"
        let match = library.poster(for: record)
        let route = DetailRoute(recordID: record.id, sourceID: source, scope: .list(ids))
        switch layout {
        case .wall:
            NavigationLink(value: route) {
                PosterTile(record: record, match: match, zoom: zoom, sourceID: source)
            }
            .buttonStyle(.plain)
        case .tickets:
            NavigationLink(value: route) {
                TicketCard(record: record, match: match, ordinal: library.ordinal(of: record.id), height: ticketHeight)
            }
            .buttonStyle(.plain)
            .zoomSource(source, in: zoom)
        }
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}
