import SwiftUI
import MovieTrackerCore

/// 一家影院：概况、常看的制式和影厅、在这里看过的片；右上角可以改名、并入别的影院、设置城市
struct CinemaDetailView: View {
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// 改名、合并后跟着换成新名字
    @State private var name: String
    @State private var sheet: Sheet?
    @State private var locationSite: CinemaSite?

    private enum Sheet: String, Identifiable {
        case rename, merge, region
        var id: String { rawValue }
    }

    init(name: String, zoom: Namespace.ID) {
        _name = State(initialValue: name)
        self.zoom = zoom
    }

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        let library = store.library
        let records = library.records(atCinema: name)
        Group {
            if let summary = library.cinemaSummaries().first(where: { $0.name == name }), !records.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        header(summary)
                        if !summary.region.isEmpty && !summary.isUnknown {
                            let site = CinemaSite(city: summary.region, name: name, visits: summary.visits)
                            Button {
                                locationSite = site
                            } label: {
                                Label("查看或校正影院位置", systemImage: "map")
                            }
                        }
                        stats(summary, records: records)
                        tags(records)
                        films(records, library: library)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
                }
                .highRefreshWhileScrolling()
            } else {
                ContentUnavailableView("这家影院已经没有记录", systemImage: "popcorn", description: Text("可能已经改名或并入了别的影院"))
            }
        }
        .background(Palette.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("改名", systemImage: "pencil") { sheet = .rename }
                    Button("并入其他影院", systemImage: "arrow.triangle.merge") { sheet = .merge }
                    Button("设置城市", systemImage: "mappin.and.ellipse") { sheet = .region }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Palette.ink)
                }
                .accessibilityLabel("整理这家影院")
                .disabled(records.isEmpty)
            }
        }
        .sheet(item: $locationSite) { site in
            CinemaLocationSheet(site: site, center: nil)
                .environment(store)
                .task { await store.cinemaLocator.locate([site], center: nil, store: store) }
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .rename: CinemaRenameSheet(name: name) { name = $0 }
                case .merge: CinemaMergeSheet(name: name) { name = $0 }
                case .region: CinemaRegionSheet(name: name)
                }
            }
            .environment(store)
        }
    }

    // MARK: - 头部

    private func header(_ c: CinemaSummary) -> some View {
        HStack(alignment: .center, spacing: 16) {
            ChainBadge(chain: c.chain, size: 60, date: c.lastDate)
            VStack(alignment: .leading, spacing: 8) {
                Text(c.displayName)
                    .font(.system(size: wide ? 30 : 24, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if !c.chain.isEmpty { tag(c.chain, color: chainColor(c.chain)) }
                    tag(c.region.isEmpty ? "没填城市" : c.region, color: Palette.muted)
                }
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .overlay(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1))
    }

    private func stats(_ c: CinemaSummary, records: [MovieRecord]) -> some View {
        let foreign = records.contains { $0.price != nil && $0.currency != "CNY" }
        let spend = c.spend > 0 ? (foreign ? "约 ¥" : "¥") + Int(c.spend.rounded()).formatted() : "—"
        return HStack(spacing: 0) {
            stat(String(c.visits), "场")
            divider
            stat(displayDate(c.firstDate), "第一次来")
            divider
            stat(displayDate(c.lastDate), "最近一次")
            divider
            stat(spend, "花费")
        }
        .padding(.vertical, 16)
        .card()
    }

    private var divider: some View {
        Rectangle().fill(Palette.hairline).frame(width: 1, height: 34)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: value)
                .font(value.count > 6 ? Typeface.mono(13, weight: .medium) : Typeface.numeral(24, weight: .regular))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func displayDate(_ date: String) -> String {
        date.replacingOccurrences(of: "?", with: "？")
    }

    // MARK: - 特效厅、制式、影厅

    /// 特效厅（在什么厅看的）和制式（拷贝的版本）分开数：特效厅也会放普通拷贝
    @ViewBuilder
    private func tags(_ records: [MovieRecord]) -> some View {
        let specials = counted(records.map { ($0.special ?? "").trimmingCharacters(in: .whitespaces) })
        let formats = counted(records.map { $0.format.trimmingCharacters(in: .whitespaces) })
        let halls = counted(records.map(\.hall))
        if !specials.isEmpty || !formats.isEmpty || !halls.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if !specials.isEmpty {
                    Text("特效厅").eyebrow()
                    FlowLayout(spacing: 8) {
                        ForEach(specials, id: \.value) { item in
                            let hall = specialHall(item.value)
                            brandCountTag(brand: hall?.brand, text: hall?.caption ?? item.value, sound: [],
                                          color: hall?.colorHex ?? 0, count: item.count, spoken: "特效厅 \(item.value)")
                        }
                    }
                }
                if !formats.isEmpty {
                    Text("制式").eyebrow().padding(.top, specials.isEmpty ? 0 : 6)
                    FlowLayout(spacing: 8) {
                        ForEach(formats, id: \.value) { item in
                            let film = filmFormat(item.value)
                            brandCountTag(brand: film.brand, text: film.caption, sound: film.sound,
                                          color: film.colorHex, count: item.count, spoken: "制式 \(item.value)")
                        }
                    }
                }
                if !halls.isEmpty {
                    Text("影厅").eyebrow().padding(.top, 6)
                    FlowLayout(spacing: 8) {
                        ForEach(halls, id: \.value) { item in
                            countTag(item.value, item.count, color: Palette.muted)
                        }
                    }
                }
            }
        }
    }

    private func counted(_ values: [String]) -> [(value: String, count: Int)] {
        var counts: [String: Int] = [:]
        for v in values where !v.isEmpty { counts[v, default: 0] += 1 }
        return rankedValues(values).map { ($0, counts[$0] ?? 0) }
    }

    /// 有品牌的画 Logo（品牌色）加小字，没品牌的照旧是色点加字
    @ViewBuilder
    private func brandCountTag(
        brand: FormatBrand?, text: String, sound: [FormatBrand], color: UInt32, count: Int, spoken: String
    ) -> some View {
        if brand == nil && sound.isEmpty {
            countTag(text, count, color: brandTint(color))
        } else {
            HStack(spacing: 6) {
                BrandLabel(brand: brand, text: text, fontSize: 12.5)
                    .foregroundStyle(brandTint(color))
                ForEach(sound, id: \.self) { brand in
                    FormatLogo(brand: brand, height: 10).foregroundStyle(brandTint(brand.colorHex))
                }
                Text(verbatim: "×\(count)")
                    .font(Typeface.mono(11))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 30)
            .card(radius: 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spoken)，\(count) 场")
        }
    }

    private func countTag(_ text: String, _ count: Int, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
            Text(verbatim: "×\(count)")
                .font(Typeface.mono(11))
                .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .card(radius: 14)
    }

    // MARK: - 看过的片

    private func films(_ records: [MovieRecord], library: Library) -> some View {
        let years = Dictionary(grouping: records, by: Library.viewingYear)
        let columns = [GridItem(.adaptive(minimum: wide ? 132 : 100, maximum: wide ? 180 : 150), spacing: 14, alignment: .top)]
        return VStack(alignment: .leading, spacing: 18) {
            Text("在这里看过的电影").eyebrow()
            ForEach(years.keys.sorted(by: >), id: \.self) { year in
                let rs = years[year]!
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .lastTextBaseline, spacing: 10) {
                        Text(verbatim: String(year))
                            .font(Typeface.numeral(28))
                            .foregroundStyle(Palette.ink)
                        Text("\(rs.count) 场")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(rs) { record in
                            let source = "cinema-\(record.id)"
                            NavigationLink(value: DetailRoute(recordID: record.id, sourceID: source, scope: .cinema(name))) {
                                PosterTile(record: record, match: library.poster(for: record), zoom: zoom, sourceID: source)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 改名

/// 一家影院改名；改成已有的名字就是合并
struct CinemaRenameSheet: View {
    let name: String
    let onDone: (String) -> Void

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool

    init(name: String, onDone: @escaping (String) -> Void) {
        self.name = name
        self.onDone = onDone
        _text = State(initialValue: isUnknownCinema(name) ? "" : name)
    }

    private var target: String { cleanedName(text) }

    var body: some View {
        let library = store.library
        let count = library.records(atCinema: name).count
        let existing = target == name ? 0 : library.records(atCinema: target).count
        NavigationStack {
            Form {
                Section {
                    TextField("影院名", text: $text, axis: .vertical)
                        .focused($focused)
                } footer: {
                    if existing > 0 {
                        Text("「\(target)」已经有 \(existing) 条记录，改名后两家会合成一家，共 \(count + existing) 场")
                    } else {
                        Text("会改动这家影院的 \(count) 条记录，并同步到其他设备")
                    }
                }
                .listRowBackground(Palette.surface)
            }
            .highRefreshWhileScrolling()
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle(isUnknownCinema(name) ? "填写影院" : "影院改名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing > 0 ? "合并" : "保存") {
                        store.renameCinemas([name], to: target)
                        onDone(target)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(target.isEmpty || target == name)
                }
            }
        }
        .tint(Palette.accent)
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}

// MARK: - 并入其他影院

/// 选一家影院，把这家的记录都改成它的名字
struct CinemaMergeSheet: View {
    let name: String
    let onDone: (String) -> Void

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var target: CinemaSummary?

    var body: some View {
        let all = store.library.cinemaSummaries()
        let me = all.first { $0.name == name }
        let others = all.filter { $0.name != name && !$0.isUnknown }
            .filter { query.isEmpty || comparableName($0.name).contains(comparableName(query)) }
        let nearby = others.filter { $0.region == me?.region }
        let rest = others.filter { $0.region != me?.region }
        NavigationStack {
            List {
                Section {
                    Text("选中的影院名会保留；「\(me?.displayName ?? name)」的 \(me?.visits ?? 0) 条记录会改成它的名字")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .listRowBackground(Color.clear)
                }
                if !nearby.isEmpty {
                    Section(me?.region.isEmpty == false ? "同在\(me!.region)" : "没填城市") { rows(nearby) }
                }
                if !rest.isEmpty {
                    Section("其他城市") { rows(rest) }
                }
            }
            .highRefreshWhileScrolling()
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索影院")
            .navigationTitle("并入其他影院")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .confirmationDialog(
                "并入「\(target?.name ?? "")」？",
                isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                titleVisibility: .visible,
                presenting: target
            ) { t in
                Button("合并") {
                    store.renameCinemas([name], to: t.name)
                    onDone(t.name)
                    dismiss()
                }
            } message: { t in
                Text("\(me?.visits ?? 0) 条记录的影院会改成「\(t.name)」，合并后共 \((me?.visits ?? 0) + t.visits) 场。会同步到其他设备")
            }
        }
        .tint(Palette.accent)
    }

    private func rows(_ list: [CinemaSummary]) -> some View {
        ForEach(list) { c in
            Button { target = c } label: {
                CinemaRow(cinema: c)
            }
            .buttonStyle(.plain)
            .listRowBackground(Palette.surface)
        }
    }
}

// MARK: - 城市

/// 一家影院所有记录的城市
struct CinemaRegionSheet: View {
    let name: String

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let library = store.library
        let records = library.records(atCinema: name)
        let mixed = Set(records.map(\.region)).count > 1
        NavigationStack {
            Form {
                Section {
                    TextField("城市", text: $text)
                } footer: {
                    Text(mixed
                         ? "这家影院的记录里填了不同的城市，保存后 \(records.count) 条记录都会改成这个"
                         : "会改动这家影院的 \(records.count) 条记录，并同步到其他设备")
                }
                .listRowBackground(Palette.surface)
                if !library.regions.isEmpty {
                    Section("常用") {
                        FlowLayout(spacing: 8) {
                            ForEach(library.regions, id: \.self) { region in
                                FilterChip(title: region, selected: text == region) { text = region }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Palette.surface)
                }
            }
            .highRefreshWhileScrolling()
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle("设置城市")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.setRegion(text, forCinema: name)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .tint(Palette.accent)
        .presentationDetents([.medium, .large])
        .onAppear { text = library.regionByCinema[name] ?? "" }
    }
}

// MARK: - 自动换行的标签排布

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
