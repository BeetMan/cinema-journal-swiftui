import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Charts
import MovieTrackerCore

/// 观影统计：年度/月度趋势、多币种花费、制式分布、常去影院、二刷榜、同期对比与观影日历
struct StatsView: View {
    let zoom: Namespace.ID

    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var scrollTab: StatsTab? = .all
    @State private var trendMetric: TrendMetric = .count
    @State private var reviewShare: ReviewShareTarget?

    private struct ReviewShareTarget: Identifiable {
        let year: Int
        let availableYears: [Int]
        var id: Int { year }
    }

    enum StatsTab: Hashable {
        case all
        case year(Int)

        var year: Int? {
            switch self {
            case .all: nil
            case .year(let y): y
            }
        }
    }

    enum TrendMetric: String, CaseIterable, Identifiable {
        case count = "场次"
        case spend = "花费"
        var id: String { rawValue }
    }

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        let records = store.records
        let availableYears = Array(Set(records.map { MovieStats.viewingYear(of: $0) })).sorted(by: >)
        let tabs = [StatsTab.all] + availableYears.map { StatsTab.year($0) }
        let activeTab = tabs.contains(scrollTab ?? .all) ? (scrollTab ?? .all) : .all

        Group {
            if records.isEmpty {
                ContentUnavailableView {
                    Label("还没有观影数据", systemImage: "chart.bar")
                } description: {
                    Text("记下第一场电影后，这里会汇总你的场次、花费与偏好")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    yearSelector(tabs: tabs, activeTab: activeTab)
                    Rectangle()
                        .fill(Palette.hairline)
                        .frame(height: 1)

                    ScrollViewReader { pagerProxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 0) {
                                ForEach(tabs, id: \.self) { tab in
                                    StatsPageView(
                                        records: records,
                                        year: tab.year,
                                        wide: wide,
                                        zoom: zoom,
                                        trendMetric: $trendMetric
                                    )
                                    .id(tab)
                                    .containerRelativeFrame(.horizontal)
                                }
                            }
                            .scrollTargetLayout()
                            .background {
                                PagingPopBridge(isAtFirstPage: activeTab == .all)
                            }
                        }
                        .highRefreshWhileScrolling()
                        .scrollTargetBehavior(.paging)
                        .scrollIndicators(.hidden)
                        .scrollPosition(id: $scrollTab)
                        .modifier(KeepsStatsPageAligned(current: activeTab, proxy: pagerProxy))
                    }
                }
                .onChange(of: availableYears) { _, years in
                    if case .year(let current) = scrollTab, !years.contains(current) {
                        scrollTab = .all
                    }
                }
            }
        }
        .background(Palette.background)
        .navigationTitle("观影统计")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: activeTab)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let defaultYear = activeTab.year ?? availableYears.first {
                    Button {
                        reviewShare = ReviewShareTarget(year: defaultYear, availableYears: availableYears)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(Palette.ink)
                    }
                    .accessibilityLabel("年度报告")
                }
            }
        }
        .sheet(item: $reviewShare) { target in
            SharePreviewSheet(mode: .annualReview(year: target.year, availableYears: target.availableYears))
                .environment(store)
        }
    }

    // MARK: - 顶部年份栏

    private func yearSelector(tabs: [StatsTab], activeTab: StatsTab) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(tabs, id: \.self) { tab in
                        let title = tab.year.map { "\($0) 年" } ?? "全部年份"
                        FilterChip(title: title, selected: activeTab == tab) {
                            withAnimation(.snappy(duration: 0.28)) {
                                scrollTab = tab
                            }
                        }
                        .id(tab)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .highRefreshWhileScrolling()
            .scrollIndicators(.hidden)
            .onChange(of: activeTab) { _, newTab in
                withAnimation(.snappy(duration: 0.24)) {
                    proxy.scrollTo(newTab, anchor: .center)
                }
            }
        }
    }
}

private struct StatsPageView: View {
    let records: [MovieRecord]
    let year: Int?
    let wide: Bool
    let zoom: Namespace.ID
    @Binding var trendMetric: StatsView.TrendMetric

    @Environment(MovieStore.self) private var store

    @State private var selectedTrendX: Int? = nil
    @State private var selectedAllMonthX: Int? = nil
    @State private var selectedFormat: String? = nil
    @State private var selectedDay: MovieStats.DayKey? = nil

    var body: some View {
        let stats = MovieStats(records: records, year: year)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                overviewSection(stats: stats)
                    .padding(.horizontal, 16)

                if let yoy = stats.yoy, yoy.previousCount > 0 || yoy.previousCNYSpend > 0 {
                    YoYCard(yoy: yoy)
                        .padding(.horizontal, 16)
                }

                if wide {
                    HStack(alignment: .top, spacing: 16) {
                        trendCard(stats: stats)
                        formatCard(stats: stats)
                    }
                    .padding(.horizontal, 16)

                    HStack(alignment: .top, spacing: 16) {
                        TopCinemasCard(cinemas: stats.topCinemas)
                        companionCard(stats: stats)
                    }
                    .padding(.horizontal, 16)
                } else {
                    trendCard(stats: stats)
                        .padding(.horizontal, 16)
                    formatCard(stats: stats)
                        .padding(.horizontal, 16)
                    TopCinemasCard(cinemas: stats.topCinemas)
                        .padding(.horizontal, 16)
                    companionCard(stats: stats)
                        .padding(.horizontal, 16)
                }

                if let year {
                    ViewingCalendarCard(
                        year: year,
                        dayCounts: stats.dayCounts,
                        dayRecords: stats.dayRecords,
                        activeDays: stats.activeDays,
                        busiestDay: stats.busiestDay,
                        selectedDay: $selectedDay
                    )
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 40)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .highRefreshWhileScrolling()
    }

    // MARK: - 概览数字与花费

    private func overviewSection(stats: MovieStats) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: wide ? 4 : 2
        )
        return VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 10) {
                MetricTile(label: "观影场次", value: stats.totalScreenings, icon: "ticket")
                MetricTile(label: "不同影片", value: stats.uniqueFilms, icon: "film")
                NavigationLink(value: ToolRoute.cinemas) {
                    MetricTile(label: "打卡影院", value: stats.uniqueCinemas, icon: "building.2", linked: true)
                }
                .buttonStyle(.plain)
                MetricTile(label: "打卡城市", value: stats.uniqueRegions, icon: "mappin.and.ellipse")
            }

            SpendingCard(spending: stats.spending)
        }
    }

    // MARK: - 趋势图

    private func trendCard(stats: MovieStats) -> some View {
        TrendChartCard(
            selectedYear: stats.selectedYear,
            yearly: stats.yearlyTrend,
            monthly: stats.monthlyTrend,
            hasForeignCurrency: stats.hasForeignCurrency,
            metric: $trendMetric,
            selectedX: $selectedTrendX
        )
    }

    // MARK: - 制式分布

    private func formatCard(stats: MovieStats) -> some View {
        FormatChartCard(
            slices: stats.formats,
            total: stats.totalScreenings,
            selectedFormat: $selectedFormat
        )
    }

    // MARK: - 配套卡片（全部年份看月度分布 + 历年二刷；单年份看年度二刷）

    @ViewBuilder
    private func companionCard(stats: MovieStats) -> some View {
        if let year {
            RewatchedCard(
                title: "\(year) 年二刷影片",
                emptyText: "这一年没有二刷的影片",
                items: stats.rewatched,
                library: store.library,
                zoom: zoom
            )
        } else {
            VStack(spacing: 18) {
                MonthlyDistributionCard(
                    monthly: stats.monthlyTrend,
                    selectedMonth: $selectedAllMonthX
                )
                if !stats.rewatched.isEmpty {
                    RewatchedCard(
                        title: "历年二刷影片",
                        emptyText: "暂无二刷影片",
                        items: stats.rewatched,
                        library: store.library,
                        zoom: zoom
                    )
                }
            }
        }
    }
}

// MARK: - 指标卡与花费卡

private struct MetricTile: View {
    let label: String
    let value: Int
    let icon: String
    var linked: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                if linked {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.accent)
                }
            }
            Text(verbatim: String(value))
                .font(Typeface.numeral(30, weight: .regular))
                .foregroundStyle(Palette.ink)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct SpendingCard: View {
    let spending: [MovieStats.CurrencySpend]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("累计花费与均价", systemImage: "yensign.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted)
                Spacer()
                if spending.count > 1 {
                    Text("\(spending.count) 种币种")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
            }

            if spending.isEmpty {
                Text("暂未记录票价")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .padding(.vertical, 2)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(spending.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Rectangle().fill(Palette.hairline).frame(height: 1)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: formatPrice(item.total, currency: item.currency))
                                .font(Typeface.numeral(index == 0 ? 26 : 20, weight: .regular))
                                .foregroundStyle(Palette.ink)
                            Text("\(item.count) 场有票价")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("均价")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Palette.muted)
                                Text(verbatim: StatsFormatting.averagePrice(item.average, currency: item.currency))
                                    .font(Typeface.mono(13, weight: .semibold))
                                    .foregroundStyle(Palette.accent)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .card(radius: 16)
    }
}

// MARK: - 同期对比

private struct YoYCard: View {
    let yoy: MovieStats.YearOverYear

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "较 \(yoy.previousYear) 年同期（1–\(yoy.maxMonth) 月）")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.muted)

            HStack(spacing: 16) {
                deltaColumn(
                    label: "场次",
                    currentText: "\(yoy.count) 场",
                    previousText: "去年 \(yoy.previousCount) 场",
                    delta: yoy.countDelta,
                    percent: yoy.countPercent,
                    unitPrefix: ""
                )
                if yoy.previousCNYSpend > 0 {
                    Rectangle().fill(Palette.hairline).frame(width: 1, height: 34)
                    deltaColumn(
                        label: "人民币花费",
                        currentText: "¥\(Int(yoy.cnySpend.rounded()))",
                        previousText: "去年 ¥\(Int(yoy.previousCNYSpend.rounded()))",
                        delta: yoy.spendDelta,
                        percent: yoy.spendPercent,
                        unitPrefix: "¥"
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
    }

    private func deltaColumn(
        label: String,
        currentText: String,
        previousText: String,
        delta: Int,
        percent: Int?,
        unitPrefix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                Text(verbatim: currentText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
            }
            HStack(spacing: 6) {
                Text(verbatim: previousText)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                if delta != 0 {
                    let up = delta > 0
                    let arrow = up ? "↑" : "↓"
                    let pctText = percent.map { "（\(up ? "+" : "")\($0)%）" } ?? ""
                    Text(verbatim: "\(arrow)\(unitPrefix)\(abs(delta))\(pctText)")
                        .font(Typeface.mono(11, weight: .semibold))
                        .foregroundStyle(
                            up
                            ? Color(light: 0x059669, dark: 0x34D399)
                            : Color(light: 0xE11D48, dark: 0xFB7185)
                        )
                } else {
                    Text("持平")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 趋势图（年度 / 月度）

private struct TrendChartCard: View {
    let selectedYear: Int?
    let yearly: [MovieStats.YearTrendPoint]
    let monthly: [MovieStats.MonthTrendPoint]
    let hasForeignCurrency: Bool
    @Binding var metric: StatsView.TrendMetric
    @Binding var selectedX: Int?

    private struct Datum: Identifiable {
        let x: Int
        let label: String
        let count: Int
        let spend: Double
        var id: Int { x }
    }

    private var points: [Datum] {
        if selectedYear == nil {
            return yearly.map { Datum(x: $0.year, label: String($0.year), count: $0.count, spend: $0.cnySpend) }
        }
        return monthly.map { Datum(x: $0.month, label: "\($0.month)月", count: $0.count, spend: $0.cnySpend) }
    }

    private var resolvedSelected: Datum? {
        guard let selectedX, !points.isEmpty else { return nil }
        return points.first(where: { $0.x == selectedX })
    }

    private var spendColor: Color {
        Color(light: 0x0284C7, dark: 0x38BDF8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: selectedYear.map { "\($0) 年各月趋势" } ?? "每年观影趋势")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Picker("指标", selection: $metric) {
                    ForEach(StatsView.TrendMetric.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 112)
            }

            readoutBar
                .frame(height: 18)

            Chart {
                if let active = resolvedSelected {
                    RuleMark(x: .value("选中", active.label))
                        .foregroundStyle(Palette.ink.opacity(0.16))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                ForEach(points) { point in
                    if metric == .count {
                        BarMark(
                            x: .value("时间", point.label),
                            y: .value("场次", point.count),
                            width: points.count <= 4 ? .fixed(32) : .ratio(0.62)
                        )
                        .foregroundStyle(Palette.amber.opacity(barOpacity(for: point)))
                        .cornerRadius(5)
                    } else {
                        AreaMark(
                            x: .value("时间", point.label),
                            y: .value("花费", point.spend)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [spendColor.opacity(0.28), spendColor.opacity(0.02)],
                                startPoint: .top, endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("时间", point.label),
                            y: .value("花费", point.spend)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(spendColor)

                        if point.spend > 0 || resolvedSelected?.x == point.x {
                            PointMark(
                                x: .value("时间", point.label),
                                y: .value("花费", point.spend)
                            )
                            .symbolSize(resolvedSelected?.x == point.x ? 72 : 28)
                            .foregroundStyle(spendColor)
                        }
                    }
                }
            }
            .chartXScale(domain: points.map(\.label))
            .chartXAxis { xAxis }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(verbatim: metric == .count ? "\(Int(v.rounded()))" : "¥\(Int(v.rounded()))")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                        } else if let v = value.as(Int.self) {
                            Text(verbatim: metric == .count ? "\(v)" : "¥\(v)")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plotFrame = proxy.plotFrame else { return }
                            let origin = geo[plotFrame].origin
                            let x = location.x - origin.x
                            guard x >= 0, x <= geo[plotFrame].width,
                                  let tappedLabel: String = proxy.value(atX: x),
                                  let matched = points.first(where: { $0.label == tappedLabel }) else {
                                return
                            }
                            withAnimation(.snappy(duration: 0.18)) {
                                selectedX = (selectedX == matched.x) ? nil : matched.x
                            }
                        }
                }
            }
            .padding(.trailing, 6)
            .frame(height: 196)

            if hasForeignCurrency && metric == .spend {
                Text("花费趋势仅统计人民币票价，避免不同币种直接相加")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(16)
        .card(radius: 18)
    }

    private func barOpacity(for point: Datum) -> Double {
        guard let active = resolvedSelected else { return 1 }
        return active.x == point.x ? 1 : 0.35
    }

    @AxisContentBuilder
    private var xAxis: some AxisContent {
        if selectedYear == nil {
            let desired = strideYears(points.map(\.x), maxTicks: 6).map(String.init)
            AxisMarks(values: desired) { value in
                AxisValueLabel(centered: true) {
                    if let s = value.as(String.self) {
                        Text(verbatim: s)
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.muted)
                            .fixedSize()
                    }
                }
            }
        } else {
            AxisMarks(values: ["1月", "3月", "6月", "9月", "12月"]) { value in
                AxisValueLabel(centered: true) {
                    if let s = value.as(String.self) {
                        Text(verbatim: s)
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.muted)
                            .fixedSize()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var readoutBar: some View {
        if let active = resolvedSelected {
            let label = selectedYear == nil ? "\(active.x) 年" : "\(active.x) 月"
            Text(verbatim: "\(label) · \(active.count) 场 · ¥\(Int(active.spend.rounded()))")
                .font(Typeface.mono(12, weight: .medium))
                .foregroundStyle(Palette.accent)
        } else if metric == .count, let peak = points.max(by: { $0.count < $1.count }), peak.count > 0 {
            let label = selectedYear == nil ? "\(peak.x) 年" : "\(peak.x) 月"
            Text(verbatim: "峰值 \(label) · \(peak.count) 场（点击柱条查看明细）")
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        } else if metric == .spend {
            let totalSpend = Int(points.reduce(0) { $0 + $1.spend }.rounded())
            Text(verbatim: "人民币票价累计 ¥\(totalSpend)（点击节点查看明细）")
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        } else {
            Color.clear
        }
    }

    private func strideYears(_ years: [Int], maxTicks: Int) -> [Int] {
        guard years.count > maxTicks, let first = years.first, let last = years.last else {
            return years
        }
        let step = max(1, (years.count - 1) / (maxTicks - 1))
        var result: [Int] = []
        for idx in Swift.stride(from: 0, to: years.count, by: step) {
            result.append(years[idx])
        }
        if result.last != last, last != first {
            result.append(last)
        }
        return result
    }
}

// MARK: - 制式分布环形图

private struct FormatChartCard: View {
    let slices: [MovieStats.FormatSlice]
    let total: Int
    @Binding var selectedFormat: String?

    private var activeSlice: MovieStats.FormatSlice? {
        guard let selectedFormat else { return nil }
        return slices.first { $0.category == selectedFormat }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("制式分布")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                if selectedFormat != nil {
                    Button("全部") {
                        withAnimation(.snappy(duration: 0.2)) { selectedFormat = nil }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.accent)
                }
            }

            if slices.isEmpty {
                Text("暂无制式数据")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ZStack {
                    Chart(slices) { slice in
                        SectorMark(
                            angle: .value("场次", slice.count),
                            innerRadius: .ratio(0.62),
                            outerRadius: selectedFormat == slice.category ? .ratio(1.0) : .ratio(0.92),
                            angularInset: 1.8
                        )
                        .cornerRadius(4)
                        .foregroundStyle(
                            brandTint(slice.colorHex)
                                .opacity(selectedFormat == nil || selectedFormat == slice.category ? 1 : 0.3)
                        )
                    }
                    .frame(height: 184)

                    VStack(spacing: 2) {
                        if let active = activeSlice {
                            Text(active.category)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Text(verbatim: "\(active.count) 场")
                                .font(Typeface.numeral(24, weight: .regular))
                                .foregroundStyle(Palette.ink)
                            Text(verbatim: "\(Int((active.share * 100).rounded()))%")
                                .font(Typeface.mono(11))
                                .foregroundStyle(Palette.muted)
                        } else {
                            Text(verbatim: String(total))
                                .font(Typeface.numeral(28, weight: .regular))
                                .foregroundStyle(Palette.ink)
                            Text("共 \(slices.count) 种制式")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .frame(maxWidth: 100)
                }

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 8
                ) {
                    ForEach(slices) { slice in
                        let isSelected = selectedFormat == slice.category
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                selectedFormat = isSelected ? nil : slice.category
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(brandTint(slice.colorHex))
                                    .frame(width: 8, height: 8)
                                Text(slice.category)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(verbatim: "\(slice.count)")
                                    .font(Typeface.mono(11, weight: .medium))
                                    .foregroundStyle(Palette.ink)
                                Text(verbatim: "\(Int((slice.share * 100).rounded()))%")
                                    .font(Typeface.mono(10))
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Palette.amber.opacity(0.14) : Palette.background.opacity(0.6),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .card(radius: 18)
    }
}

// MARK: - 常去影院 TOP 10

private struct TopCinemasCard: View {
    let cinemas: [MovieStats.CinemaRank]

    var body: some View {
        let maxVisits = max(1, cinemas.first?.count ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("常去影院 TOP \(max(cinemas.count, 10) == 10 ? 10 : cinemas.count)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                NavigationLink(value: ToolRoute.cinemas) {
                    HStack(spacing: 3) {
                        Text("全部")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.accent)
                }
            }

            if cinemas.isEmpty {
                Text("暂无影院记录")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(cinemas.enumerated()), id: \.element.id) { index, item in
                        NavigationLink(value: ToolRoute.cinema(item.name)) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    Text(verbatim: String(format: "%02d", index + 1))
                                        .font(Typeface.mono(11, weight: .medium))
                                        .foregroundStyle(index < 3 ? Palette.accent : Palette.muted)
                                        .frame(width: 20, alignment: .leading)

                                    ChainBadge(chain: item.chain, size: 30, date: item.latestDate)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Palette.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if !item.region.isEmpty {
                                            Text(item.region)
                                                .font(.system(size: 10))
                                                .foregroundStyle(Palette.muted)
                                        }
                                    }

                                    Spacer(minLength: 8)

                                    Text(verbatim: "\(item.count) 场")
                                        .font(Typeface.mono(12, weight: .semibold))
                                        .foregroundStyle(Palette.ink)
                                }

                                GeometryReader { geo in
                                    let ratio = CGFloat(item.count) / CGFloat(maxVisits)
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Palette.hairline)
                                        Capsule()
                                            .fill(chainColor(item.chain))
                                            .frame(width: max(6, geo.size.width * ratio))
                                    }
                                }
                                .frame(height: 4)
                                .padding(.leading, 30)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .card(radius: 18)
    }
}

// MARK: - 月份分布（全部年份模式）

private struct MonthlyDistributionCard: View {
    let monthly: [MovieStats.MonthTrendPoint]
    @Binding var selectedMonth: Int?

    private var violet: Color {
        Color(light: 0x7C3AED, dark: 0xA78BFA)
    }

    var body: some View {
        let active = selectedMonth.flatMap { m in monthly.first { $0.month == m } }
        let peak = monthly.max { $0.count < $1.count }

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("月份分布（历年合计）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                if let active {
                    Text(verbatim: "\(active.month)月 · \(active.count) 场")
                        .font(Typeface.mono(11, weight: .semibold))
                        .foregroundStyle(violet)
                } else if let peak, peak.count > 0 {
                    Text(verbatim: "最多 \(peak.month)月（\(peak.count) 场）")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
            }

            let monthLabels = (1...12).map { "\($0)月" }
            Chart(monthly) { item in
                BarMark(
                    x: .value("月份", "\(item.month)月"),
                    y: .value("场次", item.count),
                    width: .ratio(0.62)
                )
                .foregroundStyle(violet.opacity(selectedMonth == nil || selectedMonth == item.month ? 1 : 0.35))
                .cornerRadius(4)
            }
            .chartXScale(domain: monthLabels)
            .chartXAxis {
                AxisMarks(values: ["1月", "3月", "6月", "9月", "12月"]) { value in
                    AxisValueLabel(centered: true) {
                        if let s = value.as(String.self) {
                            Text(verbatim: s)
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                                .fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let v = value.as(Int.self) {
                            Text(verbatim: "\(v)")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plotFrame = proxy.plotFrame else { return }
                            let origin = geo[plotFrame].origin
                            let x = location.x - origin.x
                            guard x >= 0, x <= geo[plotFrame].width,
                                  let tappedLabel: String = proxy.value(atX: x),
                                  let matched = monthly.first(where: { "\($0.month)月" == tappedLabel }) else {
                                return
                            }
                            withAnimation(.snappy(duration: 0.18)) {
                                selectedMonth = (selectedMonth == matched.month) ? nil : matched.month
                            }
                        }
                }
            }
            .padding(.trailing, 6)
            .frame(height: 176)
        }
        .padding(16)
        .card(radius: 18)
    }
}

// MARK: - 二刷影片榜

private struct RewatchedCard: View {
    let title: String
    let emptyText: String
    let items: [MovieStats.RewatchRank]
    let library: Library
    let zoom: Namespace.ID

    var body: some View {
        let maxCount = max(1, items.first?.count ?? 1)
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)

            if items.isEmpty {
                Text(emptyText)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                VStack(spacing: 12) {
                    ForEach(items) { item in
                        if let firstID = item.recordIDs.first, let record = library.record(id: firstID) {
                            let sourceID = "stats-rewatch-\(firstID)"
                            NavigationLink(
                                value: DetailRoute(
                                    recordID: firstID,
                                    sourceID: sourceID,
                                    scope: .list(item.recordIDs),
                                    transition: .zoom
                                )
                            ) {
                                HStack(spacing: 12) {
                                    PosterArt(path: library.poster(for: record)?.poster, title: item.title)
                                        .frame(width: 34, height: 51)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .zoomSource(sourceID, in: zoom)

                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Text(item.title)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(Palette.ink)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(verbatim: "\(item.count) 刷")
                                                .font(Typeface.mono(11, weight: .semibold))
                                                .foregroundStyle(Palette.accent)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Palette.amber.opacity(0.15), in: Capsule())
                                        }

                                        GeometryReader { geo in
                                            let ratio = CGFloat(item.count) / CGFloat(maxCount)
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Palette.hairline)
                                                Capsule()
                                                    .fill(Palette.amber)
                                                    .frame(width: max(8, geo.size.width * ratio))
                                            }
                                        }
                                        .frame(height: 4)
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Palette.muted.opacity(0.75))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .card(radius: 18)
    }
}

// MARK: - 年度观影日历热力图

private struct ViewingCalendarCard: View {
    let year: Int
    let dayCounts: [MovieStats.DayKey: Int]
    let dayRecords: [MovieStats.DayKey: [String]]
    let activeDays: Int
    let busiestDay: MovieStats.BusiestDay?
    @Binding var selectedDay: MovieStats.DayKey?

    private static let calendar = Calendar(identifier: .gregorian)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(year) 年观影日历")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                if let selectedDay {
                    let count = dayCounts[selectedDay] ?? 0
                    let titles = (dayRecords[selectedDay] ?? []).map { "《\($0)》" }.joined(separator: " ")
                    Text(verbatim: count > 0 ? "\(selectedDay.month)月\(selectedDay.day)日 · \(count) 场 \(titles)" : "\(selectedDay.month)月\(selectedDay.day)日 · 未观影")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(count > 0 ? Palette.accent : Palette.muted)
                        .lineLimit(1)
                }
            }

            VStack(spacing: 3) {
                ForEach(1...12, id: \.self) { month in
                    let dim = daysInMonth(year: year, month: month)
                    HStack(spacing: 5) {
                        Text(verbatim: "\(month)月")
                            .font(Typeface.mono(10))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 28, alignment: .trailing)

                        HStack(spacing: 2) {
                            ForEach(1...31, id: \.self) { day in
                                if day <= dim {
                                    let key = MovieStats.DayKey(month: month, day: day)
                                    let count = dayCounts[key] ?? 0
                                    let isSelected = selectedDay == key
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(cellColor(count: count))
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            if isSelected {
                                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                    .strokeBorder(Palette.ink, lineWidth: 1.2)
                                            }
                                        }
                                        .onTapGesture {
                                            withAnimation(.snappy(duration: 0.16)) {
                                                selectedDay = isSelected ? nil : key
                                            }
                                        }
                                } else {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                }
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if activeDays > 0 {
                    if let busiest = busiestDay, busiest.count >= 2 {
                        Text(verbatim: "共观影 \(activeDays) 天 · 最多 \(busiest.month)月\(busiest.day)日（\(busiest.count) 场）")
                    } else {
                        Text(verbatim: "共观影 \(activeDays) 天")
                    }
                } else {
                    Text("这一年暂无完整日期的记录")
                }

                Spacer(minLength: 8)

                HStack(spacing: 3) {
                    Text("少")
                    ForEach([0, 1, 2, 3], id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(cellColor(count: level))
                            .frame(width: 9, height: 9)
                    }
                    Text("多")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(Palette.muted)
        }
        .padding(16)
        .card(radius: 18)
    }

    private func daysInMonth(year: Int, month: Int) -> Int {
        guard let date = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = Self.calendar.range(of: .day, in: .month, for: date) else {
            return 30
        }
        return range.count
    }

    private func cellColor(count: Int) -> Color {
        switch count {
        case ...0: Palette.ink.opacity(0.06)
        case 1: Palette.amber.opacity(0.42)
        case 2: Palette.amber.opacity(0.72)
        default: Palette.amber
        }
    }
}

// MARK: - 金额格式

private enum StatsFormatting {
    static func averagePrice(_ value: Double, currency: String) -> String {
        let rounded = (value * 10).rounded() / 10
        let number: String
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            number = String(format: "%.0f", rounded)
        } else {
            number = String(format: "%.1f", rounded)
        }
        return "\(currencySymbol(for: currency))\(number)"
    }
}

// MARK: - 分页手势与对齐辅助

/// 让横向分页 ScrollView 礼让系统返回手势：边缘返回全页可用；停在第一页（全部年份）时支持全屏任意位置右滑直接触发系统返回
private struct PagingPopBridge: UIViewRepresentable {
    let isAtFirstPage: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onMoveToWindow = { [weak view] in
            guard let view else { return }
            context.coordinator.configure(from: view, isAtFirstPage: isAtFirstPage)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        uiView.onMoveToWindow = { [weak uiView] in
            guard let uiView else { return }
            context.coordinator.configure(from: uiView, isAtFirstPage: isAtFirstPage)
        }
        context.coordinator.configure(from: uiView, isAtFirstPage: isAtFirstPage)
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    final class AnchorView: UIView {
        var onMoveToWindow: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onMoveToWindow?()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let preemptor = RightSwipePopPreemptor()
        private weak var attachedScrollView: UIScrollView?
        private weak var configuredEdgePop: UIGestureRecognizer?
        private weak var configuredEdgeScrollView: UIScrollView?

        func configure(from anchor: UIView, isAtFirstPage: Bool) {
            guard let scrollView = findScrollView(from: anchor) else { return }
            scrollView.bounces = !isAtFirstPage
            scrollView.alwaysBounceHorizontal = !isAtFirstPage

            if attachedScrollView !== scrollView {
                attachedScrollView?.removeGestureRecognizer(preemptor)
                preemptor.delegate = self
                preemptor.targetScrollView = scrollView
                scrollView.addGestureRecognizer(preemptor)
                scrollView.panGestureRecognizer.require(toFail: preemptor)
                attachedScrollView = scrollView
            }

            let nav = findNavigationController(from: anchor)
            if let edgePop = nav?.interactivePopGestureRecognizer,
               configuredEdgeScrollView !== scrollView || configuredEdgePop !== edgePop {
                scrollView.panGestureRecognizer.require(toFail: edgePop)
                configuredEdgeScrollView = scrollView
                configuredEdgePop = edgePop
            }

            let hasContentPop: Bool
            if #available(iOS 26.0, *), let contentPop = nav?.interactiveContentPopGestureRecognizer {
                hasContentPop = contentPop.isEnabled
            } else {
                hasContentPop = false
            }
            preemptor.isEnabledForFirstPage = isAtFirstPage && hasContentPop
        }

        func tearDown() {
            attachedScrollView?.removeGestureRecognizer(preemptor)
            attachedScrollView = nil
            preemptor.targetScrollView = nil
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        private func findScrollView(from view: UIView) -> UIScrollView? {
            var current = view.superview
            while let candidate = current {
                if let scrollView = candidate as? UIScrollView { return scrollView }
                current = candidate.superview
            }
            return nil
        }

        private func findNavigationController(from view: UIView) -> UINavigationController? {
            var responder: UIResponder? = view.next
            while let current = responder {
                if let nav = current as? UINavigationController { return nav }
                responder = current.next
            }
            return nil
        }
    }
}

/// 在第一页（contentOffset.x ≈ 0）检测到向右滑动意图时，立刻撤销分页 ScrollView 对该次触摸的拦截，让导航栏全屏返回手势接管
private final class RightSwipePopPreemptor: UIGestureRecognizer {
    var isEnabledForFirstPage = false
    weak var targetScrollView: UIScrollView?
    private var startPoint: CGPoint = .zero

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func reset() {
        super.reset()
        startPoint = .zero
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isEnabledForFirstPage,
              touches.count == 1,
              let touch = touches.first,
              let scrollView = targetScrollView,
              scrollView.contentOffset.x <= 2 else {
            state = .failed
            return
        }
        startPoint = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isEnabledForFirstPage,
              let touch = touches.first,
              let scrollView = targetScrollView,
              scrollView.contentOffset.x <= 2 else {
            state = .failed
            return
        }
        let point = touch.location(in: view)
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        guard abs(dx) > 4 || abs(dy) > 4 else { return }

        if dx > 0 && abs(dx) > abs(dy) * 1.1 {
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.panGestureRecognizer.isEnabled = true
        }
        state = .failed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }
}

private struct KeepsStatsPageAligned: ViewModifier {
    let current: StatsView.StatsTab
    let proxy: ScrollViewProxy

    @State private var idle = true

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    idle = phase == .idle
                }
                .onScrollGeometryChange(for: StatsPagerLayout.self) { geometry in
                    StatsPagerLayout(pageWidth: geometry.containerSize.width, contentWidth: geometry.contentSize.width)
                } action: { _, _ in
                    guard idle else { return }
                    proxy.scrollTo(current, anchor: .leading)
                }
        } else {
            content
        }
    }
}

private struct StatsPagerLayout: Equatable {
    var pageWidth: CGFloat
    var contentWidth: CGFloat
}
