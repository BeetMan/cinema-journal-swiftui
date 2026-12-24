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

/// 放映模式（3D Cover Flow）：全屏暗场剧场舞台，中央海报正面聚焦、两侧 3D 透视排开并带地板倒影；
/// 支持跟手连续拖拽、点击侧翼海报滑入中央、点击中央海报 3D 翻面看完整票根，以及底部快拖进度条与自动播放。
struct ScreeningView: View {
    let screening: Screening

    @Environment(MovieStore.self) private var store
    @Environment(RefreshRateController.self) private var refreshRate
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var order: [MovieRecord]
    @State private var index: Int
    @State private var shuffled: Bool
    @State private var playing = true
    @State private var controlsVisible = true
    @State private var controlsToken = 0
    @State private var isFlipped = false
    /// 跟手水平拖拽的连续索引偏移（单位：张）
    @State private var dragDelta: CGFloat = 0
    @State private var isDragging = false
    /// 底部进度条快拖时的连续位置（非 nil 时接管舞台位置）
    @State private var scrubPosition: CGFloat? = nil
    @State private var safeAreaInsets = EdgeInsets()
    @FocusState private var focused: Bool

    /// iPhone Duo 外屏右侧相机/侧栏安全区形态
    private var hasTrailingRail: Bool {
        safeAreaInsets.hasTrailingStatusRail
    }

    private let interval: Double = 6

    private struct AdvanceKey: Equatable {
        let index: Int
        let playing: Bool
        let pausedByInteraction: Bool
        let count: Int
    }

    private struct VisibleEntry {
        let offset: Int
        let record: MovieRecord
    }

    init(screening: Screening) {
        self.screening = screening
        let records = screening.records
        let start = screening.start.flatMap { records.indices.contains($0) ? $0 : nil }
            ?? (screening.shuffled ? records.indices.randomElement() ?? 0 : 0)
        if screening.shuffled, !records.isEmpty {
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

    /// 当前舞台连续位置（拖拽与快拖时实时连续变化）
    private var activePosition: CGFloat {
        if let scrubPosition { return scrubPosition }
        return CGFloat(index) + dragDelta
    }

    /// 离舞台中央最近的索引（用于背景氛围与底部字幕实时跟随）
    private var centeredIndex: Int {
        guard !order.isEmpty else { return 0 }
        return min(max(Int(activePosition.rounded()), 0), order.count - 1)
    }

    private var current: MovieRecord? {
        order.indices.contains(centeredIndex) ? order[centeredIndex] : nil
    }

    private var pausedByInteraction: Bool {
        isFlipped || isDragging || scrubPosition != nil
    }

    var body: some View {
        ZStack {
            stage
            controls
        }
        .modifier(MotionRefresh(active: isDragging || scrubPosition != nil))
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeAreaInsets = $0 }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.space) { togglePlaying(); return .handled }
        .onKeyPress(.return) { toggleFlip(); return .handled }
        .onKeyPress(.escape) {
            if isFlipped {
                toggleFlip()
            } else {
                dismiss()
            }
            return .handled
        }
        .task(id: AdvanceKey(index: index, playing: playing, pausedByInteraction: pausedByInteraction, count: order.count)) {
            prefetchAround(index)
            guard playing, !pausedByInteraction, order.count > 1 else { return }
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            step(1)
        }
        .task(id: controlsToken) {
            guard controlsVisible else { return }
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, playing, !pausedByInteraction else { return }
            controlsVisible = false
        }
        .onChange(of: centeredIndex) { _, newValue in
            prefetchAround(newValue)
        }
        .onAppear {
            // 放映时不自动锁屏
            UIApplication.shared.isIdleTimerDisabled = true
            focused = true
            prefetchAround(index)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - 3D Cover Flow 舞台

    private var stage: some View {
        GeometryReader { geo in
            let size = geo.size
            let landscape = size.width > size.height
            let posterSize = cardSize(for: size, landscape: landscape)
            let visibleRadius = landscape ? 5 : 3
            let library = store.library
            let center = centeredIndex
            let low = max(0, center - visibleRadius)
            let high = min(order.count - 1, center + visibleRadius)
            let visibleItems: [VisibleEntry] = low <= high
                ? (low...high).map { VisibleEntry(offset: $0, record: order[$0]) }
                : []

            ZStack {
                Color.black

                // 全屏铺满的暗场虚化海报氛围
                if let record = current {
                    CoverFlowBackdrop(
                        record: record,
                        match: library.poster(for: record),
                        size: size
                    )
                    .id(record.id)
                    .transition(.opacity)
                }

                // 以无控制面板为前提在整块屏幕内垂直居中，控制栏仅临时悬浮于上层
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    // 3D 透视封面流区域（海报 + 地板倒影）
                    ZStack {
                        ForEach(visibleItems, id: \.record.id) { entry in
                            let delta = CGFloat(entry.offset) - activePosition
                            let isCenter = entry.offset == index && !isDragging && scrubPosition == nil
                            coverFlowItem(
                                record: entry.record,
                                delta: delta,
                                isCenter: isCenter,
                                itemIndex: entry.offset,
                                posterSize: posterSize,
                                visibleRadius: CGFloat(visibleRadius),
                                library: library
                            )
                        }
                    }
                    .frame(width: size.width, height: posterSize.height * 1.22)
                    .animation(
                        isDragging || scrubPosition != nil
                            ? nil
                            : .spring(response: reduceMotion ? 0.25 : 0.48, dampingFraction: 0.84),
                        value: index
                    )

                    // 居中电影信息字幕区
                    if let record = current {
                        CoverFlowCaption(
                            record: record,
                            match: library.poster(for: record),
                            ordinal: library.ordinal(of: record.id),
                            yearOrdinal: library.yearOrdinal(of: record.id),
                            landscape: landscape
                        )
                        .id(record.id)
                        .transition(.opacity)
                        .padding(.horizontal, 24)
                        .padding(.top, landscape ? 6 : 10)
                    }

                    Spacer(minLength: 0)
                }
                .animation(.easeInOut(duration: 0.45), value: current?.id)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                if controlsVisible { controlsVisible = false } else { showControls() }
            }
            .gesture(stageDragGesture(posterWidth: posterSize.width))
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func coverFlowItem(
        record: MovieRecord,
        delta: CGFloat,
        isCenter: Bool,
        itemIndex: Int,
        posterSize: CGSize,
        visibleRadius: CGFloat,
        library: Library
    ) -> some View {
        let absD = abs(delta)
        let sign: CGFloat = delta >= 0 ? 1 : -1
        let t = min(absD, 1)
        let smoothT = t * t * (3 - 2 * t)

        // 经典 Cover Flow 几何：中央正面居中，两侧对称向内倾角并紧密翼展排开
        let angle: Double = reduceMotion ? 0 : Double(-sign * 56 * smoothT)
        let shoulder = posterSize.width * 0.72
        let wingStep = posterSize.width * 0.30
        let xOffset: CGFloat = if absD <= 1 {
            sign * shoulder * (t * (1.4 - 0.4 * t))
        } else {
            sign * (shoulder + (absD - 1) * wingStep)
        }
        let scale: CGFloat = if absD <= 1 {
            1.0 - 0.20 * smoothT
        } else {
            max(0.64, 0.80 - (absD - 1) * 0.035)
        }
        let dimAmount = min(0.66, smoothT * 0.28 + max(0, absD - 1) * 0.10)
        let edgeFade = absD > visibleRadius - 0.85
            ? max(0, 1 - (absD - (visibleRadius - 0.85)) / 0.85)
            : 1.0

        let match = library.poster(for: record)
        let flipAngle: Double = (isCenter && isFlipped) ? 180 : 0

        CoverFlowCard(
            record: record,
            match: match,
            ordinal: library.ordinal(of: record.id),
            yearOrdinal: library.yearOrdinal(of: record.id),
            size: posterSize,
            flipAngle: flipAngle,
            dimAmount: dimAmount,
            isCenter: isCenter
        )
        .rotation3DEffect(
            .degrees(angle),
            axis: (x: 0, y: 1, z: 0),
            anchor: .center,
            perspective: 0.42
        )
        .scaleEffect(scale)
        .offset(x: xOffset)
        .opacity(edgeFade)
        .zIndex(100 - Double(absD))
        .onTapGesture {
            if isCenter {
                toggleFlip()
            } else {
                jump(to: itemIndex)
            }
        }
    }

    private func cardSize(for size: CGSize, landscape: Bool) -> CGSize {
        let captionBudget: CGFloat = landscape ? 88 : 96
        let verticalMargin: CGFloat = landscape ? 48 : 80
        let availableStageH = max(160, size.height - verticalMargin - captionBudget)
        let maxPosterH = availableStageH / 1.22
        if landscape {
            let h = min(size.height * 0.54, maxPosterH).rounded()
            return CGSize(width: (h * 2 / 3).rounded(), height: h)
        } else {
            let maxW = min(size.width * 0.62, 260)
            let h = min(maxW * 1.5, maxPosterH).rounded()
            return CGSize(width: (h * 2 / 3).rounded(), height: h)
        }
    }

    private func stageDragGesture(posterWidth: CGFloat) -> some Gesture {
        let sensitivity = max(posterWidth * 0.68, 110)
        return DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                // 水平主导时才接管拖拽，保留背面票根备注区域的纵向滚动
                guard abs(dx) >= abs(dy) * 1.1 || isDragging else { return }
                if !isDragging {
                    isDragging = true
                    if isFlipped {
                        refreshRate.animate(.spring(response: 0.35, dampingFraction: 0.85)) {
                            isFlipped = false
                        }
                    }
                }
                var raw = -dx / sensitivity
                let projected = CGFloat(index) + raw
                // 边界橡皮筋阻尼
                if projected < 0 {
                    raw = -CGFloat(index) + projected * 0.25
                } else if projected > CGFloat(max(order.count - 1, 0)) {
                    let over = projected - CGFloat(max(order.count - 1, 0))
                    raw = CGFloat(max(order.count - 1, 0) - index) + over * 0.25
                }
                dragDelta = raw
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isDragging, dy > 110, abs(dy) > abs(dx) * 1.3 {
                    dismiss()
                    return
                }
                guard isDragging else { return }
                // 结合拖动手势速度预测落点，支持一次轻拂滑过 1～4 部电影
                let predictedDelta = -value.predictedEndTranslation.width / sensitivity
                let clampedStep = max(-4, min(4, Int(predictedDelta.rounded())))
                let fallbackStep = Int(dragDelta.rounded())
                let chosenStep = clampedStep != 0 ? clampedStep : fallbackStep
                let target = min(max(index + chosenStep, 0), max(order.count - 1, 0))

                refreshRate.animate(.spring(response: 0.44, dampingFraction: 0.84)) {
                    index = target
                    dragDelta = 0
                    isDragging = false
                }
            }
    }

    // MARK: - 控制条与快拖滑块

    private var controls: some View {
        ZStack {
            // 关闭按钮：iPhone Duo 外屏放入右侧栏（与相机孔和侧栏中轴线 48pt 对齐），其余机型放右上角
            Button {
                dismiss()
            } label: {
                if hasTrailingRail {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .medium))
                        .imageScale(.large)
                        .frame(width: 48, height: 48)
                        .coverFlowGlass(circle: true)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .coverFlowGlass(circle: true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出放映")
            .padding(.trailing, hasTrailingRail ? 24 : 20)
            .padding(.top, hasTrailingRail ? 84 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .ignoresSafeArea(.container, edges: hasTrailingRail ? .trailing : [])

            // 底部控制条与快拖滑块：忽略横向安全区，真正居中于整块物理屏幕
            VStack(spacing: 6) {
                // 经典 Cover Flow 底部快速定位滑块（按住左右拖可高速扫过整年/全部片单）
                if order.count > 1 {
                    CoverFlowScrubber(
                        position: activePosition,
                        count: order.count,
                        isScrubbing: scrubPosition != nil,
                        onScrub: { newPos in
                            if isFlipped {
                                refreshRate.animate(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isFlipped = false
                                }
                            }
                            scrubPosition = newPos
                            controlsToken += 1
                        },
                        onEnd: { finalPos in
                            let target = min(max(Int(finalPos.rounded()), 0), order.count - 1)
                            refreshRate.animate(.spring(response: 0.36, dampingFraction: 0.86)) {
                                index = target
                                scrubPosition = nil
                            }
                            showControls()
                        }
                    )
                    .frame(maxWidth: 260)
                }

                HStack(spacing: 2) {
                    controlButton("backward.fill", label: "上一部") { step(-1) }
                    controlButton(playing ? "pause.fill" : "play.fill", label: playing ? "暂停" : "继续") {
                        togglePlaying()
                    }
                    controlButton("forward.fill", label: "下一部") { step(1) }
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 4)
                    controlButton("ticket", label: isFlipped ? "翻回海报" : "查看票根", active: isFlipped) {
                        toggleFlip()
                    }
                    controlButton("shuffle", label: shuffled ? "按顺序" : "随机", active: shuffled) {
                        toggleShuffle()
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .coverFlowGlass(circle: false)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.container, edges: .horizontal)
        }
        .foregroundStyle(.white)
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .animation(.easeInOut(duration: 0.28), value: controlsVisible)
    }

    private func controlButton(
        _ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            showControls()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Palette.amber : .white)
                .frame(width: 36, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 动作

    private func step(_ delta: Int) {
        guard !order.isEmpty else { return }
        let next = (index + delta + order.count) % order.count
        refreshRate.animate(.spring(response: reduceMotion ? 0.25 : 0.56, dampingFraction: 0.86)) {
            isFlipped = false
            index = next
        }
    }

    private func jump(to target: Int) {
        guard order.indices.contains(target) else { return }
        refreshRate.animate(.spring(response: reduceMotion ? 0.25 : 0.48, dampingFraction: 0.85)) {
            isFlipped = false
            index = target
        }
    }

    private func toggleFlip() {
        refreshRate.animate(.spring(response: reduceMotion ? 0.2 : 0.52, dampingFraction: 0.82)) {
            isFlipped.toggle()
        }
    }

    private func togglePlaying() {
        playing.toggle()
        if playing && isFlipped {
            refreshRate.animate(.spring(response: 0.42, dampingFraction: 0.85)) {
                isFlipped = false
            }
        }
        if controlsVisible { controlsToken += 1 }
    }

    private func toggleShuffle() {
        guard let record = current else { return }
        shuffled.toggle()
        refreshRate.animate(.spring(response: 0.46, dampingFraction: 0.85)) {
            isFlipped = false
            if shuffled {
                order = [record] + screening.records.filter { $0.id != record.id }.shuffled()
                index = 0
            } else {
                order = screening.records
                index = order.firstIndex { $0.id == record.id } ?? 0
            }
        }
    }

    private func showControls() {
        controlsVisible = true
        controlsToken += 1
    }

    /// 预加载当前居中电影前后各 4 部的海报，确保两侧翼展海报滑动时清晰不闪白
    private func prefetchAround(_ center: Int) {
        guard !order.isEmpty else { return }
        let low = max(0, center - 4)
        let high = min(order.count - 1, center + 4)
        let paths = (low...high).compactMap { store.library.poster(for: order[$0])?.poster }
        guard !paths.isEmpty else { return }
        Task {
            for path in paths {
                for size in ["w780", "w342"] {
                    if let url = PosterLoader.url(path, size: size) {
                        _ = await PosterLoader.shared.load(url)
                    }
                }
            }
        }
    }
}

// MARK: - 氛围背景

private struct CoverFlowBackdrop: View {
    let record: MovieRecord
    let match: PosterMatch?
    let size: CGSize

    var body: some View {
        PosterArt(path: match?.poster, title: record.title, size: "w342")
            .frame(width: size.width, height: size.height)
            .clipped()
            .blur(radius: 64, opaque: true)
            .scaleEffect(1.16)
            .overlay(Color.black.opacity(0.58))
            .overlay(
                LinearGradient(
                    colors: [.black.opacity(0.35), .clear, .black.opacity(0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                RadialGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    center: .center,
                    startRadius: min(size.width, size.height) * 0.22,
                    endRadius: max(size.width, size.height) * 0.78
                )
            )
    }
}

// MARK: - 单张可 3D 翻面的海报卡片（含地板镜面倒影）

private struct CoverFlowCard: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    let yearOrdinal: Int?
    let size: CGSize
    let flipAngle: Double
    let dimAmount: CGFloat
    let isCenter: Bool

    var body: some View {
        let reflectionHeight = (size.height * 0.22).rounded()
        VStack(spacing: 4) {
            FlippableCard(angle: flipAngle) {
                posterFront
            } back: {
                CoverFlowTicketBack(
                    record: record,
                    match: match,
                    ordinal: ordinal,
                    yearOrdinal: yearOrdinal,
                    size: size
                )
            }
            .frame(width: size.width, height: size.height)
            .overlay {
                if dimAmount > 0.001 {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(dimAmount))
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: .black.opacity(isCenter ? 0.68 : 0.45),
                radius: isCenter ? 32 : 16,
                y: isCenter ? 18 : 10
            )

            // 经典 Cover Flow 镜面地板倒影：背面使用轻量静态暗面，避免倒影里嵌套 ScrollView
            FlippableCard(angle: flipAngle) {
                posterFront
            } back: {
                reflectionBack
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(x: 1, y: -1)
            .frame(width: size.width, height: reflectionHeight, alignment: .top)
            .clipped()
            .blur(radius: 1.5)
            .mask {
                LinearGradient(
                    colors: [.white.opacity(isCenter ? 0.28 : 0.16), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
        }
    }

    private var posterFront: some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                PosterArt(path: match?.poster, title: record.title, size: "w780")
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(isCenter ? 0.22 : 0.12), lineWidth: 1)
            )
    }

    private var reflectionBack: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(red: 0.11, green: 0.10, blue: 0.09))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            )
            .frame(width: size.width, height: size.height)
    }
}

/// 动画驱动的 3D 双面卡片：在 90° 处无缝切换正反面，反面自动镜像回正，绝不出现镜像文字或闪烁
private struct FlippableCard<Front: View, Back: View>: View, Animatable {
    var angle: Double
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let normalized = angle.truncatingRemainder(dividingBy: 360)
        let showingBack = normalized >= 90 && normalized < 270
        ZStack {
            if showingBack {
                back()
                    .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
            } else {
                front()
            }
        }
        .rotation3DEffect(
            .degrees(angle),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.45
        )
    }
}

// MARK: - 背面票根卡片（点中央海报 3D 翻面展示）

private struct CoverFlowTicketBack: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    let yearOrdinal: Int?
    let size: CGSize

    var body: some View {
        let compact = size.height < 280
        VStack(alignment: .leading, spacing: 0) {
            // 顶部序号与翻转提示
            HStack(alignment: .center) {
                Text(verbatim: eyebrow)
                    .font(.system(size: compact ? 9.5 : 10.5, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Palette.amber)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))
            }

            Text(record.title)
                .font(.system(size: compact ? 16 : 19, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.top, compact ? 6 : 8)

            if let caption = record.tmdbCaption(match) {
                Text(verbatim: caption)
                    .font(.system(size: compact ? 10.5 : 11.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .padding(.top, 2)
            }

            Rectangle()
                .fill(Palette.amber.opacity(0.75))
                .frame(width: 28, height: 1.5)
                .padding(.vertical, compact ? 8 : 11)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                    metaRow("日期", RecordDate.full(record.date), mono: true)
                    if !record.cinema.isEmpty {
                        metaRow("影院", record.cinema)
                    }
                    if !record.placeLine.isEmpty {
                        metaRow("场次", record.placeLine)
                    }
                    if record.hallTag != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("特效厅").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                            FormatTags(record: record, look: .tinted, fontSize: 10, parts: [.hall])
                        }
                    }
                    if !record.formatTag.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("制式").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                            FormatTags(record: record, look: .tinted, fontSize: 10, parts: [.film, .sound])
                        }
                    }
                    if record.price != nil {
                        metaRow("票价", formatPrice(record.price, currency: record.currency), mono: true)
                    }
                    if let note = record.note, !note.isEmpty {
                        metaRow("备注", note, lineLimit: 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .highRefreshWhileScrolling()

            Spacer(minLength: 8)

            // 底部撕票虚线 + 装饰条码
            Perforation()
                .padding(.bottom, compact ? 8 : 10)

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Barcode(seed: ticketNumber(for: record.id), unit: 0.45)
                        .frame(width: max(60, size.width * 0.48), height: compact ? 16 : 22)
                        .foregroundStyle(.white.opacity(0.78))
                    Text(verbatim: String(format: "%08ld", ticketNumber(for: record.id)))
                        .font(Typeface.mono(8.5))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 4)
                Text("轻点翻回")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
            }
        }
        .padding(compact ? 14 : 18)
        .frame(width: size.width, height: size.height)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.11, green: 0.10, blue: 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
    }

    private func metaRow(_ label: String, _ value: String, mono: Bool = false, lineLimit: Int = 2) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            Text(verbatim: value)
                .font(mono ? Typeface.mono(11.5, weight: .medium) : .system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(lineLimit)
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
        return parts.isEmpty ? "观影票根" : parts.joined(separator: " · ")
    }
}

// MARK: - 底部居中电影字幕

private struct CoverFlowCaption: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    let yearOrdinal: Int?
    let landscape: Bool

    var body: some View {
        VStack(spacing: landscape ? 4 : 6) {
            Text(verbatim: eyebrow)
                .eyebrow(Palette.amber)

            Text(record.title)
                .font(.system(size: landscape ? 21 : 24, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            let subtitle = [RecordDate.full(record.date), record.cinema]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            if !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.system(size: landscape ? 12.5 : 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if !record.formatTags.isEmpty {
                FormatTags(record: record, fontSize: landscape ? 10.5 : 11)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: landscape ? 560 : 340)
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

// MARK: - 经典 Cover Flow 底部快速穿梭滑块

private struct CoverFlowScrubber: View {
    let position: CGFloat
    let count: Int
    let isScrubbing: Bool
    let onScrub: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let thumbW: CGFloat = isScrubbing ? 30 : 22
            let trackSpan = max(width - thumbW, 1)
            let fraction = count > 1 ? min(max(position / CGFloat(count - 1), 0), 1) : 0

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(height: 3.5)

                Capsule()
                    .fill(Palette.amber.opacity(0.9))
                    .frame(width: thumbW, height: isScrubbing ? 6.5 : 5)
                    .shadow(color: Palette.amber.opacity(0.45), radius: isScrubbing ? 8 : 3)
                    .offset(x: trackSpan * fraction)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let clampedX = min(max(value.location.x - thumbW / 2, 0), trackSpan)
                        let f = clampedX / trackSpan
                        onScrub(f * CGFloat(count - 1))
                    }
                    .onEnded { value in
                        let clampedX = min(max(value.location.x - thumbW / 2, 0), trackSpan)
                        let f = clampedX / trackSpan
                        onEnd(f * CGFloat(count - 1))
                    }
            )
        }
        .frame(height: 18)
    }
}

private extension View {
    @ViewBuilder
    func coverFlowGlass(circle: Bool) -> some View {
        if #available(iOS 26.0, *) {
            if circle {
                self.glassEffect(.regular.interactive(), in: .circle)
            } else {
                self.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            if circle {
                self.background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
            } else {
                self.background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
            }
        }
    }
}
