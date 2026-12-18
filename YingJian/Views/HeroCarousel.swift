import SwiftUI
import MovieTrackerCore

/// 宽屏首页顶部的轮播大卡：待看的场次和最近看过的几部，自动翻页，可以左右滑
struct HeroCarousel: View {
    let slides: [MovieRecord]
    let library: Library
    let zoom: Namespace.ID
    var height: CGFloat = 440

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    @State private var interacting = false
    @State private var progress: CGFloat = 0

    private let interval: Double = 7

    private struct TimerKey: Equatable {
        let current: String?
        let interacting: Bool
    }

    private var currentIndex: Int {
        slides.firstIndex { $0.id == current } ?? 0
    }

    var body: some View {
        ScrollViewReader { proxy in
            pages
                // 转屏、折叠后页宽变了，滚动位置会错开一截，重新对齐到当前页
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    guard let current else { return }
                    Task { @MainActor in proxy.scrollTo(current, anchor: .center) }
                }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .overlay(alignment: .bottom) {
            if slides.count > 1 {
                indicator.padding(.bottom, 18)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
        .onAppear {
            if current == nil { current = slides.first?.id }
        }
        // 每翻一页重新计时；手指在滑的时候不翻
        .task(id: TimerKey(current: current, interacting: interacting)) {
            progress = 0
            guard !reduceMotion, !interacting, slides.count > 1 else { return }
            withAnimation(.linear(duration: interval)) { progress = 1 }
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            let next = slides[(currentIndex + 1) % slides.count].id
            withAnimation(.smooth(duration: 0.9)) { current = next }
        }
    }

    private var pages: some View {
        let active = slides.indices.contains(currentIndex) ? slides[currentIndex].id : nil
        return ScrollView(.horizontal) {
            // 只有几页，不用懒加载：懒加载在自动翻页的动画里会先卸掉当前页，露出一块黑
            HStack(spacing: 0) {
                ForEach(Array(slides.enumerated()), id: \.element.id) { i, record in
                    let source = "hero-\(record.id)"
                    NavigationLink(value: DetailRoute(recordID: record.id, sourceID: source)) {
                        HeroSlide(
                            record: record,
                            match: library.poster(for: record),
                            label: label(i),
                            ordinal: library.ordinal(of: record.id),
                            yearOrdinal: library.yearOrdinal(of: record.id),
                            height: height,
                            drift: record.id == active ? progress : 0
                        )
                    }
                    .buttonStyle(.plain)
                    .zoomSource(source, in: zoom)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $current)
        .modifier(TrackScrollInteraction(interacting: $interacting))
    }

    /// 页码：当前页是一段会走满的进度条，其余是小圆点，点一下跳过去
    private var indicator: some View {
        HStack(spacing: 6) {
            ForEach(Array(slides.enumerated()), id: \.element.id) { i, record in
                let isActive = i == currentIndex
                Capsule()
                    .fill(.white.opacity(isActive ? 0.3 : 0.45))
                    .frame(width: isActive ? 30 : 7, height: 7)
                    .overlay(alignment: .leading) {
                        if isActive {
                            Capsule()
                                .fill(.white)
                                .frame(width: 30 * (reduceMotion ? 1 : progress))
                        }
                    }
                    .contentShape(Rectangle().inset(by: -6))
                    .onTapGesture {
                        withAnimation(.smooth(duration: 0.6)) { current = record.id }
                    }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.28), in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("第 \(currentIndex + 1) 张，共 \(slides.count) 张")
    }

    private func label(_ i: Int) -> String {
        let r = slides[i]
        guard let days = r.daysFromToday else {
            guard let p = RecordDate.parts(r.date) else { return r.date }
            return "\(p.year) 年 \(p.month) 月"
        }
        if days > 0 { return (i == 0 ? "下一场 · " : "待看 · ") + RecordDate.relative(days: days) }
        if days == 0 { return "今天" }
        let when = days >= -30 ? RecordDate.relative(days: days) : RecordDate.monthDay(r.date)
        return i == slides.firstIndex(where: { !$0.isUpcoming }) ? "最近一场 · \(when)" : when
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

/// 一张轮播：虚化海报铺底并缓慢推近，左边大海报，右边片名与场次，右上角是观影序号
private struct HeroSlide: View {
    let record: MovieRecord
    let match: PosterMatch?
    let label: String
    let ordinal: Int?
    let yearOrdinal: Int?
    let height: CGFloat
    /// 0…1，当前页随计时推近背景
    let drift: CGFloat

    var body: some View {
        let posterHeight = height - 88
        HStack(alignment: .bottom, spacing: 36) {
            PosterArt(path: match?.poster, title: record.title, size: "w500")
                .frame(width: (posterHeight * 2 / 3).rounded(), height: posterHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.5), radius: 24, y: 12)

            info
                .padding(.bottom, 4)
                .frame(maxWidth: 620, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(44)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background { backdrop }
        .overlay(alignment: .topTrailing) {
            ordinalBlock
                .padding(.top, 34)
                .padding(.trailing, 44)
        }
        // 背景放大了，不裁掉会盖到相邻的一页上
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var backdrop: some View {
        PosterArt(path: match?.poster, title: record.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .blur(radius: 50, opaque: true)
            .scaleEffect(1.25 + 0.12 * drift)
            .overlay(
                LinearGradient(
                    colors: [.black.opacity(0.8), .black.opacity(0.42), .black.opacity(0.3)],
                    startPoint: .leading, endPoint: .trailing
                )
            )
            .overlay(
                LinearGradient(colors: [.clear, .black.opacity(0.4)], startPoint: .center, endPoint: .bottom)
            )
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).eyebrow(Palette.amber)
            Text(record.title)
                .font(.system(size: 44, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .padding(.top, 12)
            if let caption = record.tmdbCaption(match) {
                Text(verbatim: caption)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .padding(.top, 6)
            }
            let place = [RecordDate.monthDay(record.date), record.cinema, record.hall]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            Text(verbatim: place)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .padding(.top, 18)
            if !record.formatTags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(record.formatTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(.white.opacity(0.92))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    @ViewBuilder
    private var ordinalBlock: some View {
        if let ordinal {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("第").font(.system(size: 14))
                    Text(verbatim: String(ordinal))
                        .font(Typeface.numeral(68))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("部").font(.system(size: 14))
                }
                if let yearOrdinal, let year = RecordDate.parts(record.date)?.year {
                    Text(verbatim: "\(year) 年第 \(yearOrdinal) 部")
                        .font(.system(size: 12))
                }
            }
            .foregroundStyle(.white.opacity(0.6))
        }
    }
}
