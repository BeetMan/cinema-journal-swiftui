import SwiftUI
import MovieTrackerCore

extension EnvironmentValues {
    @Entry var heroAutoplayPaused = false
}

/// 首页顶部的轮播大卡：待看场次、历史上的今天、观影随笔与跨年份随机回顾，自动翻页并支持一键换一批
struct HeroCarousel: View {
    let items: [HeroSlideItem]
    let library: Library
    let zoom: Namespace.ID
    let open: (MovieRecord, String) -> Void
    var height: CGFloat = 320
    var compact: Bool = false
    var canRefresh: Bool = false
    var onRefresh: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    @State private var visible = false
    @State private var interacting = false
    @State private var progress: CGFloat = 0
    @State private var refreshSpin: Double = 0

    private let interval: Double = 7

    private var currentIndex: Int {
        items.firstIndex { $0.id == current } ?? 0
    }

    var body: some View {
        if #available(iOS 18.0, *) {
            carousel(visible: visible)
                .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        } else {
            carousel(visible: true)
        }
    }

    private func carousel(visible: Bool) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: compact ? 22 : 24, style: .continuous)
        return ScrollViewReader { proxy in
            pages
                // 转屏、折叠后页宽变了，滚动位置会错开一截，重新对齐到当前页
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    guard let current else { return }
                    Task { @MainActor in proxy.scrollTo(current, anchor: .center) }
                }
                .onChange(of: items.map(\.id)) { _, newIDs in
                    guard let first = newIDs.first else {
                        current = nil
                        return
                    }
                    if let current, newIDs.contains(current) { return }
                    withAnimation(.smooth(duration: 0.45)) {
                        self.current = first
                    }
                    Task { @MainActor in proxy.scrollTo(first, anchor: .center) }
                }
        }
        .frame(height: height)
        .clipShape(cardShape)
        .overlay(cardShape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .overlay(alignment: .bottom) {
            if items.count > 1 || canRefresh {
                indicator.padding(.bottom, compact ? 11 : 14)
            }
        }
        .background {
            cardShape
                .fill(Palette.background)
                .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
        }
        .background {
            HeroAutoplayDriver(
                items: items,
                current: $current,
                progress: $progress,
                visible: visible,
                interacting: interacting,
                interval: interval
            )
        }
        .onAppear {
            if current == nil { current = items.first?.id }
        }
    }

    private var pages: some View {
        let active = items.indices.contains(currentIndex) ? items[currentIndex].id : nil
        return ScrollView(.horizontal) {
            // 只有几页，不用懒加载：懒加载在自动翻页的动画里会先卸掉当前页，露出一块黑
            HStack(spacing: 0) {
                ForEach(items) { item in
                    let source = "hero-\(item.record.id)"
                    Button {
                        // 自动翻页途中仍能点中上一张，返回时要对准实际点中的海报。
                        current = item.id
                        open(item.record, source)
                    } label: {
                        HeroSlide(
                            item: item,
                            match: library.poster(for: item.record),
                            ordinal: library.ordinal(of: item.record.id),
                            yearOrdinal: library.yearOrdinal(of: item.record.id),
                            height: height,
                            compact: compact,
                            drift: item.id == active ? progress : 0
                        )
                    }
                    .buttonStyle(.plain)
                    .zoomSource(source, in: zoom)
                    .containerRelativeFrame(.horizontal)
                    .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .highRefreshWhileScrolling()
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $current)
        .modifier(TrackScrollInteraction(interacting: $interacting))
    }

    /// 页码：当前页是一段会走满的进度条，其余是小圆点，点一下跳过去；右侧可选一键换一批回顾
    private var indicator: some View {
        HStack(spacing: 6) {
            if items.count > 1 {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    let isActive = i == currentIndex
                    Capsule()
                        .fill(.white.opacity(isActive ? 0.3 : 0.45))
                        .frame(width: isActive ? 28 : 6.5, height: 6.5)
                        .overlay(alignment: .leading) {
                            if isActive {
                                Capsule()
                                    .fill(.white)
                                    .frame(width: 28 * (reduceMotion ? 1 : progress))
                            }
                        }
                        .contentShape(Rectangle().inset(by: -6))
                        .onTapGesture {
                            withAnimation(.smooth(duration: 0.6)) { current = item.id }
                        }
                }
            }

            if canRefresh, let onRefresh {
                if items.count > 1 {
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1, height: 10)
                        .padding(.horizontal, 2)
                }
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) {
                        refreshSpin += 180
                    }
                    onRefresh()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.84))
                        .rotationEffect(.degrees(refreshSpin))
                        .frame(width: 18, height: 14)
                        .contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("换一批回顾")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.3), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("第 \(currentIndex + 1) 张，共 \(items.count) 张")
    }
}

/// 将轮播计时依赖的环境状态隔离到空视图中，避免转场解除滚动锁时重建 HeroCarousel.pages。
private struct HeroAutoplayDriver: View {
    let items: [HeroSlideItem]
    @Binding var current: String?
    @Binding var progress: CGFloat
    let visible: Bool
    let interacting: Bool
    let interval: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isScrollEnabled) private var scrollEnabled
    @Environment(\.heroAutoplayPaused) private var autoplayPaused
    @Environment(TicketTransitionController.self) private var transition

    private struct TimerKey: Equatable {
        let current: String?
        let paused: Bool
        let count: Int
    }

    private var currentIndex: Int {
        items.firstIndex { $0.id == current } ?? 0
    }

    var body: some View {
        // 返回时手势已经放行，自动换页要等海报落位再重新计时。
        let paused = !visible || autoplayPaused || transition.isActive || interacting || !scrollEnabled || reduceMotion
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: TimerKey(current: current, paused: paused, count: items.count)) {
                if progress != 0 { progress = 0 }
                guard !paused, items.count > 1 else { return }
                withAnimation(.linear(duration: interval)) { progress = 1 }
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, !transition.isActive, !interacting else { return }
                let next = items[(currentIndex + 1) % items.count].id
                withAnimation(.smooth(duration: 0.9)) { current = next }
            }
    }
}

/// iOS 18 起能知道手指是否还在滑，滑动时暂停自动翻页
private struct TrackScrollInteraction: ViewModifier {
    @Binding var interacting: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                interacting = phase == .tracking || phase == .interacting
            }
        } else {
            content
        }
    }
}

/// 一张轮播：虚化海报铺底并缓慢推近，左边大海报，右边场景标签与场次，右上角是观影序号
private struct HeroSlide: View {
    let item: HeroSlideItem
    let match: PosterMatch?
    let ordinal: Int?
    let yearOrdinal: Int?
    let height: CGFloat
    let compact: Bool
    /// 0…1，当前页随计时推近背景
    let drift: CGFloat

    @Environment(TicketTransitionController.self) private var transition
    private var record: MovieRecord { item.record }

    private var badge: (icon: String, text: String) {
        switch item.kind {
        case .upcoming(let isNext, let days):
            return ("ticket.fill", (isNext ? "下一场 · " : "待看 · ") + RecordDate.relative(days: days))
        case .today:
            return ("ticket.fill", "今日场次")
        case .onThisDay(let yearsAgo):
            return ("clock.arrow.circlepath", "历史上的今天 · \(yearsAgo) 年前")
        case .thisWeekInHistory(let yearsAgo, let monthDay):
            return ("clock.arrow.circlepath", "\(yearsAgo) 年前的这周 · \(monthDay)")
        case .sameMonthInHistory(let yearsAgo, let month):
            return ("clock.arrow.circlepath", "\(yearsAgo) 年前的 \(month) 月")
        case .memoryNote(let year):
            return ("quote.opening", "观影随笔 · \(year) 年")
        case .firstFilm(let year):
            return ("star.fill", "银幕起点 · \(year) 年")
        case .randomFlashback(let year):
            return ("sparkles", "随机回顾 · \(year) 年")
        case .recent(let days):
            if let days {
                if days > 0 { return ("ticket.fill", "下一场 · " + RecordDate.relative(days: days)) }
                if days == 0 { return ("ticket.fill", "今日场次") }
                let when = days >= -30 ? RecordDate.relative(days: days) : RecordDate.monthDay(record.date)
                return ("film", "最近一场 · \(when)")
            }
            return ("film", RecordDate.full(record.date))
        }
    }

    var body: some View {
        // 横竖屏沿用同一个海报视图，转屏时只更新落点。
        HStack(alignment: compact ? .center : .bottom, spacing: compact ? 14 : 28) {
            poster
            if compact {
                compactInfo
            } else {
                info
                    .padding(.bottom, 16)
                    .frame(maxWidth: 620, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, compact ? 16 : 28)
        .padding(.horizontal, compact ? 16 : 28)
        .padding(.bottom, compact ? 42 : 28)
        .overlay(alignment: .topTrailing) {
            if !compact {
                ordinalBlock
                    .padding(.top, 22)
                    .padding(.trailing, 28)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background { backdrop }
        // 背景放大了，不裁掉会盖到相邻的一页上
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var poster: some View {
        let posterHeight = compact ? max(110, height - 64) : height - 56
        let radius: CGFloat = compact ? 9 : 11
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let slot = HomePosterSlot.banner(record.id)
        return PosterArt(path: match?.poster, title: record.title, size: compact ? "w342" : "w500")
            .frame(width: (posterHeight * 2 / 3).rounded(), height: posterHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .background {
                shape
                    .fill(Palette.background)
                    .shadow(color: .black.opacity(compact ? 0.45 : 0.5), radius: compact ? 12 : 20, y: compact ? 6 : 10)
            }
            .modifier(HomePosterAnchor(controller: transition, slot: slot, kind: .poster(radius: radius)))
    }

    private var compactInfo: some View {
        let meta = badge
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: meta.icon)
                    .font(.system(size: 10, weight: .bold))
                Text(verbatim: meta.text)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.3)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                if let ordinal {
                    Text(verbatim: "第\(ordinal)部")
                        .font(Typeface.mono(10))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                }
            }
            .foregroundStyle(Palette.amber)

            Text(record.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.top, 5)

            let subtitle = [RecordDate.full(record.date), record.cinema]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            if !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    .padding(.top, 5)
            }

            if case .memoryNote = item.kind,
               let note = record.note?.trimmingCharacters(in: .whitespacesAndNewlines),
               !note.isEmpty {
                Text(verbatim: "“\(note)”")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(1)
                    .padding(.top, 4)
            }

            if !record.formatTags.isEmpty {
                FormatTags(record: record, fontSize: 10)
                    .padding(.top, 7)
            }
        }
    }

    private var backdrop: some View {
        PosterArt(path: match?.poster, title: record.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .blur(radius: 50, opaque: true)
            .scaleEffect(1.25 + 0.12 * drift)
            .overlay(
                LinearGradient(
                    colors: [.black.opacity(0.82), .black.opacity(0.45), .black.opacity(0.32)],
                    startPoint: .leading, endPoint: .trailing
                )
            )
            .overlay(
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
            )
    }

    private var info: some View {
        let meta = badge
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: meta.icon)
                    .font(.system(size: 11, weight: .bold))
                Text(verbatim: meta.text)
                    .eyebrow(Palette.amber)
            }
            .foregroundStyle(Palette.amber)

            Text(record.title)
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.65)
                .padding(.top, 8)

            if let caption = record.tmdbCaption(match) {
                Text(verbatim: caption)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .padding(.top, 4)
            }

            let place = [RecordDate.full(record.date), record.cinema, record.hall]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            Text(verbatim: place)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
                .padding(.top, 12)

            if case .memoryNote = item.kind,
               let note = record.note?.trimmingCharacters(in: .whitespacesAndNewlines),
               !note.isEmpty {
                Text(verbatim: "“\(note)”")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .padding(.top, 8)
            }

            if !record.formatTags.isEmpty {
                FormatTags(record: record, fontSize: 11)
                    .padding(.top, 10)
            }
        }
    }

    @ViewBuilder
    private var ordinalBlock: some View {
        if let ordinal {
            VStack(alignment: .trailing, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("第").font(.system(size: 12))
                    Text(verbatim: String(ordinal))
                        .font(Typeface.numeral(54))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("部").font(.system(size: 12))
                }
                if let yearOrdinal, let year = RecordDate.parts(record.date)?.year {
                    Text(verbatim: "\(year) 年第 \(yearOrdinal) 部")
                        .font(.system(size: 11.5))
                }
            }
            .foregroundStyle(.white.opacity(0.58))
        }
    }
}
