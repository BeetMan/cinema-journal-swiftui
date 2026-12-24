import SwiftUI
import UIKit
import Observation
import MovieTrackerCore

/// 详情页的进入转场方式
enum DetailTransitionStyle: Hashable {
    /// 系统原生缩放转场（主卡、搜索、影院页）
    case zoom
    /// 同视图树一镜到底转场（票根撕开 / 海报墙直飞）
    case heroOverlay
}

/// 首页来源卡片的类型（用于决定进入是否撕票，以及进入/退出时的圆角形态）
struct HeroPosterTarget {
    let posterFrame: CGRect
    let cornerRadii: RectangleCornerRadii
}

/// 首页详情页统一一镜到底转场控制器：
/// 同时支持「票根沿虚线撕开 + 封面图飞入」与「海报墙封面图一镜到底飞入」，
/// 并提供与 ScrollView 零冲突的 1:1 下滑退出、左边缘右滑返回及封面图飞回原位动画。
@MainActor
@Observable
final class TicketTransitionController {
    enum Phase: Equatable {
        case entering
        case presented
        /// 入场中途返回，沿用正在飞入的海报反向播放。
        case reversing
        case dismissing
    }

    enum SourceKind {
        /// 票根卡片：先沿虚线撕开，再由左侧封面图飞入
        case ticketTear(cardFrame: CGRect, cardHeight: CGFloat, ordinal: Int?)
        /// 海报墙：封面图直接从网格格位一镜到底飞入
        case posterWall(cornerRadius: CGFloat)
    }

    struct Session: Identifiable {
        let id = UUID()
        let route: DetailRoute
        let record: MovieRecord
        let match: PosterMatch?
        let posterStartFrame: CGRect
        let startCornerRadii: RectangleCornerRadii
        let sourceKind: SourceKind
        let cachedPoster: UIImage?
    }

    struct DismissFlight {
        let record: MovieRecord
        let cachedPoster: UIImage?
        let startFrame: CGRect
        let endTarget: HeroPosterTarget
    }

    /// 悬浮顶栏固定内容高度（不含顶部安全区），保证起飞瞬间就能算出 0pt 精准落点
    static let overlayTopBarHeight: CGFloat = 52

    private(set) var session: Session?
    private(set) var phase: Phase = .entering
    private(set) var enterLaunched = false
    private(set) var targetPosterFrame: CGRect = .zero

    private(set) var dismissFlight: DismissFlight?

    /// 当前详情页纵向 ScrollView 是否在最顶部（供 UIKit 下滑手势判断何时接管）
    var detailScrollAtTop = true
    /// 位移和进度一起更新，只有随手指变化的视觉效果读取它。
    var drag = DismissDrag()

    /// 背后首页的景深收退程度（0 = 原尺寸，1 = 退后到背景层）
    var backgroundRecession: CGFloat {
        guard isActive, enterLaunched, !isClosing else { return 0 }
        return 1 - drag.progress
    }

    /// 首页可见条目（海报墙格子或票根卡片左侧封面）在窗口坐标系下的位置
    private var visibleTargets: [String: HeroPosterTarget] = [:]
    /// 详情页当前海报在窗口坐标系下的实时位置（含拖拽缩放后的实时坐标）
    @ObservationIgnored private var detailPosterFrames: [String: CGRect] = [:]

    private var alignmentFallbackTask: Task<Void, Never>?
    private var hasAlignedTarget = false
    private let vsync = NextVSync()

    var isActive: Bool { session != nil }
    var isClosing: Bool { phase == .reversing || phase == .dismissing }
    /// 松手确认返回后，剩余的飞回动画只负责显示，下一次触摸交给首页。
    var blocksHomeInteraction: Bool { isActive && !isClosing }
    var showsEntryOverlay: Bool { phase == .entering || phase == .reversing }

    /// 票根撕开进入阶段隐藏整张票根卡片（由撕票层接管）；退出飞回时保留票纸，仅隐藏封面位
    func hidesWholeTicketCard(for recordID: String) -> Bool {
        guard let session, showsEntryOverlay else { return false }
        if case .ticketTear = session.sourceKind {
            return session.record.id == recordID
        }
        return false
    }

    /// 飞行期间只画一张海报，首页和详情页在同一帧交接。
    func hidesPoster(for recordID: String) -> Bool {
        if showsEntryOverlay { return session?.record.id == recordID }
        return dismissFlight?.record.id == recordID
    }

    // MARK: - 坐标登记

    func registerTicketCard(_ cardFrame: CGRect, height: CGFloat, for recordID: String) {
        guard cardFrame.width > 0, cardFrame.height > 0 else { return }
        let posterW = TicketCard.posterWidth(for: height)
        let posterRect = CGRect(x: cardFrame.minX, y: cardFrame.minY, width: posterW, height: cardFrame.height)
        visibleTargets[recordID] = HeroPosterTarget(
            posterFrame: posterRect,
            cornerRadii: RectangleCornerRadii(topLeading: 16, bottomLeading: 16, bottomTrailing: 0, topTrailing: 0)
        )
    }

    func registerPosterTile(_ posterFrame: CGRect, cornerRadius: CGFloat = 9, for recordID: String) {
        guard posterFrame.width > 0, posterFrame.height > 0 else { return }
        visibleTargets[recordID] = HeroPosterTarget(
            posterFrame: posterFrame,
            cornerRadii: RectangleCornerRadii(
                topLeading: cornerRadius,
                bottomLeading: cornerRadius,
                bottomTrailing: cornerRadius,
                topTrailing: cornerRadius
            )
        )
    }

    func unregisterHomeTarget(for recordID: String) {
        visibleTargets.removeValue(forKey: recordID)
    }

    /// 详情页海报上报自己在窗口（.global）坐标系下的实时位置
    func reportDetailPosterFrame(_ frame: CGRect, for recordID: String) {
        guard blocksHomeInteraction, frame.width > 50, frame.height > 50 else { return }
        detailPosterFrames[recordID] = frame

        // 只有入场落点需要过滤未完成排版的坐标。滚动、翻页和拖动后的返程必须用实际位置。
        guard phase == .entering, !enterLaunched, session?.record.id == recordID,
              drag.progress == 0 else { return }
        let safe = Self.windowSafeAreaInsets()
        let hasTrailingRail = safe.trailing >= 44 && safe.top < 36
        let minExpectedY: CGFloat = hasTrailingRail ? 36 : (safe.top + Self.overlayTopBarHeight - 2)
        // 过滤未完成安全区排版时的异常顶部坐标与横向分页屏外坐标
        guard frame.minY >= minExpectedY else { return }
        let screenWidth = Self.windowBounds().width
        if screenWidth > 0 {
            guard frame.minX >= -20, frame.maxX <= screenWidth + 20 else { return }
        }
        targetPosterFrame = frame
        if !hasAlignedTarget {
            hasAlignedTarget = true
            alignmentFallbackTask?.cancel()
            launchEnterOnNextVSync()
        }
    }

    // MARK: - 进入与退出

    /// 从票根卡片进入：沿虚线撕开 + 左侧封面图一镜到底
    func presentFromTicket(
        record: MovieRecord,
        match: PosterMatch?,
        ordinal: Int?,
        cardFrame: CGRect,
        cardHeight: CGFloat,
        sourceID: String
    ) {
        let posterW = TicketCard.posterWidth(for: cardHeight)
        let posterStart = CGRect(x: cardFrame.minX, y: cardFrame.minY, width: posterW, height: cardFrame.height)
        let startRadii = RectangleCornerRadii(topLeading: 16, bottomLeading: 16, bottomTrailing: 0, topTrailing: 0)

        let haptic = UIImpactFeedbackGenerator(style: .medium)
        haptic.prepare()
        haptic.impactOccurred(intensity: 0.8)

        startSession(
            record: record,
            match: match,
            sourceID: sourceID,
            posterStartFrame: posterStart,
            startCornerRadii: startRadii,
            sourceKind: .ticketTear(cardFrame: cardFrame, cardHeight: cardHeight, ordinal: ordinal)
        )
    }

    /// 从海报墙进入：封面图直接一镜到底飞入详情页大海报位
    func presentFromPosterWall(
        record: MovieRecord,
        match: PosterMatch?,
        posterFrame: CGRect,
        cornerRadius: CGFloat = 9,
        sourceID: String
    ) {
        let startRadii = RectangleCornerRadii(
            topLeading: cornerRadius,
            bottomLeading: cornerRadius,
            bottomTrailing: cornerRadius,
            topTrailing: cornerRadius
        )
        startSession(
            record: record,
            match: match,
            sourceID: sourceID,
            posterStartFrame: posterFrame,
            startCornerRadii: startRadii,
            sourceKind: .posterWall(cornerRadius: cornerRadius)
        )
    }

    private func startSession(
        record: MovieRecord,
        match: PosterMatch?,
        sourceID: String,
        posterStartFrame: CGRect,
        startCornerRadii: RectangleCornerRadii,
        sourceKind: SourceKind
    ) {
        guard !blocksHomeInteraction else { return }
        if isClosing { dismissImmediately() }

        // 点开瞬间把当前点击格子的最新坐标同步进 visibleTargets，确保返回基准准确
        visibleTargets[record.id] = HeroPosterTarget(
            posterFrame: posterStartFrame,
            cornerRadii: startCornerRadii
        )

        let route = DetailRoute(recordID: record.id, sourceID: sourceID, scope: .all, transition: .heroOverlay)
        dismissFlight = nil
        enterLaunched = false
        hasAlignedTarget = false
        detailScrollAtTop = true
        drag = DismissDrag()
        targetPosterFrame = computeExactTargetPosterFrame()
        phase = .entering
        session = Session(
            route: route,
            record: record,
            match: match,
            posterStartFrame: posterStartFrame,
            startCornerRadii: startCornerRadii,
            sourceKind: sourceKind,
            cachedPoster: PosterLoader.shared.bestCachedImage(for: match?.poster)
        )

        // 兜底：若横向分页器在 120ms 内未上报屏内坐标，仍用预计算坐标启动，绝不卡死
        alignmentFallbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, self.phase == .entering, !self.hasAlignedTarget else { return }
            self.hasAlignedTarget = true
            self.launchEnterOnNextVSync()
        }
    }

    private func launchEnterOnNextVSync() {
        guard let id = session?.id, phase == .entering, !enterLaunched else { return }
        vsync.run { [weak self] in
            guard let self, self.session?.id == id, self.phase == .entering else { return }
            // 撕票和海报各自使用视图上的动画曲线，等最后一个动画落定再交给真实海报。
            withAnimation(nil, completionCriteria: .removed) {
                self.enterLaunched = true
            } completion: { [weak self] in
                guard self?.session?.id == id else { return }
                self?.finishEntering()
            }
        }
    }

    /// 翻页或向上滚动时，海报随内容一起走，不再停在入场落点。
    func finishEntering() {
        guard isActive, phase == .entering else { return }
        alignmentFallbackTask?.cancel()
        vsync.cancel()
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            enterLaunched = true
            phase = .presented
        }
    }

    /// 退出详情页（下滑退出、左边缘右滑返回或点返回按钮）
    func dismiss(record: MovieRecord?, match: PosterMatch?) {
        guard let session, !isClosing else { return }
        guard enterLaunched else {
            dismissImmediately()
            return
        }

        if phase == .entering, record?.id == session.record.id {
            launchDismiss(.reversing)
            return
        }

        // 翻页或滚动后，两端的海报都在屏幕上才飞回，否则随详情页淡出。
        let bounds = Self.windowBounds()
        let safe = Self.windowSafeAreaInsets()
        var flight: DismissFlight?
        if let record,
           let frame = detailPosterFrames[record.id], bounds.intersects(frame),
           let target = visibleTargets[record.id],
           target.posterFrame.width > 20, target.posterFrame.height > 20,
           target.posterFrame.maxY > safe.top + 16,
           target.posterFrame.minY < bounds.height - safe.bottom - 16,
           target.posterFrame.maxX > safe.leading + 10,
           target.posterFrame.minX < bounds.width - safe.trailing - 10 {
            flight = DismissFlight(
                record: record,
                cachedPoster: PosterLoader.shared.bestCachedImage(for: match?.poster),
                startFrame: frame,
                endTarget: target
            )
        }
        launchDismiss(.dismissing, flight: flight)
    }

    private func launchDismiss(_ phase: Phase, flight: DismissFlight? = nil) {
        guard let id = session?.id else { return }
        withAnimation(nil, completionCriteria: .logicallyComplete) {
            dismissFlight = flight
            self.phase = phase
        } completion: { [weak self] in
            guard let self, self.session?.id == id, self.isClosing else { return }
            self.dismissImmediately()
        }
    }

    /// 连续打开影片、删除记录或接收分享时，立即结束旧转场。
    func dismissImmediately() {
        alignmentFallbackTask?.cancel()
        vsync.cancel()
        detailPosterFrames.removeAll()
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            session = nil
            phase = .entering
            enterLaunched = false
            hasAlignedTarget = false
            dismissFlight = nil
            detailScrollAtTop = true
            drag = DismissDrag()
        }
    }

    /// 根据与 MovieDetailView 完全一致的布局常量预计算 0pt 精准落点
    private func computeExactTargetPosterFrame() -> CGRect {
        let bounds = Self.windowBounds()
        let safe = Self.windowSafeAreaInsets()
        let hasTrailingRail = safe.trailing >= 44 && safe.top < 36
        let usableWidth = bounds.width - safe.leading - safe.trailing
        let contentTop = hasTrailingRail ? 44 : (safe.top + Self.overlayTopBarHeight)
        // 与水平 SizeClass == .regular 对齐
        if usableWidth >= 700 {
            let containerW = min(usableWidth, 1000)
            let leftMargin = safe.leading + (usableWidth - containerW) / 2 + 40
            return CGRect(x: leftMargin, y: contentTop + 16 + 8, width: 320, height: 480)
        } else {
            let w: CGFloat = 210
            let h: CGFloat = 315
            return CGRect(x: safe.leading + (usableWidth - w) / 2, y: contentTop + 12, width: w, height: h)
        }
    }

    static func windowBounds() -> CGRect {
        activeKeyWindow()?.bounds ?? UIScreen.main.bounds
    }

    static func windowSafeAreaInsets() -> EdgeInsets {
        let i = activeKeyWindow()?.safeAreaInsets ?? .zero
        return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
    }

    private static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow
            ?? scenes.first?.keyWindow
    }
}

// MARK: - 交互式下滑退出 / 左边缘右滑返回手势（原生 UIPanGestureRecognizer，与滚动和翻页零冲突）

enum DismissDragMode: Equatable {
    case none
    case pullDown
    case edgeBack

    static func resolve(start: CGPoint, motion: CGSize, atTop: Bool) -> Self {
        if start.x <= 36, motion.width > abs(motion.height) * 1.15 {
            return .edgeBack
        }
        if (start.y <= 150 || atTop), motion.height > abs(motion.width) * 1.15 {
            return .pullDown
        }
        return .none
    }
}

struct DismissDrag: Equatable {
    let progress: CGFloat
    let offset: CGSize
    var scale: CGFloat { 1 - progress * 0.14 }

    init(translation: CGSize = .zero, mode: DismissDragMode = .none) {
        switch mode {
        case .pullDown:
            progress = min(max(translation.height / 280, 0), 1)
            offset = CGSize(width: translation.width * 0.35, height: max(0, translation.height * 0.85))
        case .edgeBack:
            progress = min(max(translation.width / 280, 0), 1)
            offset = CGSize(width: max(0, translation.width * 0.78), height: translation.height * 0.25)
        case .none:
            progress = 0
            offset = .zero
        }
    }
}

@available(iOS 18.0, *)
private struct InteractiveDismissGesture: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var canPullDown: () -> Bool
    var onChanged: (_ translation: CGSize, _ mode: DismissDragMode) -> Void
    var onEnded: (_ translation: CGSize, _ velocity: CGSize, _ mode: DismissDragMode) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled: Bool
        var canPullDown: () -> Bool
        var activeMode: DismissDragMode = .none
        private var start = CGPoint.zero

        init(enabled: Bool, canPullDown: @escaping () -> Bool) {
            self.enabled = enabled
            self.canPullDown = canPullDown
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled, gestureRecognizer.numberOfTouches == 0 else { return false }
            // UIPan 的 translation 不包含识别前的起步距离，边缘判断要用落指位置。
            start = touch.location(in: gestureRecognizer.view)
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }
            let v = pan.velocity(in: view)
            activeMode = .resolve(start: start, motion: CGSize(width: v.x, height: v.y), atTop: canPullDown())
            return activeMode != .none
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // 优先判断是否为顶部下滑或左缘右滑；若不是立即放行给 ScrollView 正常滚动/翻页
            enabled && (otherGestureRecognizer.view as? UIScrollView)?.panGestureRecognizer === otherGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(enabled: enabled, canPullDown: canPullDown)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.canPullDown = canPullDown
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let view = recognizer.view
        let t = recognizer.translation(in: view)
        let v = recognizer.velocity(in: view)
        let mode = context.coordinator.activeMode
        switch recognizer.state {
        case .began, .changed:
            onChanged(CGSize(width: t.x, height: t.y), mode)
        case .ended:
            onEnded(CGSize(width: t.x, height: t.y), CGSize(width: v.x, height: v.y), mode)
            context.coordinator.activeMode = .none
        case .cancelled, .failed:
            onEnded(.zero, .zero, .none)
            context.coordinator.activeMode = .none
        default:
            break
        }
    }
}

private struct InteractiveDismissModifier: ViewModifier {
    let controller: TicketTransitionController
    var onChanged: (_ translation: CGSize, _ mode: DismissDragMode) -> Void
    var onEnded: (_ translation: CGSize, _ velocity: CGSize, _ mode: DismissDragMode) -> Void
    @State private var initialMode: DismissDragMode?
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        let enabled = controller.blocksHomeInteraction
        gestures(on: content, enabled: enabled)
            .allowsHitTesting(enabled)
            .accessibilityHidden(!enabled)
    }

    @ViewBuilder
    private func gestures(on content: Content, enabled: Bool) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(
                InteractiveDismissGesture(
                    enabled: enabled,
                    canPullDown: { controller.detailScrollAtTop },
                    onChanged: onChanged,
                    onEnded: onEnded
                )
            )
        } else {
            // iOS 17 由 ScrollView 处理滚动。只在起手时判断一次，避免滚回顶部时顺带退出。
            content.simultaneousGesture(
                DragGesture()
                    .updating($dragging) { _, dragging, _ in dragging = true }
                    .onChanged { value in
                        guard enabled, initialMode == nil else { return }
                        initialMode = .resolve(start: value.startLocation, motion: value.translation, atTop: controller.detailScrollAtTop)
                    }
                    .onEnded { value in
                        defer { initialMode = nil }
                        guard enabled, initialMode == .pullDown else { return }
                        onEnded(value.translation, value.velocity, .pullDown)
                    }
            )
            .onChange(of: dragging) { _, dragging in
                if !dragging { initialMode = nil }
            }
        }
    }
}

// MARK: - 详情页同树呈现层（完整全屏画布 + 交互式下滑/侧滑 + 一镜到底进出）

struct TicketDetailOverlay: View {
    let controller: TicketTransitionController

    var body: some View {
        if let session = controller.session {
            TicketDetailPresenter(controller: controller, session: session)
                .id(session.id)
        }
    }
}

private struct TicketDetailPresenter: View {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session

    @Environment(MovieStore.self) private var store
    @State private var currentRecordID: String
    @State private var safeInsets: EdgeInsets = TicketTransitionController.windowSafeAreaInsets()

    init(controller: TicketTransitionController, session: TicketTransitionController.Session) {
        self.controller = controller
        self.session = session
        _currentRecordID = State(initialValue: session.record.id)
    }

    var body: some View {
        GeometryReader { fullGeo in
            // 若 SwiftUI 在 ignoresSafeArea 内已清零安全区则补足状态栏高度；若系统仍传递了安全区则不重复叠加
            let effectiveSafeInsets = EdgeInsets(
                top: max(0, safeInsets.top - fullGeo.safeAreaInsets.top),
                leading: max(0, safeInsets.leading - fullGeo.safeAreaInsets.leading),
                bottom: max(0, safeInsets.bottom - fullGeo.safeAreaInsets.bottom),
                trailing: max(0, safeInsets.trailing - fullGeo.safeAreaInsets.trailing)
            )

            ZStack(alignment: .topLeading) {
                MovieDetailPager(
                    route: session.route,
                    overlayController: controller,
                    overlaySafeInsets: effectiveSafeInsets,
                    onCurrentChange: { currentRecordID = $0 },
                    onScrollAtTopChange: { atTop in
                        controller.detailScrollAtTop = atTop
                        if !atTop { controller.finishEntering() }
                    },
                    onOverlayClose: { triggerDismiss() },
                    onDeleteClose: controller.dismissImmediately
                )
                .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                .modifier(DetailCardMotion(controller: controller))

                DetailPosterFlight(controller: controller, session: session)
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onAppear {
                safeInsets = TicketTransitionController.windowSafeAreaInsets()
            }
            .onChange(of: fullGeo.size) { _, _ in
                safeInsets = TicketTransitionController.windowSafeAreaInsets()
            }
        }
        .ignoresSafeArea()
        // 手势留在固定的全屏画布上，确认退出后让出整层触摸。
        .contentShape(Rectangle())
        .modifier(InteractiveDismissModifier(controller: controller, onChanged: updateDrag, onEnded: endDrag))
        .accessibilityAddTraits(.isModal)
    }

    private func updateDrag(_ translation: CGSize, _ mode: DismissDragMode) {
        guard !controller.isClosing else { return }
        controller.drag = DismissDrag(translation: translation, mode: mode)
    }

    private func endDrag(_ translation: CGSize, _ velocity: CGSize, _ mode: DismissDragMode) {
        guard !controller.isClosing else { return }
        let shouldDismiss = switch mode {
        case .pullDown: translation.height > 90 || velocity.height > 550
        case .edgeBack: translation.width > 85 || velocity.width > 550
        case .none: false
        }
        if shouldDismiss {
            triggerDismiss()
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                controller.drag = DismissDrag()
            }
        }
    }

    private func triggerDismiss() {
        let library = store.library
        let rec = library.record(id: currentRecordID)
        let match = rec.flatMap { library.poster(for: $0) }
        controller.dismiss(record: rec, match: match)
    }
}

/// 海报起飞和落位只更新飞行层，不重新构建详情分页器。
private struct DetailPosterFlight: View {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session

    var body: some View {
        if controller.showsEntryOverlay {
            HeroEnterOverlay(
                session: session,
                launched: controller.enterLaunched && !controller.isClosing,
                targetPosterFrame: controller.targetPosterFrame,
                controller: controller
            )
        } else {
            PosterReturnOverlay(flight: controller.dismissFlight)
        }
    }
}

/// 手势只移动整张卡片，分页器和预加载的相邻页面保持原布局。
private struct DetailCardMotion: ViewModifier {
    let controller: TicketTransitionController

    func body(content: Content) -> some View {
        let drag = controller.drag
        let fadeOnly = controller.phase == .dismissing && controller.dismissFlight == nil
        let visible = controller.enterLaunched && !controller.isClosing
        let shape = RoundedRectangle(cornerRadius: min(drag.progress * 1.6, 1) * 38, style: .continuous)
        content
            .clipShape(shape)
            .background {
                // 阴影只取圆角轮廓，避免用整页文字、玻璃控件和海报绘制阴影。
                shape.fill(Palette.background)
                    .shadow(color: .black.opacity(min(drag.progress * 2, 0.3)), radius: 24, y: 12)
            }
            // 只改变画面，避免缩小卡片时分页器误以为相邻页面进入了可见区。
            .visualEffect { content, _ in
                content
                    .scaleEffect(fadeOnly ? 0.88 : drag.scale)
                    .offset(x: drag.offset.width, y: drag.offset.height + (fadeOnly ? 110 : 0))
                    .opacity(visible ? 1 : 0)
            }
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38).delay(0.03), value: controller.enterLaunched)
            .animation(.easeOut(duration: 0.22), value: controller.isClosing)
    }
}

// MARK: - 进入舞台：票根沿虚线撕开 / 海报墙直飞 + 纯 GPU 仿射变换一镜到底

private struct HeroEnterOverlay: View {
    let session: TicketTransitionController.Session
    let launched: Bool
    let targetPosterFrame: CGRect
    let controller: TicketTransitionController

    private var isTicketTear: Bool {
        if case .ticketTear = session.sourceKind { return true }
        return false
    }

    var body: some View {
        GeometryReader { ownGeo in
            let origin = ownGeo.frame(in: .global).origin
            let startRect = session.posterStartFrame.offsetBy(dx: -origin.x, dy: -origin.y)
            let endRect = targetPosterFrame.offsetBy(dx: -origin.x, dy: -origin.y)

            let baseW = max(endRect.width, 1)
            let baseH = max(endRect.height, 1)
            let startScaleX = startRect.width / baseW
            let startScaleY = startRect.height / baseH
            let scaleAvg = max((startScaleX + startScaleY) / 2, 0.01)

            // 固定使用目标尺寸渲染一次纹理，起飞时用纯 GPU scaleEffect + position 驱动，避免逐帧重算布局和阴影模糊
            let startUnscaledRadii = RectangleCornerRadii(
                topLeading: session.startCornerRadii.topLeading / scaleAvg,
                bottomLeading: session.startCornerRadii.bottomLeading / scaleAvg,
                bottomTrailing: session.startCornerRadii.bottomTrailing / scaleAvg,
                topTrailing: session.startCornerRadii.topTrailing / scaleAvg
            )
            let endRadii = RectangleCornerRadii(topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14)
            let posterShape = UnevenRoundedRectangle(cornerRadii: launched ? endRadii : startUnscaledRadii, style: .continuous)
            let flightCurve: Animation = isTicketTear
                ? .spring(response: 0.44, dampingFraction: 0.90).delay(0.04)
                : .spring(response: 0.42, dampingFraction: 0.90)

            ZStack(alignment: .topLeading) {
                // 若来自票根卡片，渲染沿虚线撕裂的左右票纸（全走 GPU 纹理缓存）
                if case let .ticketTear(rawCardFrame, cardHeight, ordinal) = session.sourceKind {
                    ticketTearPaper(
                        cardRect: rawCardFrame.offsetBy(dx: -origin.x, dy: -origin.y),
                        cardHeight: cardHeight,
                        ordinal: ordinal
                    )
                }

                // 封面图一镜到底：单层纯 GPU 缩放位移 + 固定半径阴影透明度过渡，无底板漏角、无闪烁
                StaticPosterView(image: session.cachedPoster, title: session.record.title)
                    .frame(width: baseW, height: baseH)
                    .clipped()
                    .drawingGroup()
                    .overlay(alignment: isTicketTear ? .topLeading : .topTrailing) {
                        if session.record.isUpcoming {
                            Text("待看")
                                .font(.system(size: 10 / scaleAvg, weight: .bold))
                                .padding(.horizontal, 6 / scaleAvg)
                                .padding(.vertical, 3 / scaleAvg)
                                .background(Palette.amber, in: Capsule())
                                .foregroundStyle(.black.opacity(0.85))
                                .padding((isTicketTear ? 8 : 6) / scaleAvg)
                                .opacity(launched ? 0 : 1)
                        }
                    }
                    .clipShape(posterShape)
                    .overlay(
                        posterShape.strokeBorder(.white.opacity(launched ? 0.1 : 0), lineWidth: 1)
                    )
                    .shadow(
                        color: .black.opacity(launched ? 0.45 : (isTicketTear ? 0 : 0.16)),
                        radius: 26,
                        y: launched ? 16 : 5
                    )
                    .scaleEffect(x: launched ? 1 : startScaleX, y: launched ? 1 : startScaleY)
                    .position(
                        x: launched ? endRect.midX : startRect.midX,
                        y: launched ? endRect.midY : startRect.midY
                    )
                    // 入场中途下拉时，飞行中的海报与详情页共用同一个缩放中心和位移。
                    .scaleEffect(launched ? controller.drag.scale : 1)
                    .offset(launched ? controller.drag.offset : .zero)
                    .animation(flightCurve, value: launched)
            }
        }
    }

    @ViewBuilder
    private func ticketTearPaper(cardRect: CGRect, cardHeight: CGFloat, ordinal: Int?) -> some View {
        let stubWidth = TicketCard.stubWidth(for: cardHeight)
        let posterWidth = TicketCard.posterWidth(for: cardHeight)
        let bodyWidth = max(cardRect.width - stubWidth, posterWidth + 1)
        let card = TicketCard(
            record: session.record,
            match: session.match,
            ordinal: ordinal,
            height: cardHeight
        )
        let bodyShape = TicketBodyHalfShape(notchRadius: 9, cornerRadius: 16, toothDepth: 2)
        let stubShape = TicketStubHalfShape(notchRadius: 9, cornerRadius: 16, toothDepth: 2)

        // 左半正券纸面（首帧与原票根阴影一致，柔和指数缓出淡去）
        HStack(spacing: 0) {
            Color.clear.frame(width: posterWidth)
            card.detailsPanel
        }
        .frame(width: bodyWidth, height: cardRect.height)
        .background(Palette.surface)
        .clipShape(bodyShape)
        .overlay(bodyShape.stroke(Palette.hairline, lineWidth: 1))
        .drawingGroup()
        .shadow(color: .black.opacity(0.12), radius: 14, y: 7)
        .rotationEffect(.degrees(launched ? -2.8 : 0), anchor: .bottomLeading)
        .offset(x: launched ? -18 : 0, y: launched ? 8 : 0)
        .opacity(launched ? 0 : 1)
        .position(x: cardRect.minX + bodyWidth / 2, y: cardRect.midY)
        .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.28).delay(0.04), value: launched)

        // 右半存根（首帧与原票根完全重合，撕开后快撕长柔飘落）
        card.stubContent
            .frame(width: stubWidth, height: cardRect.height)
            .background(Palette.surface)
            .clipShape(stubShape)
            .overlay(stubShape.stroke(Palette.hairline, lineWidth: 1))
            .drawingGroup()
            .shadow(color: .black.opacity(0.12), radius: 14, x: launched ? 4 : 0, y: launched ? 10 : 7)
            .rotation3DEffect(
                .degrees(launched ? -18 : 0),
                axis: (x: 0.15, y: 1, z: 0),
                anchor: .bottomLeading,
                perspective: 0.5
            )
            .rotationEffect(.degrees(launched ? 28 : 0), anchor: .bottomLeading)
            .offset(x: launched ? 90 : 0, y: launched ? 46 : 0)
            .opacity(launched ? 0 : 1)
            .position(x: cardRect.maxX - stubWidth / 2, y: cardRect.midY)
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.46), value: launched)

        // 原打孔虚线随撕裂退场
        VerticalPerforation()
            .frame(height: max(cardRect.height - 28, 10))
            .position(x: cardRect.maxX - stubWidth, y: cardRect.midY)
            .opacity(launched ? 0 : 1)
            .animation(.easeOut(duration: 0.08), value: launched)
    }
}

// MARK: - 退出舞台：封面图纯 GPU 仿射变换一镜到底飞回首页格位 / 票根

private struct PosterReturnOverlay: View {
    let flight: TicketTransitionController.DismissFlight?

    var body: some View {
        GeometryReader { geo in
            if let flight {
                StaticPosterView(image: flight.cachedPoster, title: flight.record.title)
                    .frame(width: flight.startFrame.width, height: flight.startFrame.height)
                    .clipped()
                    .drawingGroup()
                    .transition(PosterReturnTransition(
                        start: flight.startFrame,
                        target: flight.endTarget,
                        origin: geo.frame(in: .global).origin
                    ))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.9), value: flight?.record.id)
    }
}

/// 插入时从手指松开的位置飞回，和详情淡出共用同一帧。
private struct PosterReturnTransition: Transition {
    let start: CGRect
    let target: HeroPosterTarget
    let origin: CGPoint

    func body(content: Content, phase: TransitionPhase) -> some View {
        let arrived = phase.isIdentity
        let end = target.posterFrame
        let scaleX = end.width / start.width
        let scaleY = end.height / start.height
        let scale = (scaleX + scaleY) / 2
        let radii = target.cornerRadii
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: arrived ? radii.topLeading / scale : 14,
            bottomLeadingRadius: arrived ? radii.bottomLeading / scale : 14,
            bottomTrailingRadius: arrived ? radii.bottomTrailing / scale : 14,
            topTrailingRadius: arrived ? radii.topTrailing / scale : 14,
            style: .continuous
        )
        let rect = arrived ? end : start
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(arrived ? 0 : 0.1), lineWidth: 1))
            .shadow(
                color: .black.opacity(arrived ? (radii.topTrailing == 0 ? 0 : 0.16) : 0.45),
                radius: 26,
                y: arrived ? 5 : 16
            )
            .scaleEffect(x: arrived ? scaleX : 1, y: arrived ? scaleY : 1)
            .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
    }
}

/// 飞行中的纯静态海报（避免转场中途异步加载/切换图片导致闪烁）
private struct StaticPosterView: View {
    let image: UIImage?
    let title: String

    var body: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            TypographicPoster(title: title)
        }
    }
}

/// 等待当前帧提交给 CoreAnimation 后的下一个垂直同步信号，
/// 确保首帧起始状态真正上屏后再开启动画，避免起止状态被 SwiftUI 合并跳变。
@MainActor
private final class NextVSync {
    private var link: CADisplayLink?
    private var handler: (() -> Void)?
    private var ticks = 0

    func run(_ action: @escaping () -> Void) {
        cancel()
        handler = action
        ticks = 0
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step() {
        ticks += 1
        guard ticks >= 2 else { return }
        let action = handler
        cancel()
        action?()
    }

    func cancel() {
        link?.invalidate()
        link = nil
        handler = nil
    }
}

// MARK: - 撕裂后的左右票纸轮廓（含半圆缺口与细密齿孔边）

/// 左半正券轮廓：左侧圆角，右侧上下四分之一缺口 + 齿孔撕裂边
struct TicketBodyHalfShape: Shape {
    var notchRadius: CGFloat = 9
    var cornerRadius: CGFloat = 16
    var toothDepth: CGFloat = 2

    func path(in rect: CGRect) -> Path {
        let r = cornerRadius
        let n = notchRadius
        let topNotchEnd = rect.minY + n
        let bottomNotchStart = rect.maxY - n

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - n, y: rect.minY))
        p.addArc(
            center: CGPoint(x: rect.maxX, y: rect.minY),
            radius: n,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        let edgeHeight = max(bottomNotchStart - topNotchEnd, 0)
        let toothCount = max(Int((edgeHeight / 6).rounded()), 1)
        let step = edgeHeight / CGFloat(toothCount)
        for i in 0..<toothCount {
            let y0 = topNotchEnd + CGFloat(i) * step
            let yMid = y0 + step * 0.5
            let y1 = y0 + step
            p.addLine(to: CGPoint(x: rect.maxX - toothDepth, y: yMid))
            p.addLine(to: CGPoint(x: rect.maxX, y: y1))
        }
        p.addArc(
            center: CGPoint(x: rect.maxX, y: rect.maxY),
            radius: n,
            startAngle: .degrees(270),
            endAngle: .degrees(180),
            clockwise: true
        )
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

/// 右半存根轮廓：右侧圆角，左侧上下四分之一缺口 + 互补齿孔撕裂边
struct TicketStubHalfShape: Shape {
    var notchRadius: CGFloat = 9
    var cornerRadius: CGFloat = 16
    var toothDepth: CGFloat = 2

    func path(in rect: CGRect) -> Path {
        let r = cornerRadius
        let n = notchRadius
        let topNotchEnd = rect.minY + n
        let bottomNotchStart = rect.maxY - n

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + n, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX + n, y: rect.maxY))
        p.addArc(
            center: CGPoint(x: rect.minX, y: rect.maxY),
            radius: n,
            startAngle: .degrees(0),
            endAngle: .degrees(270),
            clockwise: true
        )
        let edgeHeight = max(bottomNotchStart - topNotchEnd, 0)
        let toothCount = max(Int((edgeHeight / 6).rounded()), 1)
        let step = edgeHeight / CGFloat(toothCount)
        for i in stride(from: toothCount - 1, through: 0, by: -1) {
            let y1 = topNotchEnd + CGFloat(i + 1) * step
            let yMid = y1 - step * 0.5
            let y0 = topNotchEnd + CGFloat(i) * step
            p.addLine(to: CGPoint(x: rect.minX + toothDepth, y: yMid))
            p.addLine(to: CGPoint(x: rect.minX, y: y0))
        }
        p.addArc(
            center: CGPoint(x: rect.minX, y: rect.minY),
            radius: n,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        p.closeSubpath()
        return p
    }
}
