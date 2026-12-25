import SwiftUI
import UIKit
import Observation
import MovieTrackerCore

/// 详情页的进入转场方式
enum DetailTransitionStyle: Hashable {
    /// 系统原生缩放转场（搜索、影院页等）
    case zoom
    /// 首页转场（票根、海报墙、轮播）
    case heroOverlay
}

/// 同一条记录可能同时出现在轮播和下方列表中。
enum HomePosterSlot: Hashable {
    case list(String)
    case banner(String)
}

struct HeroPosterTarget {
    enum Kind {
        case poster(radius: CGFloat)
        case ticket
    }

    let slot: HomePosterSlot
    let owner: Namespace.ID
    let frame: CGRect
    let kind: Kind

    var isTicket: Bool {
        if case .ticket = kind { return true }
        return false
    }

    /// 背景和海报共用一条曲线，撕票时一起等票纸分开。
    var flightCurve: Animation {
        isTicket
            ? .spring(response: 0.44, dampingFraction: 0.90).delay(0.04)
            : .spring(response: 0.42, dampingFraction: 0.90)
    }

    var posterFrame: CGRect {
        guard isTicket else { return frame }
        return CGRect(origin: frame.origin, size: CGSize(
            width: TicketCard.posterWidth(for: frame.height), height: frame.height
        ))
    }

    var cornerRadii: RectangleCornerRadii {
        switch kind {
        case .poster(let radius):
            .init(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
        case .ticket:
            .init(topLeading: 16, bottomLeading: 16, bottomTrailing: 0, topTrailing: 0)
        }
    }
}

/// 换列时同一部影片会短暂出现在新旧两行里，位置只由登记它的视图撤销。
struct HomePosterAnchor: ViewModifier {
    let controller: TicketTransitionController?
    let slot: HomePosterSlot
    let kind: HeroPosterTarget.Kind
    @Namespace private var owner

    func body(content: Content) -> some View {
        if let controller {
            // 撕票时隐藏整张票，正常飞回时只由 TicketCard 隐藏左侧封面。
            let hidden = switch kind {
            case .poster: controller.hidesHomePoster(at: slot)
            case .ticket: controller.hidesWholeTicketCard(at: slot)
            }
            content
                // 保留原位置的命中区域，飞回途中可以再次点开。
                .opacity(hidden ? 0 : 1)
                .background {
                    PosterAnchorBridge(controller: controller, slot: slot, owner: owner, kind: kind)
                }
                .onDisappear { controller.homeAnchorDisappeared(at: slot, owner: owner) }
        } else {
            content
        }
    }
}

/// 轻量 UIView 锚点：滚动期零 SwiftUI 几何回调，仅在点击/返回/收拢跟踪时按需读取窗口坐标。
private struct PosterAnchorBridge: UIViewRepresentable {
    let controller: TicketTransitionController
    let slot: HomePosterSlot
    let owner: Namespace.ID
    let kind: HeroPosterTarget.Kind

    final class AnchorView: UIView {
        var onAttachToWindow: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                onAttachToWindow?()
            }
        }
    }

    @MainActor
    final class Coordinator {
        weak var controller: TicketTransitionController?
        weak var view: AnchorView?
        var slot: HomePosterSlot?
        var owner: Namespace.ID?

        func sync(controller: TicketTransitionController, slot: HomePosterSlot, owner: Namespace.ID, kind: HeroPosterTarget.Kind, view: AnchorView) {
            if let oldSlot = self.slot, let oldOwner = self.owner,
               (oldSlot != slot || oldOwner != owner || self.controller !== controller || self.view !== view) {
                self.controller?.unregisterHomeAnchor(at: oldSlot, owner: oldOwner, view: self.view)
            }
            self.controller = controller
            self.view = view
            self.slot = slot
            self.owner = owner
            view.onAttachToWindow = { [weak controller, weak view] in
                guard let controller, let view else { return }
                controller.registerHomeAnchor(slot: slot, owner: owner, kind: kind, view: view)
            }
            controller.registerHomeAnchor(slot: slot, owner: owner, kind: kind, view: view)
        }

        func unregister() {
            if let slot, let owner {
                controller?.unregisterHomeAnchor(at: slot, owner: owner, view: view)
            }
            view?.onAttachToWindow = nil
            view = nil
            slot = nil
            owner = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        context.coordinator.sync(controller: controller, slot: slot, owner: owner, kind: kind, view: view)
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        context.coordinator.sync(controller: controller, slot: slot, owner: owner, kind: kind, view: uiView)
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.unregister()
    }
}

/// 弱引用代理，防止 CADisplayLink 强持有控制器导致内存泄漏。
private final class ClosingTrackProxy: NSObject {
    weak var controller: TicketTransitionController?

    init(controller: TicketTransitionController) {
        self.controller = controller
    }

    @objc func tick() {
        MainActor.assumeIsolated {
            controller?.updateClosingReturnOffset()
        }
    }
}

/// 统一 Liquid Glass 顶栏观察的详情栏状态，独立于首页和拖动进度，避免无关视图重建。
@MainActor
@Observable
final class DetailChromeState {
    var sessionID: UUID?
    var hasRecord = false
    var pageIndex: Int?
    var pageTotal = 0
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onPlay: (() -> Void)?
    @ObservationIgnored var onShare: (() -> Void)?
    @ObservationIgnored var onEdit: (() -> Void)?

    func reset() {
        sessionID = nil
        hasRecord = false
        pageIndex = nil
        pageTotal = 0
        onClose = nil
        onPlay = nil
        onShare = nil
        onEdit = nil
    }
}

/// 首页各入口共用的详情转场、下拉和侧滑返回。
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

    enum Space { case page }

    struct Session: Identifiable {
        let id = UUID()
        let route: DetailRoute
        let record: MovieRecord
        let match: PosterMatch?
        var origin: HeroPosterTarget
        let ordinal: Int?
        let cachedPoster: UIImage?
    }

    struct DismissFlight {
        let record: MovieRecord
        let cachedPoster: UIImage?
        let posterFrame: CGRect
        let endTarget: HeroPosterTarget
    }

    /// 悬浮顶栏固定内容高度（不含顶部安全区），保证起飞瞬间就能算出 0pt 精准落点
    static let overlayTopBarHeight: CGFloat = 52

    private(set) var session: Session?
    private(set) var phase: Phase = .entering
    private(set) var enterLaunched = false
    private(set) var targetPosterFrame: CGRect = .zero

    private(set) var dismissFlight: DismissFlight?
    private(set) var returnOffset: CGSize = .zero
    private(set) var hiddenHomeSlot: HomePosterSlot?
    private(set) var hiddenWholeTicketSlot: HomePosterSlot?
    private(set) var hiddenDetailRecordID: String?

    /// 当前详情页纵向 ScrollView 是否在最顶部（供 UIKit 下滑手势判断何时接管）
    var detailScrollAtTop = true
    /// 位移和进度一起更新，只有随手指变化的视觉效果读取它。
    private(set) var drag = DismissDrag()
    private var dragSlot: HomePosterSlot?

    /// 背后首页的景深收退程度（0 = 原尺寸，1 = 退后到背景层）
    var backgroundRecession: CGFloat {
        guard isActive, enterLaunched, !isClosing else { return 0 }
        return 1 - drag.progress
    }

    private struct HomeAnchorEntry {
        let owner: Namespace.ID
        let kind: HeroPosterTarget.Kind
        weak var view: UIView?
    }

    /// 滚动期仅持有弱引用锚点，不逐帧写入字典或触发哈希。
    @ObservationIgnored private var homeAnchors: [HomePosterSlot: HomeAnchorEntry] = [:]
    /// 详情画布内的海报位置，随分页和滚动更新，不包含整页的手势变换。
    @ObservationIgnored private var detailPosterFrames: [String: CGRect] = [:]
    /// 仅在收拢期间启用，单格跟踪正在飞回的海报偏移。
    @ObservationIgnored private var closingTrackLink: CADisplayLink?

    private var alignmentFallbackTask: Task<Void, Never>?
    private var closingFallbackTask: Task<Void, Never>?
    @ObservationIgnored private var resignActiveObserver: NSObjectProtocol?
    private var hasAlignedTarget = false
    let refreshRate = RefreshRateController()
    let detailChrome = DetailChromeState()
    /// iOS 26+ 标准布局由顶层 UnifiedTopBarOverlay 接管首页/详情融合顶栏
    @ObservationIgnored var usesUnifiedTopBar = false

    init() {
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isClosing else { return }
                self.dismissImmediately()
            }
        }
    }

    deinit {
        closingTrackLink?.invalidate()
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
        }
    }

    var isActive: Bool { session != nil }
    var isClosing: Bool { phase == .reversing || phase == .dismissing }
    /// 松手确认返回后，剩余的飞回动画只负责显示，下一次触摸交给首页。
    var blocksHomeInteraction: Bool { isActive && !isClosing }
    var showsEntryOverlay: Bool { phase == .entering || phase == .reversing }

    /// 票根撕开进入阶段隐藏整张票根卡片（由撕票层接管）；退出飞回时保留票纸，仅隐藏封面位
    func hidesWholeTicketCard(at slot: HomePosterSlot) -> Bool {
        hiddenWholeTicketSlot == slot
    }

    func hidesHomePoster(at slot: HomePosterSlot) -> Bool {
        hiddenHomeSlot == slot
    }

    func hidesDetailPoster(for recordID: String) -> Bool {
        hiddenDetailRecordID == recordID
    }

    /// 按当前会话/阶段/落点去重更新隐藏状态，避免松手返回同影片时让海报墙全部格子失效。
    private func syncHiddenSlots() {
        let nextWholeTicket: HomePosterSlot? = (showsEntryOverlay && session?.origin.isTicket == true)
            ? session?.origin.slot : nil
        let nextHome: HomePosterSlot? = showsEntryOverlay
            ? session?.origin.slot
            : (isClosing ? dismissFlight?.endTarget.slot : dragSlot)
        let nextDetail: String? = showsEntryOverlay
            ? session?.record.id
            : dismissFlight?.record.id
        if hiddenWholeTicketSlot != nextWholeTicket { hiddenWholeTicketSlot = nextWholeTicket }
        if hiddenHomeSlot != nextHome { hiddenHomeSlot = nextHome }
        if hiddenDetailRecordID != nextDetail { hiddenDetailRecordID = nextDetail }
    }

    // MARK: - 坐标登记

    fileprivate func registerHomeAnchor(slot: HomePosterSlot, owner: Namespace.ID, kind: HeroPosterTarget.Kind, view: UIView) {
        homeAnchors[slot] = HomeAnchorEntry(owner: owner, kind: kind, view: view)
    }

    fileprivate func unregisterHomeAnchor(at slot: HomePosterSlot, owner: Namespace.ID, view: UIView?) {
        guard let entry = homeAnchors[slot], entry.owner == owner else { return }
        if let view, let current = entry.view, current !== view { return }
        homeAnchors.removeValue(forKey: slot)
        if isClosing, hidesHomePoster(at: slot) { dismissImmediately() }
    }

    /// 离屏收尾：仅在收拢目标滚出视图时立即结束，避免破坏仍在内存中的锚点缓存。
    fileprivate func homeAnchorDisappeared(at slot: HomePosterSlot, owner: Namespace.ID) {
        guard isClosing, hidesHomePoster(at: slot), homeAnchors[slot]?.owner == owner else { return }
        dismissImmediately()
    }

    private func resolveTarget(for slot: HomePosterSlot) -> HeroPosterTarget? {
        guard let entry = homeAnchors[slot],
              let view = entry.view,
              let window = view.window,
              view.bounds.width > 0,
              view.bounds.height > 0 else { return nil }
        let frame = view.convert(view.bounds, to: window)
        return HeroPosterTarget(slot: slot, owner: entry.owner, frame: frame, kind: entry.kind)
    }

    private func updateDetailRefresh() {
        refreshRate.detailInMotion = isActive && (phase != .presented || drag.progress > 0)
    }

    private func startClosingTrack() {
        guard closingTrackLink == nil else { return }
        let link = CADisplayLink(target: ClosingTrackProxy(controller: self), selector: #selector(ClosingTrackProxy.tick))
        link.preferredFrameRateRange = refreshRate.preferredRange
        link.add(to: .main, forMode: .common)
        closingTrackLink = link
    }

    private func stopClosingTrack() {
        closingTrackLink?.invalidate()
        closingTrackLink = nil
    }

    private func scheduleClosingFallback(sessionID: UUID, delayMs: Int) {
        closingFallbackTask?.cancel()
        closingFallbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(max(100, delayMs)))
            guard !Task.isCancelled, let self,
                  self.session?.id == sessionID, self.isClosing else { return }
            self.dismissImmediately()
        }
    }

    fileprivate func updateClosingReturnOffset() {
        guard isClosing,
              let end = phase == .reversing ? session?.origin : dismissFlight?.endTarget else { return }
        guard let target = resolveTarget(for: end.slot),
              target.posterFrame.intersects(Self.windowBounds()) else {
            dismissImmediately()
            return
        }
        let dx = target.posterFrame.minX - end.posterFrame.minX
        let dy = target.posterFrame.minY - end.posterFrame.minY
        if abs(dx - returnOffset.width) > 0.25 || abs(dy - returnOffset.height) > 0.25 {
            returnOffset = CGSize(width: dx, height: dy)
        }
    }

    func reportDetailPosterFrame(_ frame: CGRect, for recordID: String) {
        guard blocksHomeInteraction, frame.width > 50, frame.height > 50 else { return }
        detailPosterFrames[recordID] = frame

        // 只有入场落点需要过滤尚未完成排版的坐标。
        guard phase == .entering, !enterLaunched, session?.record.id == recordID,
              drag.progress == 0 else { return }
        let safe = Self.windowSafeAreaInsets()
        let hasTrailingRail = safe.hasTrailingStatusRail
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

    /// 首页海报尚未完成排版时，交给系统导航。
    func present(
        record: MovieRecord,
        match: PosterMatch?,
        at slot: HomePosterSlot,
        sourceID: String,
        ordinal: Int?
    ) -> Bool {
        guard !blocksHomeInteraction else { return true }
        guard let origin = resolveTarget(for: slot) else { return false }
        if origin.isTicket {
            let haptic = UIImpactFeedbackGenerator(style: .medium)
            haptic.prepare()
            haptic.impactOccurred(intensity: 0.8)
        }

        // 返回途中连点下一部时直接替换会话，避免中间的空状态把新详情一起移除。
        resetMotion()
        let route = DetailRoute(recordID: record.id, sourceID: sourceID, scope: .all, transition: .heroOverlay)
        targetPosterFrame = computeExactTargetPosterFrame()
        session = Session(
            route: route,
            record: record,
            match: match,
            origin: origin,
            ordinal: ordinal,
            cachedPoster: PosterLoader.shared.bestCachedImage(for: match?.poster)
        )
        syncHiddenSlots()
        updateDetailRefresh()
        if let path = match?.poster, PosterLoader.shared.cachedBlurredBackdrop(for: path) == nil {
            let src = session?.cachedPoster
            Task { _ = await PosterLoader.shared.loadBlurredBackdrop(for: path, source: src) }
        }

        // 兜底：若横向分页器在 120ms 内未上报屏内坐标，仍用预计算坐标启动，绝不卡死
        alignmentFallbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, self.phase == .entering, !self.hasAlignedTarget else { return }
            self.hasAlignedTarget = true
            self.launchEnterOnNextVSync()
        }
        return true
    }

    private func launchEnterOnNextVSync() {
        guard let id = session?.id, phase == .entering, !enterLaunched else { return }
        refreshRate.scheduleEntry { [weak self] in
            guard let self, self.session?.id == id, self.phase == .entering else { return }
            // 撕票和海报到位即交接，避免弹簧尾段继续持有整套飞行图层。
            withAnimation(nil, completionCriteria: .logicallyComplete) {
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
        refreshRate.cancelEntry()
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            enterLaunched = true
            phase = .presented
            syncHiddenSlots()
            updateDetailRefresh()
        }
    }

    func setDrag(_ next: DismissDrag, for recordID: String) {
        let wasMoving = drag.progress > 0
        drag = next
        // 只在起手和回弹时切换首页封面。
        guard wasMoving != (next.progress > 0) else { return }
        dragSlot = next.progress > 0 ? landing(for: recordID)?.target.slot : nil
        syncHiddenSlots()
        updateDetailRefresh()
    }

    /// 翻页后只回到当前影片的可见格位。封面已滚出屏幕时，整页直接退场。
    private func landing(for recordID: String) -> (poster: CGRect, target: HeroPosterTarget)? {
        guard let session, let poster = detailPosterFrames[recordID] else { return nil }
        let slot = recordID == session.record.id ? session.origin.slot : .list(recordID)
        guard let target = resolveTarget(for: slot) else { return nil }
        let viewport = Self.activeKeyWindow()?.safeAreaLayoutGuide.layoutFrame ?? Self.windowBounds()
        let visiblePoster = poster.intersection(viewport)
        let visibleTarget = target.posterFrame.intersection(viewport)
        guard min(visiblePoster.width, visiblePoster.height) >= 40,
              min(visibleTarget.width, visibleTarget.height) >= 32 else { return nil }
        return (poster, target)
    }

    /// 退出详情页（下滑退出、左边缘右滑返回或点返回按钮）
    func dismiss(record: MovieRecord?, match: PosterMatch?) {
        guard let session, !isClosing else { return }
        guard enterLaunched else {
            dismissImmediately()
            return
        }

        if phase == .entering, record?.id == session.record.id {
            // 轮播翻页途中打开又立即返回时，来源海报可能已经重新居中。
            if let target = resolveTarget(for: session.origin.slot) {
                self.session?.origin = target
            }
            phase = .reversing
            syncHiddenSlots()
            updateDetailRefresh()
            startClosingTrack()
            scheduleClosingFallback(sessionID: session.id, delayMs: 550)
            return
        }

        if let record, let (frame, target) = landing(for: record.id) {
            // 原片返回时直接复用会话已缓存的封面，松手帧不再重复取图；翻页后的新记录才回查缓存。
            let reuseSession = record.id == session.record.id
            let cachedPoster = reuseSession
                ? session.cachedPoster
                : PosterLoader.shared.bestCachedImage(for: match?.poster)
            dismissFlight = DismissFlight(
                record: record,
                cachedPoster: cachedPoster,
                posterFrame: frame,
                endTarget: target
            )
        }
        phase = .dismissing
        syncHiddenSlots()
        updateDetailRefresh()
        startClosingTrack()
        let fallbackMs = Int(((max(0.05, 0.36 - 0.1 * drag.progress)) + 0.20) * 1000)
        scheduleClosingFallback(sessionID: session.id, delayMs: fallbackMs)
    }

    private func resetMotion() {
        stopClosingTrack()
        closingFallbackTask?.cancel()
        closingFallbackTask = nil
        alignmentFallbackTask?.cancel()
        refreshRate.cancelEntry()
        detailPosterFrames.removeAll()
        phase = .entering
        enterLaunched = false
        hasAlignedTarget = false
        dismissFlight = nil
        returnOffset = .zero
        dragSlot = nil
        detailScrollAtTop = true
        drag = DismissDrag()
        detailChrome.reset()
        updateDetailRefresh()
    }

    /// 删除记录或接收分享时也可以直接结束转场。
    func dismissImmediately() {
        stopClosingTrack()
        closingFallbackTask?.cancel()
        closingFallbackTask = nil
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            session = nil
            resetMotion()
            syncHiddenSlots()
            updateDetailRefresh()
        }
    }

    /// 根据与 MovieDetailView 完全一致的布局常量预计算 0pt 精准落点
    private func computeExactTargetPosterFrame() -> CGRect {
        let bounds = Self.windowBounds()
        let safe = Self.windowSafeAreaInsets()
        let hasTrailingRail = safe.hasTrailingStatusRail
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
            start = touch.location(in: gestureRecognizer.view)
            return true
        }

        // 快速滑动时，首次识别前的位移可能占整段手势。方向、跟手和松手共用落指位置。
        func displacement(of pan: UIPanGestureRecognizer) -> CGSize {
            let point = pan.location(in: pan.view)
            return CGSize(width: point.x - start.x, height: point.y - start.y)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            activeMode = .resolve(start: start, motion: displacement(of: pan), atTop: canPullDown())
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
        let translation = context.coordinator.displacement(of: recognizer)
        let mode = context.coordinator.activeMode
        switch recognizer.state {
        case .began, .changed:
            onChanged(translation, mode)
        case .ended:
            let v = recognizer.velocity(in: recognizer.view)
            onEnded(translation, CGSize(width: v.x, height: v.y), mode)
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
                    library: store.library,
                    overlayController: controller,
                    overlaySessionID: session.id,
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
                .modifier(DetailCardMotion(
                    controller: controller, session: session, page: fullGeo.frame(in: .global)
                ))

                DetailEntryFlight(controller: controller, session: session)
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                PosterReturnFlight(
                    controller: controller,
                    session: session,
                    page: fullGeo.frame(in: .global)
                )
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
        // 命中区域覆盖整个画布，包括 Duo 安全区内的侧栏按钮。
        .contentShape(Rectangle())
        .modifier(InteractiveDismissModifier(controller: controller, onChanged: updateDrag, onEnded: endDrag))
        .accessibilityAddTraits(.isModal)
        .ignoresSafeArea()
    }

    private func updateDrag(_ translation: CGSize, _ mode: DismissDragMode) {
        guard !controller.isClosing else { return }
        controller.setDrag(DismissDrag(translation: translation, mode: mode), for: currentRecordID)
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
            controller.refreshRate.animate(.spring(response: 0.34, dampingFraction: 0.88)) {
                controller.setDrag(DismissDrag(), for: currentRecordID)
            }
        }
    }

    private func triggerDismiss() {
        let library = store.library
        // 松手帧复用会话已持有的记录与海报匹配，避免在首帧重复查模型库；翻页到新记录才回查。
        let rec: MovieRecord?
        if currentRecordID == controller.session?.record.id {
            rec = controller.session?.record
        } else {
            rec = library.record(id: currentRecordID)
        }
        let match: PosterMatch?
        if rec?.id == controller.session?.record.id {
            match = controller.session?.match
        } else {
            match = rec.flatMap { library.poster(for: $0) }
        }
        controller.dismiss(record: rec, match: match)
    }
}

/// 海报起飞和落位只更新飞行层，不重新构建详情分页器。
private struct DetailEntryFlight: View {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session

    var body: some View {
        // 收尾时阶段已重置，旧详情仍可能收到最后一次更新，不能再为它创建撕票层。
        if controller.showsEntryOverlay, controller.session?.id == session.id {
            HeroEnterOverlay(
                session: session,
                launched: controller.enterLaunched && !controller.isClosing,
                targetPosterFrame: controller.targetPosterFrame,
                controller: controller
            )
        }
    }
}

/// 显式 Core Animation 返回图层：仅在 dismissing、有飞行会话、缓存封面非空、落点可见时挂载。
/// 坐标由 B 换算到画布本地空间（与 DetailCardMotion 的 `page` 一致）；背景仍由 DetailCardMotion 收拢。
private struct PosterReturnFlight: View {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session
    let page: CGRect

    @ViewBuilder
    var body: some View {
        if controller.phase == .dismissing,
           controller.session?.id == session.id,
           let flight = controller.dismissFlight,
           let image = flight.cachedPoster {
            let drag = controller.drag
            let poster = flight.posterFrame
            // 松手当帧海报已随拖动做了中心锚点缩放与位移，图层起点必须包含这部分变换。
            let s = drag.scale
            let center = CGPoint(x: page.width / 2, y: page.height / 2)
            let scaledCenter = CGPoint(
                x: center.x + s * (poster.midX - center.x) + drag.offset.width,
                y: center.y + s * (poster.midY - center.y) + drag.offset.height
            )
            let startSize = CGSize(width: poster.width * s, height: poster.height * s)
            let startRect = CGRect(
                x: scaledCenter.x - startSize.width / 2,
                y: scaledCenter.y - startSize.height / 2,
                width: startSize.width,
                height: startSize.height
            )

            let targetGlobal = flight.endTarget.posterFrame
            let endRect = CGRect(
                x: targetGlobal.minX - page.minX,
                y: targetGlobal.minY - page.minY,
                width: targetGlobal.width,
                height: targetGlobal.height
            )

            let duration = max(0.05, 0.36 - 0.1 * drag.progress)
            let startRadii = RectangleCornerRadii(
                topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14
            )
            let endRadii = flight.endTarget.cornerRadii
            let isTicket = flight.endTarget.isTicket

            PosterReturnLayer(
                sessionID: session.id,
                image: image,
                startRect: startRect,
                endRect: endRect,
                startRadii: startRadii,
                endRadii: endRadii,
                duration: duration,
                returnOffset: controller.returnOffset,
                frameRate: PosterReturnFrameRate(
                    enabled: controller.refreshRate.isEnabled,
                    maximumFPS: controller.refreshRate.maximumFPS,
                    locked: controller.refreshRate.isFullRateActive
                ),
                onComplete: { [weak controller] sid in
                    guard let controller, controller.session?.id == sid, controller.isClosing else { return }
                    controller.dismissImmediately()
                },
                endShadowOpacity: isTicket ? 0 : 0.16,
                endShadowRadius: isTicket ? 5 : 10,
                endShadowY: 5
            )
        }
    }
}

/// 裁切边界在详情画布内插值，整页和封面共用一个图层变换。
private struct DetailCrop: Shape {
    var frame: CGRect
    var radii: RectangleCornerRadii

    var animatableData: AnimatablePair<CGRect.AnimatableData, RectangleCornerRadii.AnimatableData> {
        get { .init(frame.animatableData, radii.animatableData) }
        set { (frame.animatableData, radii.animatableData) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: frame)
    }
}

private extension RectangleCornerRadii {
    func beforeScaling(by scale: CGFloat) -> Self {
        .init(topLeading: topLeading / scale, bottomLeading: bottomLeading / scale,
              bottomTrailing: bottomTrailing / scale, topTrailing: topTrailing / scale)
    }
}

private struct DetailCardMotion: ViewModifier {
    let controller: TicketTransitionController
    let session: TicketTransitionController.Session
    let page: CGRect

    func body(content: Content) -> some View {
        let drag = controller.drag
        let flight = controller.dismissFlight
        let fadeOnly = controller.phase == .dismissing && flight == nil
        let crop: DetailCrop
        let scale: CGSize
        let offset: CGSize

        if let flight {
            // 把详情海报的中心对齐到首页落点。卡片从松手时的变换接续，四边同时收进封面。
            let poster = flight.posterFrame
            let target = flight.endTarget.posterFrame
            scale = CGSize(width: target.width / poster.width, height: target.height / poster.height)
            offset = CGSize(
                width: target.midX - page.midX - (poster.midX - page.width / 2) * scale.width,
                height: target.midY - page.midY - (poster.midY - page.height / 2) * scale.height
            )
            let visiblePoster = poster.intersection(CGRect(origin: .zero, size: page.size))
            crop = DetailCrop(frame: visiblePoster, radii: flight.endTarget.cornerRadii.beforeScaling(by: scale.width))
        } else if !controller.enterLaunched || controller.phase == .reversing {
            let source = session.origin
            let poster = controller.targetPosterFrame
            if poster.width > 1, poster.height > 1 {
                let target = source.posterFrame
                scale = CGSize(width: target.width / poster.width, height: target.height / poster.height)
                offset = CGSize(
                    width: target.midX - page.midX - (poster.midX - page.width / 2) * scale.width,
                    height: target.midY - page.midY - (poster.midY - page.height / 2) * scale.height
                )
                crop = DetailCrop(frame: poster, radii: source.cornerRadii.beforeScaling(by: scale.width))
            } else {
                crop = DetailCrop(frame: source.posterFrame.offsetBy(dx: -page.minX, dy: -page.minY),
                                  radii: source.cornerRadii)
                scale = CGSize(width: 1, height: 1)
                offset = .zero
            }
        } else {
            let radius = min(drag.progress * 1.6, 1) * 38
            crop = DetailCrop(frame: CGRect(origin: .zero, size: page.size),
                              radii: .init(topLeading: radius, bottomLeading: radius,
                                           bottomTrailing: radius, topTrailing: radius))
            let s = fadeOnly ? drag.scale * 0.88 : drag.scale
            scale = CGSize(width: s, height: s)
            offset = CGSize(width: drag.offset.width, height: drag.offset.height + (fadeOnly ? 110 : 0))
        }

        let closing = controller.isClosing
        let lifted = closing ? 0 : min(drag.progress * 2, 1)
        // 显式图层路径：有缓存封面的返回走 C 的 PosterReturnLayer，SwiftUI 飞行封面与事务收尾都让位给图层回调。
        let layerActive = controller.phase == .dismissing && flight?.cachedPoster != nil
        let landing: Animation = controller.phase == .reversing
            ? session.origin.flightCurve
            : .timingCurve(0.30, 0.12, 0.32, 1, duration: max(0.05, 0.36 - 0.1 * drag.progress))
        return content
            .coordinateSpace(name: TicketTransitionController.Space.page)
            .clipShape(crop)
            .background {
                // 保持单一视图身份，避免松手帧分支切换重建背景或打断 DetailCrop 插值；
                // lifted 为 0 时将阴影半径/偏移归零，避免无效离屏模糊。
                crop.fill(Palette.background)
                    .shadow(
                        color: .black.opacity(lifted * 0.3),
                        radius: lifted > 0 ? 24 : 0,
                        y: lifted > 0 ? 12 : 0
                    )
            }
            .overlay {
                if let flight, flight.cachedPoster == nil {
                    // 无缓存图（文字封面）继续走 SwiftUI 封面；有缓存图时由 PosterReturnLayer 承载飞行封面，避免双海报。
                    StaticPosterView(image: flight.cachedPoster, title: flight.record.title)
                        .frame(width: flight.posterFrame.width, height: flight.posterFrame.height)
                        .clipped()
                        .transition(PosterLanding(frame: flight.posterFrame, radii: crop.radii))
                }
            }
            .visualEffect { content, _ in
                content
                    .scaleEffect(x: scale.width, y: scale.height)
                    .offset(x: offset.width, y: offset.height)
                    .opacity(fadeOnly ? 0 : 1)
            }
            .animation(session.origin.flightCurve, value: controller.enterLaunched)
            // 最后一次拖动和松手可能合在同一帧。只等实际绘制收回动画的事务结束。
            .transaction(value: closing) { [weak controller, id = session.id] transaction in
                guard closing else { return }
                transaction.animation = landing
                // 图层路径下统一由 PosterReturnLayer 的 onComplete 收尾，避免原事务 completion 提前拆走海报/详情。
                guard !layerActive else { return }
                transaction.addAnimationCompletion {
                    guard let controller, controller.session?.id == id, controller.isClosing else { return }
                    controller.dismissImmediately()
                }
            }
            .offset(controller.returnOffset)
    }
}

/// 飞行和静止时用同一轮廓投影，避免分别为封面、标签和描边计算阴影。
struct DetailPosterSurface<Outline: InsettableShape>: ViewModifier {
    let shape: Outline
    var expanded = true
    var sourceShadow: Double = 0
    var uniformShadowRadius: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(expanded ? 0.1 : 0), lineWidth: 1))
            .background {
                if let r = uniformShadowRadius {
                    ShadowPathBackground(
                        cornerRadius: r,
                        opacity: Float(expanded ? 0.45 : sourceShadow),
                        radius: 26,
                        y: expanded ? 16 : 5
                    )
                    shape.fill(Palette.background)
                } else {
                    shape.fill(Palette.background)
                        .shadow(color: .black.opacity(expanded ? 0.45 : sourceShadow), radius: 26, y: expanded ? 16 : 5)
                }
            }
    }
}

/// 落位时恢复入口的圆角，票根靠票纸的一侧为直角。
private struct PosterLanding: Transition {
    let frame: CGRect
    let radii: RectangleCornerRadii

    func body(content: Content, phase: TransitionPhase) -> some View {
        let arrived = phase.isIdentity
        let shape = UnevenRoundedRectangle(
            cornerRadii: arrived ? radii : .init(topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14),
            style: .continuous
        )
        content
            .modifier(DetailPosterSurface(shape: shape, expanded: !arrived))
            .position(x: frame.midX, y: frame.midY)
    }
}

// MARK: - 进入舞台：票根沿虚线撕开 / 海报墙直飞 + 纯 GPU 仿射变换一镜到底

private struct HeroEnterOverlay: View {
    let session: TicketTransitionController.Session
    let launched: Bool
    let targetPosterFrame: CGRect
    let controller: TicketTransitionController

    var body: some View {
        GeometryReader { ownGeo in
            let isTicketTear = session.origin.isTicket
            let origin = ownGeo.frame(in: .global).origin
            let startRect = session.origin.posterFrame.offsetBy(dx: -origin.x, dy: -origin.y)
            let endRect = targetPosterFrame

            let baseW = max(endRect.width, 1)
            let baseH = max(endRect.height, 1)
            let startScaleX = startRect.width / baseW
            let startScaleY = startRect.height / baseH
            let scaleAvg = max((startScaleX + startScaleY) / 2, 0.01)

            // 固定使用目标尺寸，飞行只改变缩放、位置和圆角。
            let startUnscaledRadii = session.origin.cornerRadii.beforeScaling(by: scaleAvg)
            let endRadii = RectangleCornerRadii(topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14)
            let posterShape = UnevenRoundedRectangle(cornerRadii: launched ? endRadii : startUnscaledRadii, style: .continuous)

            ZStack(alignment: .topLeading) {
                // 若来自票根卡片，渲染沿虚线撕裂的左右票纸（全走 GPU 纹理缓存）
                if isTicketTear {
                    ticketTearPaper(
                        cardRect: session.origin.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                        cardHeight: session.origin.frame.height,
                        ordinal: session.ordinal
                    )
                }

                // 封面图一镜到底：单层纯 GPU 缩放位移 + 固定半径阴影透明度过渡，无底板漏角、无闪烁
                StaticPosterView(image: session.cachedPoster, title: session.record.title)
                    .frame(width: baseW, height: baseH)
                    .clipped()
                    .overlay(alignment: isTicketTear ? .topLeading : .topTrailing) {
                        if session.record.isUpcoming, case .list = session.origin.slot {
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
                    .modifier(DetailPosterSurface(
                        shape: posterShape, expanded: launched, sourceShadow: isTicketTear ? 0 : 0.16
                    ))
                    .scaleEffect(x: launched ? 1 : startScaleX, y: launched ? 1 : startScaleY)
                    .position(
                        x: launched ? endRect.midX : startRect.midX,
                        y: launched ? endRect.midY : startRect.midY
                    )
                    .modifier(EntryPosterDrag(controller: controller, launched: launched))
                    .animation(session.origin.flightCurve, value: launched)
            }
            .offset(controller.returnOffset)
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
        .background {
            ShadowPathBackground(cornerRadius: 16, opacity: 0.12, radius: 14, y: 7)
        }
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
            .background {
                ShadowPathBackground(
                    cornerRadius: 16,
                    opacity: 0.12,
                    radius: 14,
                    x: launched ? 4 : 0,
                    y: launched ? 10 : 7
                )
            }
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

/// 中途下拉只移动海报，不让撕开的两片票纸跟着手势重新排版。
private struct EntryPosterDrag: ViewModifier {
    let controller: TicketTransitionController
    let launched: Bool

    func body(content: Content) -> some View {
        let drag = launched ? controller.drag : DismissDrag()
        content
            .scaleEffect(drag.scale)
            .offset(drag.offset)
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
                .drawingGroup()
        }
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
