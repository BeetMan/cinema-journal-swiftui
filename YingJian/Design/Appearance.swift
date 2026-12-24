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

/// 只在系统已有界面更新时请求高帧率，静止时不额外驱动刷新。
@available(iOS 18.0, *)
struct HighRefreshRatePreference: UIViewRepresentable {
    final class Anchor: UIView {
        private lazy var link = UIUpdateLink(view: self)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let screen = window?.windowScene?.screen, screen.maximumFramesPerSecond > 60 else {
                link.isEnabled = false
                return
            }
            let fps = Float(screen.maximumFramesPerSecond)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
            link.isEnabled = true
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ uiView: Anchor, context: Context) {}
}
