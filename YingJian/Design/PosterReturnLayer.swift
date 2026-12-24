import SwiftUI
import UIKit
import QuartzCore

/// 高刷偏好（由 B 从现有窗口刷新率设置转来）
struct PosterReturnFrameRate: Equatable {
    /// 「优先高刷新率」开关是否开启
    var enabled: Bool
    /// 屏幕 maximumFramesPerSecond；<= 60 视为不支持高刷
    var maximumFPS: Int
}

/// 海报返回图层：显式 Core Animation 驱动的飞回封面，与详情背景同帧起步、同帧落位。
///
/// 边界：
/// - 只负责飞行封面的显示；不接收触摸，不产生第二个读屏元素。
/// - 不创建 `CADisplayLink` / `Timer`，沿用 B 的共享刷新率链路。
/// - 坐标由 B 换算到画布本地坐标系，本层不做 global→local 转换，也不读取控制器私有类型。
struct PosterReturnLayer: UIViewRepresentable {
    /// 会话 ID，完成回调原样回传供 B 核对
    let sessionID: UUID
    /// 缓存海报（B 保证非 nil；无缓存图时不挂载本层）
    let image: UIImage
    /// 松手当帧海报在画布本地坐标系中的实际矩形（已含拖动缩放与位移）
    let startRect: CGRect
    /// 落点矩形（画布本地坐标；票根只取左侧封面）
    let endRect: CGRect
    /// 起点四角圆角（票根靠票纸一侧为 0）
    let startRadii: RectangleCornerRadii
    /// 终点四角圆角
    let endRadii: RectangleCornerRadii
    /// 时长：`0.36 - 0.1 * drag.progress`（秒），由 B 算好传入
    let duration: TimeInterval
    /// 首页滚动引起的落点平移；更新时只重新定靶，不重启动画
    let returnOffset: CGSize
    /// 高刷偏好
    let frameRate: PosterReturnFrameRate
    /// 自然完成后的主线程回调（回传当前 sessionID）
    let onComplete: (UUID) -> Void

    /// 落态阴影（B 按入口覆盖）
    var endShadowOpacity: CGFloat = 0.16
    var endShadowRadius: CGFloat = 5
    var endShadowY: CGFloat = 5

    func makeCoordinator() -> Coordinator {
        Coordinator(sessionID: sessionID, onComplete: onComplete)
    }

    func makeUIView(context: Context) -> ContainerView {
        let view = ContainerView()
        context.coordinator.attach(view: view, representable: self)
        return view
    }

    func updateUIView(_ uiView: ContainerView, context: Context) {
        context.coordinator.sync(representable: self, view: uiView)
    }

    static func dismantleUIView(_ uiView: ContainerView, coordinator: Coordinator) {
        coordinator.teardown(view: uiView)
    }
}

/// 承载视图：穿透触摸、隐藏在无障碍树中。
final class ContainerView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        nil
    }

    private func commonInit() {
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
    }
}

extension PosterReturnLayer {
    final class Coordinator: NSObject {
        private let sessionID: UUID
        private let onComplete: (UUID) -> Void

        private weak var view: ContainerView?
        private var flightLayer: CALayer?
        private var imageLayer: CALayer?
        private var maskLayer: CAShapeLayer?
        private var borderLayer: CAShapeLayer?
        private var delegates: Set<AnimationDelegate> = []
        private var model: Model?
        private var flightActive = false
        private var completionFired = false

        private struct Model {
            var sessionID: UUID
            var image: UIImage
            var endRect: CGRect
            var endRadii: RectangleCornerRadii
            var duration: TimeInterval
            var frameRate: PosterReturnFrameRate
            var endShadowOpacity: CGFloat
            var endShadowRadius: CGFloat
            var endShadowY: CGFloat
        }

        init(sessionID: UUID, onComplete: @escaping (UUID) -> Void) {
            self.sessionID = sessionID
            self.onComplete = onComplete
        }

        // MARK: - 挂载与更新

        fileprivate func attach(view: ContainerView, representable: PosterReturnLayer) {
            self.view = view
            buildLayerTree(in: view)
            applyInitial(representable: representable)
            startFlight(representable: representable)
        }

        fileprivate func sync(representable: PosterReturnLayer, view: ContainerView) {
            guard let model else {
                attach(view: view, representable: representable)
                return
            }
            guard model.sessionID == representable.sessionID else {
                // 新会话替换：清理旧层与待回调，不触发旧 completion。
                teardown(view: view)
                attach(view: view, representable: representable)
                return
            }
            retargetIfNeeded(representable: representable, model: model)
        }

        fileprivate func teardown(view: ContainerView) {
            removeAllAnimations()
            flightLayer?.removeFromSuperlayer()
            flightLayer = nil
            imageLayer = nil
            maskLayer = nil
            borderLayer = nil
            delegates.removeAll()
            model = nil
            flightActive = false
            completionFired = false
        }

        // MARK: - 图层树

        private func buildLayerTree(in view: ContainerView) {
            let flight = CALayer()
            flight.name = "posterReturn.flight"
            flight.backgroundColor = nil

            let image = CALayer()
            image.name = "posterReturn.image"
            image.contentsGravity = .resizeAspectFill
            image.masksToBounds = true
            image.backgroundColor = Self.backgroundCGColor

            let mask = CAShapeLayer()
            mask.name = "posterReturn.mask"
            image.mask = mask

            let border = CAShapeLayer()
            border.name = "posterReturn.border"
            border.fillColor = nil
            border.lineWidth = 1
            border.strokeColor = UIColor.white.withAlphaComponent(0.1).cgColor

            flight.addSublayer(image)
            flight.addSublayer(border)
            view.layer.addSublayer(flight)

            flightLayer = flight
            imageLayer = image
            maskLayer = mask
            borderLayer = border
        }

        private func applyInitial(representable: PosterReturnLayer) {
            guard let flight = flightLayer,
                  let image = imageLayer,
                  let mask = maskLayer,
                  let border = borderLayer else { return }

            let start = representable.startRect
            let startBounds = CGRect(origin: .zero, size: start.size)
            let startPath = Self.roundedPath(bounds: startBounds, radii: representable.startRadii)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            image.contents = representable.image.cgImage
            image.contentsScale = representable.image.scale
            flight.frame = start
            image.frame = startBounds
            mask.path = startPath
            border.frame = startBounds
            border.path = startPath
            border.opacity = 1
            flight.shadowColor = UIColor.black.cgColor
            flight.shadowOpacity = 0.45
            flight.shadowRadius = 26
            flight.shadowOffset = CGSize(width: 0, height: 16)
            flight.shadowPath = startPath
            CATransaction.commit()
        }

        // MARK: - 飞行动画

        private func startFlight(representable: PosterReturnLayer) {
            guard let flight = flightLayer,
                  let image = imageLayer,
                  let mask = maskLayer,
                  let border = borderLayer else { return }

            let end = Self.landingRect(representable: representable)
            let endBounds = CGRect(origin: .zero, size: end.size)
            let endPath = Self.roundedPath(bounds: endBounds, radii: representable.endRadii)

            // 先捕获写模型终值前的可见状态（presentation 优先，模型层兜底），作为动画起点。
            let fromPosition = flight.presentation()?.position ?? flight.position
            let fromBounds = flight.presentation()?.bounds ?? flight.bounds
            let fromImageBounds = image.presentation()?.bounds ?? image.bounds
            let fromMaskPath = mask.presentation()?.path ?? mask.path
            let fromBorderPath = border.presentation()?.path ?? border.path
            let fromBorderOpacity = border.presentation()?.opacity ?? border.opacity
            let fromShadowPath = flight.presentation()?.shadowPath ?? flight.shadowPath
            let fromShadowOpacity = flight.presentation()?.shadowOpacity ?? flight.shadowOpacity
            let fromShadowRadius = flight.presentation()?.shadowRadius ?? flight.shadowRadius
            let fromShadowOffset = flight.presentation()?.shadowOffset ?? flight.shadowOffset

            // 1) 模型层先写入最终值（禁隐式动画），再从当前可见状态接续显式动画。
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            flight.position = CGPoint(x: end.midX, y: end.midY)
            flight.bounds = endBounds
            image.bounds = endBounds
            mask.path = endPath
            border.path = endPath
            border.opacity = 0
            flight.shadowPath = endPath
            flight.shadowOpacity = Float(representable.endShadowOpacity)
            flight.shadowRadius = representable.endShadowRadius
            flight.shadowOffset = CGSize(width: 0, height: representable.endShadowY)
            if image.contents == nil {
                image.contents = representable.image.cgImage
                image.contentsScale = representable.image.scale
            }
            CATransaction.commit()

            let duration = max(0.05, representable.duration)
            let timing = CAMediaTimingFunction(controlPoints: 0.30, 0.12, 0.32, 1)
            let range = Self.preferredRange(representable.frameRate)
            let delegate = AnimationDelegate(sessionID: sessionID, coordinator: self)
            delegates.insert(delegate)

            // 位置
            addAnimation(
                flight, key: "position", keyPath: "position",
                from: NSValue(cgPoint: fromPosition),
                to: NSValue(cgPoint: CGPoint(x: end.midX, y: end.midY)),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            // 容器尺寸（非等比拉伸由内部 aspectFill 裁切消化）
            addAnimation(
                flight, key: "bounds", keyPath: "bounds",
                from: NSValue(cgRect: fromBounds),
                to: NSValue(cgRect: endBounds),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            addAnimation(
                image, key: "imageBounds", keyPath: "bounds",
                from: NSValue(cgRect: fromImageBounds),
                to: NSValue(cgRect: endBounds),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            // 圆角遮罩路径（四角独立半径插值）
            addAnimation(
                mask, key: "maskPath", keyPath: "path",
                from: fromMaskPath,
                to: endPath,
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            // 描边路径与透明度过渡
            addAnimation(
                border, key: "borderPath", keyPath: "path",
                from: fromBorderPath,
                to: endPath,
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            addAnimation(
                border, key: "borderOpacity", keyPath: "opacity",
                from: NSNumber(value: fromBorderOpacity),
                to: NSNumber(value: 0),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            // 阴影路径与参数过渡到入口阴影
            addAnimation(
                flight, key: "shadowPath", keyPath: "shadowPath",
                from: fromShadowPath,
                to: endPath,
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            addAnimation(
                flight, key: "shadowOpacity", keyPath: "shadowOpacity",
                from: NSNumber(value: fromShadowOpacity),
                to: NSNumber(value: Float(representable.endShadowOpacity)),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            addAnimation(
                flight, key: "shadowRadius", keyPath: "shadowRadius",
                from: NSNumber(value: Double(fromShadowRadius)),
                to: NSNumber(value: Double(representable.endShadowRadius)),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            addAnimation(
                flight, key: "shadowOffset", keyPath: "shadowOffset",
                from: NSValue(cgSize: fromShadowOffset),
                to: NSValue(cgSize: CGSize(width: 0, height: representable.endShadowY)),
                duration: duration, timing: timing, range: range, delegate: delegate
            )

            flightActive = true
            completionFired = false
            model = Model(
                sessionID: sessionID,
                image: representable.image,
                endRect: end,
                endRadii: representable.endRadii,
                duration: representable.duration,
                frameRate: representable.frameRate,
                endShadowOpacity: representable.endShadowOpacity,
                endShadowRadius: representable.endShadowRadius,
                endShadowY: representable.endShadowY
            )
        }

        /// 同会话更新：落点/偏移/圆角/阴影变化时只对进行中的动画重新定靶，不重启、不跳变。
        private func retargetIfNeeded(representable: PosterReturnLayer, model: Model) {
            let newEnd = Self.landingRect(representable: representable)
            let targetChanged = !newEnd.equalTo(model.endRect)
                || representable.endRadii != model.endRadii
                || representable.endShadowOpacity != model.endShadowOpacity
                || representable.endShadowRadius != model.endShadowRadius
                || representable.endShadowY != model.endShadowY
                || representable.frameRate != model.frameRate
                || representable.image !== model.image

            guard flightActive, targetChanged else {
                // 飞行已结束或目标未变：仅同步模型，视图保持静止。
                self.model = model
                return
            }

            // 只清理本层私有动画，从 presentation 可见状态接续。
            removeAllAnimations()
            startFlight(representable: representable)
        }

        private func removeAllAnimations() {
            flightLayer?.removeAllAnimations()
            imageLayer?.removeAllAnimations()
            maskLayer?.removeAllAnimations()
            borderLayer?.removeAllAnimations()
        }

        private func addAnimation(
            _ layer: CALayer,
            key: String,
            keyPath: String,
            from: Any?,
            to: Any?,
            duration: CFTimeInterval,
            timing: CAMediaTimingFunction,
            range: CAFrameRateRange?,
            delegate: AnimationDelegate
        ) {
            let anim = CABasicAnimation(keyPath: keyPath)
            if let from { anim.fromValue = from }
            anim.toValue = to
            anim.duration = duration
            anim.timingFunction = timing
            anim.fillMode = .both
            anim.isRemovedOnCompletion = true
            if let range {
                anim.preferredFrameRateRange = range
            }
            anim.delegate = delegate
            layer.add(anim, forKey: "posterReturn.\(key)")
        }

        fileprivate func delegateStopped(_ delegate: AnimationDelegate, finished: Bool) {
            delegates.remove(delegate)
            guard finished, !completionFired, delegate.sessionID == sessionID else { return }
            completionFired = true
            flightActive = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onComplete(self.sessionID)
            }
        }

        // MARK: - 静态工具

        private static func landingRect(representable: PosterReturnLayer) -> CGRect {
            representable.endRect.offsetBy(dx: representable.returnOffset.width, dy: representable.returnOffset.height)
        }

        private static func preferredRange(_ fps: PosterReturnFrameRate) -> CAFrameRateRange? {
            guard fps.enabled, fps.maximumFPS > 60 else { return nil }
            let max = Float(fps.maximumFPS)
            return CAFrameRateRange(minimum: min(80, max), maximum: max, preferred: max)
        }

        private static let backgroundCGColor: CGColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: 0x0D0C0B) : UIColor(hex: 0xF3EEE5)
        }.cgColor

        /// 四角独立半径的连续包围圆角路径（标准圆弧；半径 0 的角退化为直角）。
        fileprivate static func roundedPath(bounds: CGRect, radii: RectangleCornerRadii) -> CGPath {
            let tl = clamp(radii.topLeading, in: bounds)
            let tr = clamp(radii.topTrailing, in: bounds)
            let bl = clamp(radii.bottomLeading, in: bounds)
            let br = clamp(radii.bottomTrailing, in: bounds)

            let x = bounds.minX
            let y = bounds.minY
            let w = bounds.width
            let h = bounds.height

            let path = CGMutablePath()
            path.move(to: CGPoint(x: x + tl, y: y))
            path.addLine(to: CGPoint(x: x + w - tr, y: y))
            if tr > 0 {
                path.addArc(center: CGPoint(x: x + w - tr, y: y + tr), radius: tr,
                            startAngle: -.pi / 2, endAngle: 0, clockwise: false)
            } else {
                path.addLine(to: CGPoint(x: x + w, y: y))
            }
            path.addLine(to: CGPoint(x: x + w, y: y + h - br))
            if br > 0 {
                path.addArc(center: CGPoint(x: x + w - br, y: y + h - br), radius: br,
                            startAngle: 0, endAngle: .pi / 2, clockwise: false)
            } else {
                path.addLine(to: CGPoint(x: x + w, y: y + h))
            }
            path.addLine(to: CGPoint(x: x + bl, y: y + h))
            if bl > 0 {
                path.addArc(center: CGPoint(x: x + bl, y: y + h - bl), radius: bl,
                            startAngle: .pi / 2, endAngle: .pi, clockwise: false)
            } else {
                path.addLine(to: CGPoint(x: x, y: y + h))
            }
            path.addLine(to: CGPoint(x: x, y: y + tl))
            if tl > 0 {
                path.addArc(center: CGPoint(x: x + tl, y: y + tl), radius: tl,
                            startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.closeSubpath()
            return path
        }

        private static func clamp(_ radius: CGFloat, in bounds: CGRect) -> CGFloat {
            max(0, min(radius, bounds.width / 2, bounds.height / 2))
        }
    }
}

/// 动画代理：由 Coordinator 强引用持有，回调或取消后释放。
private final class AnimationDelegate: NSObject, CAAnimationDelegate {
    let sessionID: UUID
    weak var coordinator: PosterReturnLayer.Coordinator?

    init(sessionID: UUID, coordinator: PosterReturnLayer.Coordinator) {
        self.sessionID = sessionID
        self.coordinator = coordinator
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        coordinator?.delegateStopped(self, finished: flag)
    }
}
