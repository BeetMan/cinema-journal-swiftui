import SwiftUI
import UIKit

/// 每个窗口共用一个 DisplayLink。滚动、转场可能重叠，最后一个动作结束后才暂停。
@MainActor
@Observable
final class RefreshRateController: NSObject {
    private(set) var maximum = 0
    private(set) var lastCallbackRate: Int?

    /// 供转场图层读取的只读高刷开关状态（是否开启且屏幕支持 >60Hz）。
    var isEnabled: Bool { enabled }
    /// 供转场图层读取的屏幕上限帧率。
    var maximumFPS: Int { maximum }

    @ObservationIgnored var detailInMotion = false {
        didSet { if detailInMotion != oldValue { updateLink() } }
    }
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var motions: Set<Namespace.ID> = []
    @ObservationIgnored private var animations = 0
    @ObservationIgnored private var sampleStart: TimeInterval?
    @ObservationIgnored private var intervals = 0
    @ObservationIgnored private var pendingEntry: (() -> Void)?
    @ObservationIgnored private var entryTicks = 0

    func configure(maximum: Int, enabled: Bool) {
        let enabled = enabled && maximum > 60
        guard self.maximum != maximum || self.enabled != enabled else { return }
        self.maximum = maximum
        self.enabled = enabled
        lastCallbackRate = nil
        sampleStart = nil
        if !enabled { motions.removeAll() }
        updateLink()
    }

    fileprivate func setMotion(_ active: Bool, id: Namespace.ID) {
        guard enabled else { return }
        let changed = active ? motions.insert(id).inserted : motions.remove(id) != nil
        if changed { updateLink() }
    }

    /// 松手回弹要等弹簧停下。再次拖动时，旧动画的完成回调只释放自己的请求。
    func animate(_ animation: Animation?, _ changes: () -> Void) {
        guard enabled, animation != nil else {
            withAnimation(animation, changes)
            return
        }
        animations += 1
        updateLink()
        withAnimation(animation, completionCriteria: .removed, changes) { [weak self] in
            guard let self else { return }
            self.animations -= 1
            self.updateLink()
        }
    }

    /// 等待起始画面提交后再启动海报动画。关闭高刷时也需要这两个同步信号。
    func scheduleEntry(_ action: @escaping () -> Void) {
        pendingEntry = action
        entryTicks = 0
        updateLink()
    }

    func cancelEntry() {
        guard pendingEntry != nil else { return }
        pendingEntry = nil
        updateLink()
    }

    private func updateLink() {
        let moving = detailInMotion || !motions.isEmpty || animations > 0
        guard (enabled && moving) || pendingEntry != nil else {
            if let link, !link.isPaused {
                link.isPaused = true
                // 极短的触摸不覆盖上一次完整采样。回调频率只在停下时发布。
                if let start = sampleStart, link.timestamp - start >= 0.2 {
                    lastCallbackRate = Int((Double(intervals) / (link.timestamp - start)).rounded())
                }
                link.preferredFrameRateRange = .default
                sampleStart = nil
            }
            if !enabled {
                link?.invalidate()
                link = nil
            }
            return
        }

        let fps = Float(maximum)
        let range: CAFrameRateRange = enabled
            ? CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
            : .default
        if let link {
            if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
            if link.isPaused { link.isPaused = false }
        } else {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = range
            // 同一条链路跨越手指跟踪和松手后的减速阶段。
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        if enabled {
            if sampleStart == nil {
                sampleStart = link.timestamp
                intervals = 0
            } else {
                intervals += 1
            }
        }
        guard let action = pendingEntry else { return }
        entryTicks += 1
        guard entryTicks >= 2 else { return }
        cancelEntry()
        action()
    }
}

struct HighRefreshRatePreference: UIViewRepresentable {
    let controller: RefreshRateController
    let enabled: Bool

    final class Anchor: UIView {
        let controller: RefreshRateController
        var enabled = false {
            didSet { if enabled != oldValue { update() } }
        }

        init(controller: RefreshRateController) {
            self.controller = controller
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        private func update() {
            controller.configure(maximum: window?.windowScene?.screen.maximumFramesPerSecond ?? 0, enabled: enabled)
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor(controller: controller) }
    func updateUIView(_ uiView: Anchor, context: Context) { uiView.enabled = enabled }
}

private struct ScrollRefresh: ViewModifier {
    @Environment(RefreshRateController.self) private var refreshRate
    @Namespace private var id

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    refreshRate.setMotion(phase.isScrolling, id: id)
                }
                .onDisappear { refreshRate.setMotion(false, id: id) }
        } else {
            content
        }
    }
}

struct MotionRefresh: ViewModifier {
    let active: Bool
    @Environment(RefreshRateController.self) private var refreshRate
    @Namespace private var id

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, active in
                refreshRate.setMotion(active, id: id)
            }
            .onDisappear { refreshRate.setMotion(false, id: id) }
    }
}

extension View {
    func highRefreshWhileScrolling() -> some View {
        modifier(ScrollRefresh())
    }
}
