import SwiftUI
import UIKit

/// 每个窗口共用一个 DisplayLink：
/// - 默认模式：仅在转场/自定义动画/开屏首两帧同步期间启用弹性高刷区间（`80–max` Hz），静止时释放。
/// - 高级模式（尽可能跑满最高帧率）：在前台 `.active` 期间持续以 `max–max` Hz 请求最高刷新率，切后台自动暂停。
@MainActor
@Observable
final class RefreshRateController: NSObject {
    private(set) var maximum = 0
    private(set) var preferFullRate = false
    private(set) var measuredRate: Int?

    /// 供转场图层读取的只读高刷能力（屏幕支持 >60Hz 时自动开启）。
    var isEnabled: Bool { maximum > 60 }
    /// 供转场图层读取的屏幕上限帧率。
    var maximumFPS: Int { maximum }
    /// 是否处于锁定最高帧率模式（屏幕支持 >60Hz 且用户开启了高级选项）。
    var isFullRateActive: Bool { preferFullRate && maximum > 60 }

    var preferredRange: CAFrameRateRange {
        guard maximum > 60 else { return .default }
        let fps = Float(maximum)
        if preferFullRate {
            return CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        }
        return CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
    }

    @ObservationIgnored var detailInMotion = false {
        didSet { if detailInMotion != oldValue { updateLink() } }
    }
    @ObservationIgnored private var isForeground = true
    @ObservationIgnored private var isSamplingForUI = false
    @ObservationIgnored private var animations = 0
    @ObservationIgnored private var sampleStart: CFTimeInterval = 0
    @ObservationIgnored private var sampleFrames = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var pendingEntry: (() -> Void)?
    @ObservationIgnored private var entryTicks = 0

    func configure(maximum: Int) {
        guard self.maximum != maximum else { return }
        self.maximum = maximum
        updateLink()
    }

    func setPreferFullRate(_ enabled: Bool) {
        guard preferFullRate != enabled else { return }
        preferFullRate = enabled
        if !enabled {
            measuredRate = nil
            sampleStart = 0
            sampleFrames = 0
        }
        updateLink()
    }

    func setForeground(_ active: Bool) {
        guard isForeground != active else { return }
        isForeground = active
        sampleStart = 0
        sampleFrames = 0
        updateLink()
    }

    func setSamplingForUI(_ active: Bool) {
        guard isSamplingForUI != active else { return }
        isSamplingForUI = active
        sampleStart = 0
        sampleFrames = 0
    }

    /// 让 SwiftUI 自定义动画与共享 DisplayLink 同帧起步、同区间运行。
    func animate(_ animation: Animation?, _ changes: () -> Void) {
        guard maximum > 60, animation != nil else {
            withAnimation(animation, changes)
            return
        }
        animations += 1
        updateLink()
        withAnimation(animation, completionCriteria: .removed, changes) { [weak self] in
            guard let self else { return }
            self.animations = max(0, self.animations - 1)
            self.updateLink()
        }
    }

    /// 等待起始画面提交后再启动海报动画。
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
        let needsHighFPS = isForeground && maximum > 60 && (preferFullRate || detailInMotion || animations > 0)
        guard needsHighFPS || pendingEntry != nil else {
            link?.invalidate()
            link = nil
            sampleStart = 0
            sampleFrames = 0
            return
        }

        let range = preferredRange
        if let link {
            if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
            if link.isPaused { link.isPaused = false }
        } else {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = range
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        if isSamplingForUI && preferFullRate && maximum > 60 {
            if sampleStart == 0 {
                sampleStart = link.timestamp
                sampleFrames = 0
            } else {
                sampleFrames += 1
                let elapsed = link.timestamp - sampleStart
                if elapsed >= 0.5 {
                    let rate = Int((Double(sampleFrames) / elapsed).rounded())
                    if measuredRate != rate { measuredRate = rate }
                    sampleStart = link.timestamp
                    sampleFrames = 0
                }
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

    final class Anchor: UIView {
        let controller: RefreshRateController

        init(controller: RefreshRateController) {
            self.controller = controller
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            controller.configure(maximum: window?.windowScene?.screen.maximumFramesPerSecond ?? 0)
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor(controller: controller) }
    func updateUIView(_ uiView: Anchor, context: Context) {}
}
