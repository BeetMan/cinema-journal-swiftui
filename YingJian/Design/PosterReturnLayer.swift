import SwiftUI
import UIKit
import QuartzCore

/// 高刷偏好（由 B 从现有窗口刷新率设置转来）
struct PosterReturnFrameRate: Equatable {
    /// 「优先高刷新率」开关是否开启
    var enabled: Bool
    /// 屏幕 maximumFramesPerSecond；<= 60 视为不支持高刷
    var maximumFPS: Int
    /// 是否锁定请求最高刷新率（minimum == maximum == preferred）
    var locked: Bool = false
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
        private var sessionID: UUID
        private var onComplete: (UUID) -> Void

        private weak var view: ContainerView?
        private var offsetLayer: CALayer?
        private var flightLayer: CALayer?
        private var imageLayer: CALayer?
        private var maskLayer: CAShapeLayer?
        private var borderLayer: CAShapeLayer?
        private var usesMask = false
        private var isResettingAnimations = false
        private var delegates: Set<AnimationDelegate> = []
        private var model: Model?
        private var flightActive = false
        private var completionFired = false
        private var flightStartMediaTime: CFTimeInterval = 0
        private var flightDuration: TimeInterval = 0

        private struct Model {
            var sessionID: UUID
            var image: UIImage
            var endRect: CGRect
            var returnOffset: CGSize
            var endRadii: RectangleCornerRadii
            var duration: TimeInterval
            var frameRate: PosterReturnFrameRate
            var endShadowOpacity: CGFloat
            var endShadowRadius: CGFloat
            var endShadowY: CGFloat
        }

        private struct CapturedState {
            var flightPosition: CGPoint
            var flightBounds: CGRect
            var imageBounds: CGRect
            var imageCornerRadius: CGFloat
            var imageBorderColor: CGColor?
            var borderBounds: CGRect
            var maskPath: CGPath?
            var borderPath: CGPath?
            var borderOpacity: Float
            var shadowPath: CGPath?
            var shadowOpacity: Float
            var shadowRadius: CGFloat
            var shadowOffset: CGSize
        }

        init(sessionID: UUID, onComplete: @escaping (UUID) -> Void) {
            self.sessionID = sessionID
            self.onComplete = onComplete
        }

        // MARK: - 挂载与更新

        fileprivate func attach(view: ContainerView, representable: PosterReturnLayer) {
            self.sessionID = representable.sessionID
            self.onComplete = representable.onComplete
            self.view = view
            usesMask = Self.uniformRadius(of: representable.startRadii) == nil
                || Self.uniformRadius(of: representable.endRadii) == nil
            buildLayerTree(in: view, usesMask: usesMask)
            applyInitial(representable: representable, in: view)
            startFlight(representable: representable, fromCaptured: nil, duration: representable.duration)
        }

        fileprivate func sync(representable: PosterReturnLayer, view: ContainerView) {
            self.view = view
            self.onComplete = representable.onComplete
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
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer?.backgroundColor = Self.backgroundCGColor(for: view.traitCollection)
            CATransaction.commit()
            retargetIfNeeded(representable: representable, model: model)
        }

        fileprivate func teardown(view: ContainerView) {
            isResettingAnimations = true
            removeAllAnimations()
            isResettingAnimations = false
            offsetLayer?.removeFromSuperlayer()
            offsetLayer = nil
            flightLayer = nil
            imageLayer = nil
            maskLayer = nil
            borderLayer = nil
            usesMask = false
            delegates.removeAll()
            model = nil
            flightActive = false
            completionFired = false
            flightStartMediaTime = 0
            flightDuration = 0
        }

        // MARK: - 图层树

        private func buildLayerTree(in view: ContainerView, usesMask: Bool) {
            let offset = CALayer()
            offset.name = "posterReturn.offset"
            offset.anchorPoint = .zero
            offset.position = .zero
            offset.masksToBounds = false

            let flight = CALayer()
            flight.name = "posterReturn.flight"
            flight.backgroundColor = nil

            let image = CALayer()
            image.name = "posterReturn.image"
            image.anchorPoint = .zero
            image.position = .zero
            image.contentsGravity = .resizeAspectFill
            image.cornerCurve = .continuous
            image.masksToBounds = true
            image.backgroundColor = Self.backgroundCGColor(for: view.traitCollection)

            flight.addSublayer(image)
            offset.addSublayer(flight)
            view.layer.addSublayer(offset)

            offsetLayer = offset
            flightLayer = flight
            imageLayer = image
            configureMaskLayers(usesMask: usesMask)
        }

        private func configureMaskLayers(usesMask: Bool) {
            guard let flight = flightLayer, let image = imageLayer else { return }
            self.usesMask = usesMask
            if usesMask {
                let mask = maskLayer ?? {
                    let layer = CAShapeLayer()
                    layer.name = "posterReturn.mask"
                    layer.anchorPoint = .zero
                    layer.position = .zero
                    return layer
                }()
                let border = borderLayer ?? {
                    let layer = CAShapeLayer()
                    layer.name = "posterReturn.border"
                    layer.anchorPoint = .zero
                    layer.position = .zero
                    layer.fillColor = nil
                    layer.lineWidth = 1
                    layer.strokeColor = UIColor.white.withAlphaComponent(0.1).cgColor
                    return layer
                }()
                image.mask = mask
                image.cornerRadius = 0
                image.borderWidth = 0
                image.borderColor = nil
                if border.superlayer !== flight {
                    flight.addSublayer(border)
                }
                maskLayer = mask
                borderLayer = border
            } else {
                image.mask = nil
                borderLayer?.removeFromSuperlayer()
                maskLayer = nil
                borderLayer = nil
                image.borderWidth = 1
            }
        }

        private func applyInitial(representable: PosterReturnLayer, in view: ContainerView) {
            guard let offset = offsetLayer,
                  let flight = flightLayer,
                  let image = imageLayer else { return }

            let start = representable.startRect
            let startBounds = CGRect(origin: .zero, size: start.size)
            let startPath = Self.roundedPath(bounds: startBounds, radii: representable.startRadii)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            offset.position = CGPoint(x: representable.returnOffset.width, y: representable.returnOffset.height)
            image.contents = representable.image.cgImage
            image.contentsScale = representable.image.scale
            image.backgroundColor = Self.backgroundCGColor(for: view.traitCollection)
            flight.bounds = startBounds
            flight.position = CGPoint(x: start.midX, y: start.midY)
            image.bounds = startBounds
            if usesMask, let mask = maskLayer, let border = borderLayer {
                image.cornerRadius = 0
                image.borderWidth = 0
                image.borderColor = nil
                mask.path = startPath
                border.bounds = startBounds
                border.path = startPath
                border.opacity = 1
            } else {
                let startUniform = Self.uniformRadius(of: representable.startRadii) ?? 0
                image.cornerRadius = Self.clamp(startUniform, in: startBounds)
                image.borderWidth = 1
                image.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
            }
            flight.shadowColor = UIColor.black.cgColor
            flight.shadowOpacity = 0.45
            flight.shadowRadius = 26
            flight.shadowOffset = CGSize(width: 0, height: 16)
            flight.shadowPath = startPath
            CATransaction.commit()
        }

        private func captureState() -> CapturedState? {
            guard let flight = flightLayer,
                  let image = imageLayer else { return nil }
            let imagePresentation = image.presentation()
            let maskPresentation = maskLayer?.presentation()
            let borderPresentation = borderLayer?.presentation()
            let flightPresentation = flight.presentation()
            return CapturedState(
                flightPosition: flightPresentation?.position ?? flight.position,
                flightBounds: flightPresentation?.bounds ?? flight.bounds,
                imageBounds: imagePresentation?.bounds ?? image.bounds,
                imageCornerRadius: imagePresentation?.cornerRadius ?? image.cornerRadius,
                imageBorderColor: imagePresentation?.borderColor ?? image.borderColor,
                borderBounds: borderPresentation?.bounds ?? borderLayer?.bounds ?? .zero,
                maskPath: maskPresentation?.path ?? maskLayer?.path,
                borderPath: borderPresentation?.path ?? borderLayer?.path,
                borderOpacity: borderPresentation?.opacity ?? borderLayer?.opacity ?? 0,
                shadowPath: flightPresentation?.shadowPath ?? flight.shadowPath,
                shadowOpacity: flightPresentation?.shadowOpacity ?? flight.shadowOpacity,
                shadowRadius: flightPresentation?.shadowRadius ?? flight.shadowRadius,
                shadowOffset: flightPresentation?.shadowOffset ?? flight.shadowOffset
            )
        }

        // MARK: - 飞行动画

        private func startFlight(
            representable: PosterReturnLayer,
            fromCaptured: CapturedState?,
            duration requestedDuration: TimeInterval
        ) {
            guard let flight = flightLayer,
                  let image = imageLayer else { return }

            let end = representable.endRect
            let endBounds = CGRect(origin: .zero, size: end.size)
            let endPath = Self.roundedPath(bounds: endBounds, radii: representable.endRadii)
            let endUniform = Self.uniformRadius(of: representable.endRadii)

            // 先捕获写模型终值前的可见状态（presentation 优先，模型层兜底），作为动画起点。
            guard let from = fromCaptured ?? captureState() else { return }

            // 1) 模型层先写入最终值（禁隐式动画），再从当前可见状态接续显式动画。
            let endRadius = endUniform.map { Self.clamp($0, in: endBounds) } ?? 0
            let endBorderColor = UIColor.white.withAlphaComponent(0).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            flight.position = CGPoint(x: end.midX, y: end.midY)
            flight.bounds = endBounds
            image.bounds = endBounds
            if usesMask, let mask = maskLayer, let border = borderLayer {
                image.cornerRadius = 0
                image.borderWidth = 0
                image.borderColor = nil
                mask.path = endPath
                border.bounds = endBounds
                border.path = endPath
                border.opacity = 0
            } else {
                image.cornerRadius = endRadius
                image.borderWidth = 1
                image.borderColor = endBorderColor
            }
            flight.shadowPath = endPath
            flight.shadowOpacity = Float(representable.endShadowOpacity)
            flight.shadowRadius = representable.endShadowRadius
            flight.shadowOffset = CGSize(width: 0, height: representable.endShadowY)
            if image.contents == nil || model?.image !== representable.image {
                image.contents = representable.image.cgImage
                image.contentsScale = representable.image.scale
            }
            CATransaction.commit()

            let duration = max(0.05, requestedDuration)
            let timing = CAMediaTimingFunction(controlPoints: 0.30, 0.12, 0.32, 1)
            let range = Self.preferredRange(representable.frameRate)
            let delegate = AnimationDelegate(sessionID: sessionID, coordinator: self)
            delegates.insert(delegate)

            // 位置（唯一驱动完成回调的主动画）
            addAnimation(
                flight, key: "position", keyPath: "position",
                from: NSValue(cgPoint: from.flightPosition),
                to: NSValue(cgPoint: CGPoint(x: end.midX, y: end.midY)),
                duration: duration, timing: timing, range: range, delegate: delegate
            )
            // 容器尺寸（非等比拉伸由内部 aspectFill 裁切消化）
            addAnimation(
                flight, key: "bounds", keyPath: "bounds",
                from: NSValue(cgRect: from.flightBounds),
                to: NSValue(cgRect: endBounds),
                duration: duration, timing: timing, range: range, delegate: nil
            )
            addAnimation(
                image, key: "imageBounds", keyPath: "bounds",
                from: NSValue(cgRect: from.imageBounds),
                to: NSValue(cgRect: endBounds),
                duration: duration, timing: timing, range: range, delegate: nil
            )
            if usesMask, let mask = maskLayer, let border = borderLayer {
                let fallbackRadii = RectangleCornerRadii(
                    topLeading: from.imageCornerRadius,
                    bottomLeading: from.imageCornerRadius,
                    bottomTrailing: from.imageCornerRadius,
                    topTrailing: from.imageCornerRadius
                )
                let fromMaskPath = from.maskPath ?? Self.roundedPath(bounds: from.imageBounds, radii: fallbackRadii)
                let fromBorderPath = from.borderPath ?? fromMaskPath
                let fromBorderBounds = from.borderBounds.isEmpty ? from.imageBounds : from.borderBounds
                let fromBorderOpacity: Float
                if from.maskPath != nil {
                    fromBorderOpacity = from.borderOpacity
                } else if let color = from.imageBorderColor {
                    fromBorderOpacity = Float(min(1, max(0, color.alpha / 0.1)))
                } else {
                    fromBorderOpacity = 0
                }
                addAnimation(
                    border, key: "borderBounds", keyPath: "bounds",
                    from: NSValue(cgRect: fromBorderBounds),
                    to: NSValue(cgRect: endBounds),
                    duration: duration, timing: timing, range: range, delegate: nil
                )
                // 圆角遮罩路径（四角独立半径插值）
                addAnimation(
                    mask, key: "maskPath", keyPath: "path",
                    from: fromMaskPath,
                    to: endPath,
                    duration: duration, timing: timing, range: range, delegate: nil
                )
                // 描边路径与透明度过渡
                addAnimation(
                    border, key: "borderPath", keyPath: "path",
                    from: fromBorderPath,
                    to: endPath,
                    duration: duration, timing: timing, range: range, delegate: nil
                )
                addAnimation(
                    border, key: "borderOpacity", keyPath: "opacity",
                    from: NSNumber(value: fromBorderOpacity),
                    to: NSNumber(value: 0),
                    duration: duration, timing: timing, range: range, delegate: nil
                )
            } else {
                // 对称圆角快路径：原生连续圆角与边框动画，避免 CAShapeLayer mask 离屏 pass。
                let fromRadius = from.maskPath != nil
                    ? endRadius
                    : from.imageCornerRadius
                let fromBorderColor: CGColor
                if let color = from.imageBorderColor {
                    fromBorderColor = color
                } else {
                    let alpha = CGFloat(min(1, max(0, from.borderOpacity))) * 0.1
                    fromBorderColor = UIColor.white.withAlphaComponent(alpha).cgColor
                }
                addAnimation(
                    image, key: "cornerRadius", keyPath: "cornerRadius",
                    from: NSNumber(value: Double(fromRadius)),
                    to: NSNumber(value: Double(endRadius)),
                    duration: duration, timing: timing, range: range, delegate: nil
                )
                addAnimation(
                    image, key: "borderColor", keyPath: "borderColor",
                    from: fromBorderColor,
                    to: endBorderColor,
                    duration: duration, timing: timing, range: range, delegate: nil
                )
            }
            // 阴影路径与参数过渡到入口阴影
            addAnimation(
                flight, key: "shadowPath", keyPath: "shadowPath",
                from: from.shadowPath,
                to: endPath,
                duration: duration, timing: timing, range: range, delegate: nil
            )
            addAnimation(
                flight, key: "shadowOpacity", keyPath: "shadowOpacity",
                from: NSNumber(value: from.shadowOpacity),
                to: NSNumber(value: Float(representable.endShadowOpacity)),
                duration: duration, timing: timing, range: range, delegate: nil
            )
            addAnimation(
                flight, key: "shadowRadius", keyPath: "shadowRadius",
                from: NSNumber(value: Double(from.shadowRadius)),
                to: NSNumber(value: Double(representable.endShadowRadius)),
                duration: duration, timing: timing, range: range, delegate: nil
            )
            addAnimation(
                flight, key: "shadowOffset", keyPath: "shadowOffset",
                from: NSValue(cgSize: from.shadowOffset),
                to: NSValue(cgSize: CGSize(width: 0, height: representable.endShadowY)),
                duration: duration, timing: timing, range: range, delegate: nil
            )

            flightActive = true
            completionFired = false
            flightStartMediaTime = CACurrentMediaTime()
            flightDuration = duration
            model = Model(
                sessionID: sessionID,
                image: representable.image,
                endRect: end,
                returnOffset: representable.returnOffset,
                endRadii: representable.endRadii,
                duration: representable.duration,
                frameRate: representable.frameRate,
                endShadowOpacity: representable.endShadowOpacity,
                endShadowRadius: representable.endShadowRadius,
                endShadowY: representable.endShadowY
            )
        }

        /// 同会话更新：
        /// - 仅 `returnOffset` 变化时直接平移外层 `offsetLayer.position`，不移除也不重启飞行动画。
        /// - 落点/圆角/阴影/帧率/图片变化时，先捕获 `presentation()` 可见状态再移除旧动画，用剩余时长平滑接续。
        private func retargetIfNeeded(representable: PosterReturnLayer, model: Model) {
            var updatedModel = model
            if representable.returnOffset != model.returnOffset {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                offsetLayer?.position = CGPoint(
                    x: representable.returnOffset.width,
                    y: representable.returnOffset.height
                )
                CATransaction.commit()
                updatedModel.returnOffset = representable.returnOffset
            }

            let targetChanged = !representable.endRect.equalTo(model.endRect)
                || representable.endRadii != model.endRadii
                || representable.endShadowOpacity != model.endShadowOpacity
                || representable.endShadowRadius != model.endShadowRadius
                || representable.endShadowY != model.endShadowY
                || representable.frameRate != model.frameRate
                || representable.image !== model.image

            guard flightActive, targetChanged else {
                // 仅偏移变化、飞行已结束或目标未变：不重启飞行动画。
                self.model = updatedModel
                return
            }

            // 必须先捕获 presentation()，再 removeAllAnimations()，否则 presentation 会退化为旧模型终值。
            let captured = captureState()
            let elapsed = CACurrentMediaTime() - flightStartMediaTime
            let remaining = max(0.05, flightDuration - elapsed)
            isResettingAnimations = true
            removeAllAnimations()
            isResettingAnimations = false
            let nextUsesMask = Self.uniformRadius(of: representable.endRadii) == nil
                || (Self.uniformRadius(of: representable.startRadii) == nil && usesMask)
            if nextUsesMask != usesMask {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                configureMaskLayers(usesMask: nextUsesMask)
                CATransaction.commit()
            }
            startFlight(representable: representable, fromCaptured: captured, duration: remaining)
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
            delegate: AnimationDelegate?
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
            // 非主动重置/销毁时的系统取消（如切后台、图层重挂）也必须收尾，避免浮层永久悬空。
            guard !isResettingAnimations, !completionFired, delegate.sessionID == sessionID else { return }
            completionFired = true
            flightActive = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onComplete(self.sessionID)
            }
        }

        // MARK: - 静态工具

        private static func preferredRange(_ fps: PosterReturnFrameRate) -> CAFrameRateRange? {
            guard fps.enabled, fps.maximumFPS > 60 else { return nil }
            let max = Float(fps.maximumFPS)
            let minFPS: Float = fps.locked ? max : min(80, max)
            return CAFrameRateRange(minimum: minFPS, maximum: max, preferred: max)
        }

        private static func backgroundCGColor(for traits: UITraitCollection) -> CGColor {
            let color = traits.userInterfaceStyle == .dark ? UIColor(hex: 0x0D0C0B) : UIColor(hex: 0xF3EEE5)
            return color.cgColor
        }

        /// 四角圆角一致时返回统一半径（误差 < 0.01pt），用于走原生 cornerRadius 无 mask 快路径。
        fileprivate static func uniformRadius(of radii: RectangleCornerRadii) -> CGFloat? {
            let base = radii.topLeading
            if abs(radii.topTrailing - base) < 0.01,
               abs(radii.bottomLeading - base) < 0.01,
               abs(radii.bottomTrailing - base) < 0.01 {
                return base
            }
            return nil
        }

        /// 四角独立半径的圆角路径：固定拓扑（move + 4×(line + curve) + close），
        /// 保证圆角与票根直角（半径 0）之间在 CAShapeLayer.path 上平滑插值无跳变。
        fileprivate static func roundedPath(bounds: CGRect, radii: RectangleCornerRadii) -> CGPath {
            let k: CGFloat = 0.5522847498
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

            // Top edge + top-right corner
            path.addLine(to: CGPoint(x: x + w - tr, y: y))
            path.addCurve(
                to: CGPoint(x: x + w, y: y + tr),
                control1: CGPoint(x: x + w - tr + tr * k, y: y),
                control2: CGPoint(x: x + w, y: y + tr - tr * k)
            )

            // Right edge + bottom-right corner
            path.addLine(to: CGPoint(x: x + w, y: y + h - br))
            path.addCurve(
                to: CGPoint(x: x + w - br, y: y + h),
                control1: CGPoint(x: x + w, y: y + h - br + br * k),
                control2: CGPoint(x: x + w - br + br * k, y: y + h)
            )

            // Bottom edge + bottom-left corner
            path.addLine(to: CGPoint(x: x + bl, y: y + h))
            path.addCurve(
                to: CGPoint(x: x, y: y + h - bl),
                control1: CGPoint(x: x + bl - bl * k, y: y + h),
                control2: CGPoint(x: x, y: y + h - bl + bl * k)
            )

            // Left edge + top-left corner
            path.addLine(to: CGPoint(x: x, y: y + tl))
            path.addCurve(
                to: CGPoint(x: x + tl, y: y),
                control1: CGPoint(x: x, y: y + tl - tl * k),
                control2: CGPoint(x: x + tl - tl * k, y: y)
            )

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
