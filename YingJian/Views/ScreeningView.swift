import SwiftUI
import UIKit
import MovieTrackerCore

/// 一次放映：要轮播的记录，顺序同海报墙
struct Screening: Identifiable {
    let id = UUID()
    let title: String
    let records: [MovieRecord]
    /// 从哪一部开始；随机放映不指定时从随便一部开始
    var start: Int?
    var shuffled = false
}

/// 放映模式：全屏逐部轮播海报，自动翻页。Duo 半开立在桌上、或平板放在支架上时像一个相框
struct ScreeningView: View {
    let screening: Screening

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var order: [MovieRecord]
    @State private var index: Int
    @State private var shuffled: Bool
    @State private var playing = true
    @State private var progress: CGFloat = 0
    @State private var controlsVisible = true
    @State private var controlsToken = 0
    @FocusState private var focused: Bool

    private let interval: Double = 6

    private struct AdvanceKey: Equatable {
        let index: Int
        let playing: Bool
        let count: Int
    }

    init(screening: Screening) {
        self.screening = screening
        let records = screening.records
        let start = screening.start.flatMap { records.indices.contains($0) ? $0 : nil }
            ?? (screening.shuffled ? records.indices.randomElement() ?? 0 : 0)
        if screening.shuffled, !records.isEmpty {
            // 从这一部开始，其余打乱
            var rest = records
            let first = rest.remove(at: start)
            _order = State(initialValue: [first] + rest.shuffled())
            _index = State(initialValue: 0)
        } else {
            _order = State(initialValue: records)
            _index = State(initialValue: start)
        }
        _shuffled = State(initialValue: screening.shuffled)
    }

    private var current: MovieRecord? {
        order.indices.contains(index) ? order[index] : nil
    }

    var body: some View {
        ZStack {
            stage
            controls
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.space) { togglePlaying(); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .task(id: AdvanceKey(index: index, playing: playing, count: order.count)) {
            progress = 0
            guard playing, order.count > 1 else { return }
            prefetch(after: index)
            withAnimation(.linear(duration: interval)) { progress = 1 }
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            step(1, fromTimer: true)
        }
        .task(id: controlsToken) {
            guard controlsVisible else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, playing else { return }
            controlsVisible = false
        }
        .onAppear {
            // 放映时不自动锁屏
            UIApplication.shared.isIdleTimerDisabled = true
            focused = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - 画面

    private var stage: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let record = current {
                    let library = store.library
                    ScreeningSlide(
                        record: record,
                        match: library.poster(for: record),
                        ordinal: library.ordinal(of: record.id),
                        yearOrdinal: library.yearOrdinal(of: record.id),
                        size: geo.size,
                        animated: !reduceMotion,
                        duration: interval
                    )
                    .id(record.id)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            if controlsVisible { controlsVisible = false } else { showControls() }
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if abs(dx) > abs(dy), abs(dx) > 60 {
                        step(dx < 0 ? 1 : -1)
                    } else if dy > 120 {
                        dismiss()
                    }
                }
        )
    }

    // MARK: - 控制条

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "放映 · \(screening.title)")
                        .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: "\(index + 1) / \(order.count)")
                        .font(Typeface.mono(12))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("退出放映")
            }

            // 当前这一部的计时
            GeometryReader { geo in
                Capsule()
                    .fill(.white.opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Palette.amber)
                            .frame(width: geo.size.width * progress)
                    }
            }
            .frame(height: 3)
            .padding(.top, 14)

            Spacer()

            HStack(spacing: 4) {
                controlButton("backward.fill", label: "上一部") { step(-1) }
                controlButton(playing ? "pause.fill" : "play.fill", label: playing ? "暂停" : "继续") {
                    togglePlaying()
                }
                controlButton("forward.fill", label: "下一部") { step(1) }
                Rectangle()
                    .fill(.white.opacity(0.25))
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 6)
                controlButton("shuffle", label: shuffled ? "按顺序" : "随机", active: shuffled) {
                    toggleShuffle()
                }
            }
            .padding(6)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .foregroundStyle(.white)
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .animation(.easeInOut(duration: 0.3), value: controlsVisible)
    }

    private func controlButton(
        _ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            showControls()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(active ? Palette.amber : .white)
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 动作

    private func step(_ delta: Int, fromTimer: Bool = false) {
        guard !order.isEmpty else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.3 : 1.1)) {
            index = (index + delta + order.count) % order.count
        }
        if !fromTimer { showControls() }
    }

    private func togglePlaying() {
        playing.toggle()
        showControls()
    }

    private func toggleShuffle() {
        guard let record = current else { return }
        shuffled.toggle()
        if shuffled {
            order = [record] + screening.records.filter { $0.id != record.id }.shuffled()
            index = 0
        } else {
            order = screening.records
            index = order.firstIndex { $0.id == record.id } ?? 0
        }
    }

    private func showControls() {
        controlsVisible = true
        controlsToken += 1
    }

    /// 先把下一部的海报取到缓存里，翻页时不会闪空白
    private func prefetch(after i: Int) {
        guard order.count > 1 else { return }
        let next = order[(i + 1) % order.count]
        guard let path = store.library.poster(for: next)?.poster else { return }
        Task {
            for size in ["w780", "w342"] {
                if let url = PosterLoader.url(path, size: size) {
                    _ = await PosterLoader.shared.load(url)
                }
            }
        }
    }
}

/// 放映的一页：虚化海报铺满并缓慢推近；横屏海报在左、文字在右，竖屏上下排
private struct ScreeningSlide: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    let yearOrdinal: Int?
    let size: CGSize
    let animated: Bool
    let duration: Double

    @State private var drift = false

    /// 顶部标题栏和底部控制条占的高度，海报和文字排在中间，控制条出现时不会盖住
    private let reservedTop: CGFloat = 84
    private let reservedBottom: CGFloat = 104

    var body: some View {
        let landscape = size.width > size.height
        let available = size.height - reservedTop - reservedBottom
        ZStack {
            backdrop
            if landscape {
                HStack(spacing: size.width * 0.05) {
                    poster(height: min(size.height * 0.66, available).rounded())
                    info(alignment: .leading, titleSize: 54)
                        .frame(maxWidth: min(600, size.width * 0.42), alignment: .leading)
                }
            } else {
                // 竖屏：海报在上，下面一组精简的文字
                VStack(spacing: 24) {
                    poster(height: max(160, min(available - 210, size.width * 0.72 * 1.5)).rounded())
                    compactInfo
                        .frame(maxWidth: size.width * 0.86)
                }
                .padding(.top, reservedTop)
                .padding(.bottom, reservedBottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: duration * 1.6)) { drift = true }
        }
    }

    private var backdrop: some View {
        PosterArt(path: match?.poster, title: record.title)
            .frame(width: size.width, height: size.height)
            .clipped()
            .blur(radius: 60, opaque: true)
            .scaleEffect(drift ? 1.24 : 1.1)
            .overlay(Color.black.opacity(0.5))
            .overlay(
                RadialGradient(
                    colors: [.clear, .black.opacity(0.6)],
                    center: .center,
                    startRadius: min(size.width, size.height) * 0.2,
                    endRadius: max(size.width, size.height) * 0.75
                )
            )
    }

    private func poster(height: CGFloat) -> some View {
        Color.clear
            .frame(width: (height * 2 / 3).rounded(), height: height)
            .overlay {
                PosterArt(path: match?.poster, title: record.title, size: "w780")
                    .scaleEffect(drift ? 1.05 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
    }

    private func info(alignment: HorizontalAlignment, titleSize: CGFloat) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: 0) {
            Text(verbatim: eyebrow).eyebrow(Palette.amber)
            Text(record.title)
                .font(.system(size: titleSize, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(textAlignment)
                .lineLimit(3)
                .minimumScaleFactor(0.5)
                .padding(.top, 14)
            if let caption = record.tmdbCaption(match) {
                Text(verbatim: caption)
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(textAlignment)
                    .padding(.top, 8)
            }
            Rectangle()
                .fill(Palette.amber)
                .frame(width: 40, height: 2)
                .padding(.vertical, 22)
            Text(verbatim: RecordDate.full(record.date))
                .font(Typeface.mono(17, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
            if !record.cinema.isEmpty {
                Text(record.cinema)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(textAlignment)
                    .padding(.top, 10)
            }
            if !record.placeLine.isEmpty {
                Text(record.placeLine)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 5)
            }
            if !record.formatTags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(record.formatTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .foregroundStyle(.white.opacity(0.92))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    }
                }
                .padding(.top, 18)
            }
            if let note = record.note, !note.isEmpty {
                Text(note)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(4)
                    .padding(.top, 18)
            }
        }
    }

    /// 竖屏用：序号、片名、日期与影院、制式
    private var compactInfo: some View {
        VStack(spacing: 0) {
            Text(verbatim: eyebrow).eyebrow(Palette.amber)
            Text(record.title)
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .padding(.top, 10)
            let line = [RecordDate.monthDay(record.date), record.cinema]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            Text(verbatim: line)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 12)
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

    private var eyebrow: String {
        if let days = record.daysFromToday, days > 0 {
            return "待看 · \(RecordDate.relative(days: days))"
        }
        var parts: [String] = []
        if let ordinal { parts.append("第 \(ordinal) 部") }
        if let yearOrdinal, let year = RecordDate.parts(record.date)?.year {
            parts.append("\(year) 年第 \(yearOrdinal) 部")
        }
        return parts.joined(separator: " · ")
    }
}
