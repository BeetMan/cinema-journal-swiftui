import SwiftUI

/// 首页右侧的时间轴：滑动时出现一个写着年份的小标签；按住它上下拖，按月份快速跳转。
/// 拖动时右边列出各年的刻度，手指左边的气泡显示跳到了哪年哪月。停下一会儿自动隐去，不挡海报
struct TimeScrubber: View {
    let feed: HomeFeed
    let tracker: FeedTracker
    let jump: (TimeMark) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// 拖动中手指的位置（0…1）；没在拖为 nil
    @State private var dragPosition: Double?
    @State private var dragMark: TimeMark?
    @State private var hideTask: Task<Void, Never>?

    private let handleHeight: CGFloat = 30
    private let space = "timeScrubber"

    private var dragging: Bool { dragPosition != nil }
    /// 刊头还露在顶上时不出来：宽屏下标签正好压在「座城市」上，会抢走点按。
    /// 往下滑过刊头就出现；拖到顶的那一下照常显示，松手再隐去
    private var atTop: Bool { tracker.topRowID == nil || tracker.topRowID == HomeFeed.topID }
    private var visible: Bool { dragging || (shown && !atTop) }

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.height - handleHeight, 1)
            let y = ((dragPosition ?? restingPosition) * travel).rounded()
            ZStack(alignment: .topTrailing) {
                if dragging {
                    ticks(travel: travel)
                        .transition(.opacity)
                }
                handle
                    .offset(y: y)
                    .gesture(drag(travel: travel))
                    .allowsHitTesting(visible)
                if let dragMark {
                    bubble("\(dragMark.year) 年 \(dragMark.month) 月")
                        .offset(y: y)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .modifier(MotionRefresh(active: dragging))
        .coordinateSpace(name: space)
        .opacity(visible ? 1 : 0)
        // 滑回顶上时淡出，不要一下子消失
        .animation(.easeOut(duration: 0.2), value: atTop)
        .sensoryFeedback(.selection, trigger: dragMark)
        // 刚打开时第一次报告顶部那行不算滑动
        .onChange(of: tracker.topRowID) { old, _ in
            if old != nil { reveal() }
        }
        .accessibilityElement()
        .accessibilityLabel("时间轴")
        .accessibilityValue(Text(verbatim: currentYear.map { "\($0) 年" } ?? ""))
        .accessibilityAdjustableAction { direction in
            stepYear(direction == .increment ? 1 : -1)
        }
        .modifier(TimeScrubberTransitionHide())
    }

    /// 列表到底时停在最下面、写最早那一年；否则跟着顶部那一行
    private var restingPosition: Double {
        tracker.atBottom ? 1 : feed.position(of: tracker.topRowID)
    }

    private var currentYear: Int? {
        tracker.atBottom ? feed.lastYear : feed.year(of: tracker.topRowID)
    }

    // MARK: - 部件

    /// 平时是写着年份的小标签，拖动时收成一个把手
    private var handle: some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .bold))
            if !dragging, let currentYear {
                Text(verbatim: String(currentYear))
                    .font(Typeface.mono(12, weight: .semibold))
            }
        }
        .padding(.horizontal, dragging ? 0 : 11)
        .frame(minWidth: handleHeight, minHeight: handleHeight, maxHeight: handleHeight)
        .foregroundStyle(dragging ? Color.black.opacity(0.85) : Palette.ink)
        .background(dragging ? Palette.amber : Palette.surface.opacity(0.95), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: dragging ? 0 : 1))
        .background {
            ShadowPathBackground(cornerRadius: 0, opacity: 0.18, radius: 8, y: 3, isCapsule: true)
        }
        // 手指比标签粗：四周多留一圈也算按到
        .contentShape(Capsule().inset(by: -10))
        .padding(.trailing, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dragging)
    }

    /// 手指左边的气泡：跳到的年月
    private func bubble(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 15, weight: .semibold))
            .monospacedDigit()
            .padding(.horizontal, 14)
            .frame(height: 36)
            .foregroundStyle(Color.black.opacity(0.85))
            .background(Palette.amber, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .offset(y: (handleHeight - 36) / 2)
            .padding(.trailing, 8 + handleHeight + 14)
            .allowsHitTesting(false)
    }

    /// 各年的刻度；年份挨得太近的跳过，免得叠在一起
    private func ticks(travel: CGFloat) -> some View {
        var lastY = -CGFloat.infinity
        let marks = feed.yearMarks.filter { mark in
            let y = mark.position * travel
            guard y - lastY >= 24 else { return false }
            lastY = y
            return true
        }
        return ZStack(alignment: .topTrailing) {
            ForEach(marks) { mark in
                Text(verbatim: String(mark.year))
                    .font(Typeface.mono(11, weight: .medium))
                    .foregroundStyle(Palette.ink.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .frame(height: handleHeight)
                    .offset(y: (mark.position * travel).rounded())
            }
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
    }

    // MARK: - 拖动

    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
            .onChanged { value in
                hideTask?.cancel()
                let position = min(max((value.location.y - handleHeight / 2) / travel, 0), 1)
                if dragging {
                    dragPosition = position
                } else {
                    withAnimation(.easeOut(duration: 0.15)) { dragPosition = position }
                }
                guard let mark = feed.nearestMark(to: position), mark != dragMark else { return }
                withAnimation(dragMark == nil ? .easeOut(duration: 0.15) : nil) { dragMark = mark }
                jump(mark)
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    dragPosition = nil
                    dragMark = nil
                }
                scheduleHide()
            }
    }

    /// 旁白：上下轻扫换一年
    private func stepYear(_ step: Int) {
        let years = feed.yearMarks
        guard !years.isEmpty else { return }
        let i = years.firstIndex { $0.year == currentYear } ?? 0
        // 列表从新到旧，「增加」往更早的年份走
        jump(years[min(max(i + step, 0), years.count - 1)])
    }

    // MARK: - 出现与隐去

    private func reveal() {
        if !shown { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            // 停下后留一会儿，来得及伸手去按
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, dragPosition == nil else { return }
            withAnimation(.easeIn(duration: 0.35)) { shown = false }
        }
    }
}

/// 打开详情期间立即隐藏时间轴，避免浮标在详情背后继续占用合成与离屏资源。
private struct TimeScrubberTransitionHide: ViewModifier {
    @Environment(TicketTransitionController.self) private var transition: TicketTransitionController?

    func body(content: Content) -> some View {
        let hidden = transition?.isActive == true
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
    }
}
