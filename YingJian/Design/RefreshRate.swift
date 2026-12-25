import SwiftUI
import UIKit

/// 每个窗口共用一个 DisplayLink，仅用于探测屏幕最高刷新率及开屏转场首两帧同步。
/// 滚动交给系统 ProMotion 自动调节；自定义动画直接按 `maximumFPS` 请求弹性高刷区间。
@MainActor
@Observable
final class RefreshRateController: NSObject {
    private(set) var maximum = 0

    /// 供转场图层读取的只读高刷能力（屏幕支持 >60Hz 时自动开启）。
    var isEnabled: Bool { maximum > 60 }
    /// 供转场图层读取的屏幕上限帧率。
    var maximumFPS: Int { maximum }

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var pendingEntry: (() -> Void)?
    @ObservationIgnored private var entryTicks = 0

    func configure(maximum: Int) {
        guard self.maximum != maximum else { return }
        self.maximum = maximum
        updateLink()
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
        guard pendingEntry != nil else {
            link?.invalidate()
            link = nil
            return
        }

        let range: CAFrameRateRange
        if maximum > 60 {
            let fps = Float(maximum)
            range = CAFrameRateRange(minimum: min(80, fps), maximum: fps, preferred: fps)
        } else {
            range = .default
        }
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
