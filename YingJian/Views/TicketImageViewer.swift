import SwiftUI
import UIKit

/// 识别用的原图，和表单对照着核对：宽屏时在表单右边，窄屏时从下面拉出半屏。双指缩放，双击放大
struct TicketImageViewer: View {
    let image: UIImage
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("原图")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("双指放大看细节")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 28, height: 28)
                        .background(Palette.ink.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起原图")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            ZoomingImage(image: image)
                .background(Color.black.opacity(0.04))
        }
        .background(Palette.background)
    }
}

/// UIScrollView 做的缩放：宽度铺满、长截图上下滑，比可视区矮的居中
private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingImageView { ZoomingImageView(image: image) }

    func updateUIView(_ view: ZoomingImageView, context: Context) { view.show(image) }
}

final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var laidOutWidth: CGFloat = 0

    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        bouncesZoom = true
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        imageView.image = image
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        laidOutWidth = 0
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image, bounds.width > 0, image.size.width > 0 else { return }
        if laidOutWidth != bounds.width {
            laidOutWidth = bounds.width
            zoomScale = 1
            imageView.frame = CGRect(
                x: 0, y: 0,
                width: bounds.width,
                height: (bounds.width * image.size.height / image.size.width).rounded()
            )
            contentSize = imageView.frame.size
        }
        centerContent()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    private func centerContent() {
        let inset = UIEdgeInsets(
            top: max(0, (bounds.height - contentSize.height) / 2), left: max(0, (bounds.width - contentSize.width) / 2),
            bottom: 0, right: 0
        )
        if contentInset != inset { contentInset = inset }
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = gesture.location(in: imageView)
        let scale: CGFloat = 3
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
