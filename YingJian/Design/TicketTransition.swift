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
        let match: PosterMatch?
        let cachedPoster: UIImage?
        let startFrame: CGRect
        let endTarget: HeroPosterTarget?
        let targetRecordID: String
    }

    /// 悬浮顶栏固定内容高度（不含顶部安全区），保证起飞瞬间就能算出 0pt 精准落点
    static let overlayTopBarHeight: CGFloat = 52

    private(set) var session: Session?
    private(set) var phase: Phase = .entering
    private(set) var enterLaunched = false
    private(set) var targetPosterFrame: CGRect = .zero

    private(set) var dismissFlight: DismissFlight?
    private(set) var dismissLaunched = false

    /// 当前详情页纵向 ScrollView 是否在最顶部（供 UIKit 下滑手势判断何时接管）
    var detailScrollAtTop = true
    /// 交互式拖拽退出的实时进度（0…1），驱动背后首页景深同步回弹
    var interactiveDismissProgress: CGFloat = 0

    /// 背后首页的景深收退程度（0 = 原尺寸，1 = 退后到背景层）
    var backgroundRecession: CGFloat {
        guard session != nil else { return 0 }
        switch phase {
        case .entering:
            return enterLaunched ? 1 : 0
        case .presented:
            return max(0, 1 - interactiveDismissProgress)
        case .dismissing:
            return dismissLaunched ? 0 : max(0, 1 - interactiveDismissProgress)
        }
    }

    /// 首页可见条目（海报墙格子或票根卡片左侧封面）在窗口坐标系下的位置
    private var visibleTargets: [String: HeroPosterTarget] = [:]
    /// 详情页当前海报在窗口坐标系下的实时位置（含拖拽缩放后的实时坐标）
    private var detailPosterFrames: [String: CGRect] = [:]

    private var settleTask: Task<Void, Never>?
    private var alignmentFallbackTask: Task<Void, Never>?
    private var hasAlignedTarget = false
    private let vsync = NextVSync()

    var isActive: Bool { session != nil }

    /// 票根撕开进入阶段隐藏整张票根卡片（由撕票层接管）；退出飞回时保留票纸，仅隐藏封面位
    func hidesWholeTicketCard(for recordID: String) -> Bool {
        guard let session, phase == .entering else { return false }
        if case .ticketTear = session.sourceKind {
            return session.record.id == recordID
        }
        return false
    }

    /// 首页对应条目的封面位暂时隐藏（进入/退出飞行中由飞行的封面图接管）
    func hidesHomePoster(for recordID: String) -> Bool {
        guard let session else { return false }
        if phase == .entering {
            return session.record.id == recordID
        }
        if phase == .dismissing, let flight = dismissFlight, flight.endTarget != nil {
            return flight.targetRecordID == recordID
        }
        return false
    }

    /// 详情页真实海报在封面图飞行期间隐藏，同帧原子交接（避免双层阴影叠暗）
    func hidesDetailPoster(for recordID: String) -> Bool {
        switch phase {
        case .entering:
            return session?.record.id == recordID
        case .presented:
            return false
        case .dismissing:
            return dismissFlight?.record.id == recordID && dismissFlight?.endTarget != nil
        }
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
    func reportDetailPosterFrame(_ frame: CGRect, for recordID: String, screenWidth: CGFloat) {
        guard frame.width > 50, frame.height > 50 else { return }
        let safe = Self.windowSafeAreaInsets()
        let hasTrailingRail = safe.trailing >= 44 && safe.top < 36
        let minExpectedY: CGFloat = hasTrailingRail ? 36 : (safe.top + Self.overlayTopBarHeight - 2)
        // 过滤未完成安全区排版时的异常顶部坐标与横向分页屏外坐标
        guard frame.minY >= minExpectedY else { return }
        if screenWidth > 0 {
            guard frame.minX >= -20, frame.maxX <= screenWidth + 20 else { return }
        }
        detailPosterFrames[recordID] = frame

        // 仅在起飞前锁定 0pt 精准落点，起飞后绝不在飞行途中突变终点
        if phase == .entering, !enterLaunched, session?.record.id == recordID {
            targetPosterFrame = frame
            if !hasAlignedTarget {
                hasAlignedTarget = true
                alignmentFallbackTask?.cancel()
                launchEnterOnNextVSync()
            }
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
        guard session == nil else { return }
        settleTask?.cancel()
        alignmentFallbackTask?.cancel()
        vsync.cancel()

        // 点开瞬间把当前点击格子的最新坐标同步进 visibleTargets，确保返回基准准确
        visibleTargets[record.id] = HeroPosterTarget(
            posterFrame: posterStartFrame,
            cornerRadii: startCornerRadii
        )

        let route = DetailRoute(recordID: record.id, sourceID: sourceID, scope: .all, transition: .heroOverlay)
        dismissFlight = nil
        dismissLaunched = false
        enterLaunched = false
        hasAlignedTarget = false
        detailScrollAtTop = true
        interactiveDismissProgress = 0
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
        guard let session, phase == .entering, !enterLaunched else { return }
        let isTicket: Bool = {
            if case .ticketTear = session.sourceKind { return true }
            return false
        }()

        // 等首帧真正提交到屏幕（下一垂直同步）后再翻转 enterLaunched
        vsync.run { [weak self] in
            guard let self, self.phase == .entering, !self.enterLaunched else { return }
            self.enterLaunched = true

            // 等弹簧完全收敛（速度归零、落点 0pt）后在同一个无动画事务中原子交接给真实海报
            let settleMs = isTicket ? 680 : 610
            self.settleTask?.cancel()
            self.settleTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(settleMs))
                guard !Task.isCancelled, let self, self.phase == .entering else { return }
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                withTransaction(tx) {
                    self.phase = .presented
                }
            }
        }
    }

    /// 退出详情页（下滑退出、左边缘右滑返回或点返回按钮）
    func dismiss(
        currentID: String?,
        record: MovieRecord?,
        match: PosterMatch?,
        animated: Bool = true
    ) {
        guard let session, phase != .dismissing else { return }
        settleTask?.cancel()
        alignmentFallbackTask?.cancel()
        vsync.cancel()

        guard animated else {
            finishDismiss()
            return
        }

        let targetID = currentID ?? session.record.id
        let activeRecord = record ?? session.record
        let activeMatch = match ?? session.match
        let bounds = Self.windowBounds()
        let safe = Self.windowSafeAreaInsets()

        // 严格校验当前影片在首页可见安全区内（防止误滑时间轴后向屏外或陈旧坐标飞去）
        var endTarget: HeroPosterTarget?
        if let candidate = visibleTargets[targetID],
           candidate.posterFrame.width > 20,
           candidate.posterFrame.height > 20,
           candidate.posterFrame.maxY > safe.top + 16,
           candidate.posterFrame.minY < bounds.height - safe.bottom - 16,
           candidate.posterFrame.maxX > safe.leading + 10,
           candidate.posterFrame.minX < bounds.width - safe.trailing - 10 {
            endTarget = candidate
        }

        let startFrame = detailPosterFrames[targetID] ?? targetPosterFrame

        dismissFlight = DismissFlight(
            record: activeRecord,
            match: activeMatch,
            cachedPoster: PosterLoader.shared.bestCachedImage(for: activeMatch?.poster),
            startFrame: startFrame,
            endTarget: endTarget,
            targetRecordID: targetID
        )
        dismissLaunched = false
        phase = .dismissing

        vsync.run { [weak self] in
            guard let self, self.phase == .dismissing, !self.dismissLaunched else { return }
            self.dismissLaunched = true

            let settleMs = endTarget != nil ? 450 : 270
            self.settleTask?.cancel()
            self.settleTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(settleMs))
                guard !Task.isCancelled, let self, self.phase == .dismissing else { return }
                self.finishDismiss()
            }
        }
    }

    private func finishDismiss() {
        alignmentFallbackTask?.cancel()
        vsync.cancel()
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            session = nil
            phase = .entering
            enterLaunched = false
            hasAlignedTarget = false
            dismissFlight = nil
            dismissLaunched = false
            detailScrollAtTop = true
            interactiveDismissProgress = 0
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

        init(enabled: Bool, canPullDown: @escaping () -> Bool) {
            self.enabled = enabled
            self.canPullDown = canPullDown
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }
            let v = pan.velocity(in: view)
            let loc = pan.location(in: view)

            // 1. 左侧边缘右滑返回（距左边缘 36pt 内且明显向右）
            if loc.x <= 36, v.x > 0, v.x > abs(v.y) * 1.15 {
                activeMode = .edgeBack
                return true
            }

            // 2. 顶部区域或纵向滚动条已在最顶部时明显下滑 → 1:1 交互式下滑退出
            let inTopArea = loc.y <= 150
            if (inTopArea || canPullDown()), v.y > 0, v.y > abs(v.x) * 1.15 {
                activeMode = .pullDown
                return true
            }

            activeMode = .none
            return false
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
            enabled && (otherGestureRecognizer is UIPanGestureRecognizer)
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
        case .ended, .cancelled, .failed:
            onEnded(CGSize(width: t.x, height: t.y), CGSize(width: v.x, height: v.y), mode)
            context.coordinator.activeMode = .none
        default:
            break
        }
    }
}

private struct InteractiveDismissModifier: ViewModifier {
    var enabled: Bool
    var canPullDown: () -> Bool
    var onChanged: (_ translation: CGSize, _ mode: DismissDragMode) -> Void
    var onEnded: (_ translation: CGSize, _ velocity: CGSize, _ mode: DismissDragMode) -> Void

    func body(content: Content) -> some View {
        // 绝不用 `if enabled` 包裹 content：否则 phase 切换时会改写结构性身份，导致整棵详情页被销毁重建！
        if #available(iOS 18.0, *) {
            content.gesture(
                InteractiveDismissGesture(
                    enabled: enabled,
                    canPullDown: canPullDown,
                    onChanged: onChanged,
                    onEnded: onEnded
                )
            )
        } else {
            content
        }
    }
}

// MARK: - 详情页同树呈现层（完整全屏画布 + 交互式下滑/侧滑 + 一镜到底进出）

struct TicketDetailPresenter: View {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session

    @Environment(MovieStore.self) private var store
    @State private var dragOffset: CGSize = .zero
    @State private var dragMode: DismissDragMode = .none
    @State private var currentRecordID: String
    @State private var safeInsets: EdgeInsets = TicketTransitionController.windowSafeAreaInsets()

    init(controller: TicketTransitionController, session: TicketTransitionController.Session) {
        self.controller = controller
        self.session = session
        _currentRecordID = State(initialValue: session.record.id)
    }

    private var dragDistance: CGFloat {
        switch dragMode {
        case .pullDown: max(0, dragOffset.height)
        case .edgeBack: max(0, dragOffset.width)
        case .none: 0
        }
    }

    private var dragProgress: CGFloat {
        min(max(dragDistance / 280, 0), 1)
    }

    private var cardCornerRadius: CGFloat {
        // 连续从 0 平滑变到 38，无任何阶跃跳变
        min(dragProgress * 1.6, 1) * 38
    }

    private var detailOpacity: Double {
        switch controller.phase {
        case .entering:
            return controller.enterLaunched ? 1 : 0
        case .presented:
            return 1
        case .dismissing:
            return controller.dismissLaunched ? 0 : 1
        }
    }

    private var detailScale: CGFloat {
        switch controller.phase {
        case .entering:
            return 1
        case .presented:
            return 1 - dragProgress * 0.14
        case .dismissing:
            if controller.dismissFlight?.endTarget != nil {
                return 1 - dragProgress * 0.14
            }
            return controller.dismissLaunched ? 0.88 : (1 - dragProgress * 0.14)
        }
    }

    private var detailTranslation: CGSize {
        let live: CGSize = switch dragMode {
        case .pullDown:
            CGSize(width: dragOffset.width * 0.35, height: max(0, dragOffset.height * 0.85))
        case .edgeBack:
            CGSize(width: max(0, dragOffset.width * 0.78), height: dragOffset.height * 0.25)
        case .none:
            .zero
        }
        if controller.phase == .dismissing,
           controller.dismissFlight?.endTarget == nil,
           controller.dismissLaunched {
            return CGSize(width: live.width, height: live.height + 110)
        }
        return live
    }

    private var topBarOpacity: Double {
        switch controller.phase {
        case .entering:
            // 由外层 detailOpacity 统一淡入，不做嵌套二次淡入避免闪烁
            return 1
        case .presented:
            return Double(max(0, 1 - dragProgress * 2.4))
        case .dismissing:
            return 0
        }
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
                // 1. 完整全屏画布（宽高始终为全屏，不存在安全区裁切导致的背景突然变小）
                MovieDetailPager(
                    route: session.route,
                    overlayController: controller,
                    overlaySafeInsets: effectiveSafeInsets,
                    overlayTopBarOpacity: topBarOpacity,
                    onCurrentChange: { currentRecordID = $0 },
                    onScrollAtTopChange: { controller.detailScrollAtTop = $0 },
                    onOverlayClose: { triggerDismiss() },
                    onDeleteClose: { controller.dismiss(currentID: currentRecordID, record: nil, match: nil, animated: false) }
                )
                .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
                .shadow(color: .black.opacity(dragProgress > 0.005 ? 0.3 : 0), radius: 24, y: 12)
                .scaleEffect(detailScale)
                .offset(x: detailTranslation.width, y: detailTranslation.height)
                .opacity(detailOpacity)
                .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38).delay(0.03), value: controller.enterLaunched)
                .animation(.easeOut(duration: 0.22), value: controller.dismissLaunched)
                .allowsHitTesting(controller.phase == .presented)
                .modifier(
                    InteractiveDismissModifier(
                        enabled: controller.phase == .presented,
                        canPullDown: { controller.detailScrollAtTop },
                        onChanged: { translation, mode in
                            dragMode = mode
                            dragOffset = translation
                            let dist: CGFloat = mode == .pullDown ? max(0, translation.height) : max(0, translation.width)
                            controller.interactiveDismissProgress = min(max(dist / 280, 0), 1)
                        },
                        onEnded: { translation, velocity, mode in
                            let shouldDismiss: Bool = switch mode {
                            case .pullDown:
                                translation.height > 90 || velocity.height > 550
                            case .edgeBack:
                                translation.width > 85 || velocity.width > 550
                            case .none:
                                false
                            }
                            if shouldDismiss {
                                triggerDismiss()
                            } else {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                                    dragOffset = .zero
                                    dragMode = .none
                                    controller.interactiveDismissProgress = 0
                                }
                            }
                        }
                    )
                )

                // 2. 进入动画：自带独立 GeometryReader 量取自身 .global 原点，彻底杜绝状态栏高度错位
                if controller.phase == .entering {
                    HeroEnterOverlay(
                        session: session,
                        launched: controller.enterLaunched,
                        targetPosterFrame: controller.targetPosterFrame
                    )
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .allowsHitTesting(false)
                }

                // 3. 退出动画：自带独立 GeometryReader 量取自身 .global 原点，确保 0pt 精准飞回
                if controller.phase == .dismissing,
                   let flight = controller.dismissFlight,
                   let endTarget = flight.endTarget {
                    PosterReturnOverlay(
                        flight: flight,
                        endTarget: endTarget,
                        launched: controller.dismissLaunched
                    )
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                safeInsets = TicketTransitionController.windowSafeAreaInsets()
            }
            .onChange(of: fullGeo.size) { _, _ in
                safeInsets = TicketTransitionController.windowSafeAreaInsets()
            }
        }
        .ignoresSafeArea()
    }

    private func triggerDismiss() {
        let library = store.library
        let rec = library.record(id: currentRecordID)
        let match = rec.flatMap { library.poster(for: $0) }
        controller.dismiss(currentID: currentRecordID, record: rec, match: match, animated: true)
    }
}

// MARK: - 进入舞台：票根沿虚线撕开 / 海报墙直飞 + 纯 GPU 仿射变换一镜到底

private struct HeroEnterOverlay: View {
    let session: TicketTransitionController.Session
    let launched: Bool
    let targetPosterFrame: CGRect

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
    let flight: TicketTransitionController.DismissFlight
    let endTarget: HeroPosterTarget
    let launched: Bool

    var body: some View {
        GeometryReader { ownGeo in
            let origin = ownGeo.frame(in: .global).origin
            let startRect = flight.startFrame.offsetBy(dx: -origin.x, dy: -origin.y)
            let endRect = endTarget.posterFrame.offsetBy(dx: -origin.x, dy: -origin.y)

            let baseW = max(startRect.width, 1)
            let baseH = max(startRect.height, 1)
            let endScaleX = endRect.width / baseW
            let endScaleY = endRect.height / baseH
            let scaleAvg = max((endScaleX + endScaleY) / 2, 0.01)

            let startRadii = RectangleCornerRadii(topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14)
            let endUnscaledRadii = RectangleCornerRadii(
                topLeading: endTarget.cornerRadii.topLeading / scaleAvg,
                bottomLeading: endTarget.cornerRadii.bottomLeading / scaleAvg,
                bottomTrailing: endTarget.cornerRadii.bottomTrailing / scaleAvg,
                topTrailing: endTarget.cornerRadii.topTrailing / scaleAvg
            )
            let shape = UnevenRoundedRectangle(cornerRadii: launched ? endUnscaledRadii : startRadii, style: .continuous)

            StaticPosterView(image: flight.cachedPoster, title: flight.record.title)
                .frame(width: baseW, height: baseH)
                .clipped()
                .drawingGroup()
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(.white.opacity(launched ? 0 : 0.1), lineWidth: 1)
                )
                .shadow(
                    color: .black.opacity(launched ? (endTarget.cornerRadii.topTrailing == 0 ? 0 : 0.16) : 0.45),
                    radius: 26,
                    y: launched ? 5 : 16
                )
                .scaleEffect(x: launched ? endScaleX : 1, y: launched ? endScaleY : 1)
                .position(
                    x: launched ? endRect.midX : startRect.midX,
                    y: launched ? endRect.midY : startRect.midY
                )
                .animation(.spring(response: 0.36, dampingFraction: 0.9), value: launched)
        }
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
