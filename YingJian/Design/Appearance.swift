import SwiftUI
import UIKit

/// 外观：跟随系统 / 浅色 / 深色（与网页版设置一致）
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "appearance"
    static let highRefreshRateKey = "preferHighRefreshRate"

    var id: Self { self }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    /// 直接设到窗口上：弹出的表单一起生效，切回「跟随系统」也立即恢复
    @MainActor
    func apply() {
        let style: UIUserInterfaceStyle = switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// 统计系统实际给 App 的界面更新次数，读数只在设置页显示时采集。
@MainActor
@Observable
final class RefreshRateStatus {
    var maximum = 0
    var updatesPerSecond: Int?
    @ObservationIgnored var measuring = false
}

@available(iOS 18.0, *)
struct HighRefreshRatePreference: UIViewRepresentable {
    let status: RefreshRateStatus
    let enabled: Bool

    static func range(for maximum: Int) -> CAFrameRateRange {
        let fps = Float(maximum)
        return CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
    }

    final class Anchor: UIView {
        let status: RefreshRateStatus
        private var link: UIUpdateLink?
        private var start: TimeInterval?
        private var count = 0
        var enabled = false {
            didSet { if enabled != oldValue { updateLink() } }
        }

        init(status: RefreshRateStatus) {
            self.status = status
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateLink()
        }

        private func updateLink() {
            link?.isEnabled = false
            link = nil
            start = nil
            guard let scene = window?.windowScene else { return }
            let maximum = scene.screen.maximumFramesPerSecond
            status.maximum = maximum
            guard enabled, maximum > 60 else { return }
            let link = UIUpdateLink(windowScene: scene) { [weak self] _, info in
                self?.sample(info.modelTime)
            }
            link.preferredFrameRateRange = HighRefreshRatePreference.range(for: maximum)
            link.requiresContinuousUpdates = true
            link.isEnabled = true
            self.link = link
        }

        private func sample(_ time: TimeInterval) {
            guard status.measuring else {
                start = nil
                return
            }
            guard let start else {
                start = time
                count = 0
                return
            }
            count += 1
            let elapsed = time - start
            guard elapsed >= 1 else { return }
            let rate = Int((Double(count) / elapsed).rounded())
            if status.updatesPerSecond != rate { status.updatesPerSecond = rate }
            self.start = time
            count = 0
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor(status: status) }
    func updateUIView(_ uiView: Anchor, context: Context) { uiView.enabled = enabled }
}
