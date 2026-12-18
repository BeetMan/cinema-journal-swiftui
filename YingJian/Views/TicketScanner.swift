import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import MovieTrackerCore

/// 新增表单顶部的「从取票截图自动填写」：从相册选、拍照或粘贴一张票，交给 AI 认出各栏填进表单。
/// 与网页版录入对话框的截图识别区一致
struct TicketScanner: View {
    /// 把认出的内容填进表单，返回填了哪些栏
    let fill: (TicketDraft) -> [String]
    let openSettings: () -> Void

    @State private var phase: Phase = .idle
    @State private var image: UIImage?
    @State private var photo: PhotosPickerItem?
    @State private var showCamera = false
    @State private var task: Task<Void, Never>?

    private enum Phase: Equatable {
        case idle
        case reading
        case done([String])
        case failed(String, needsSettings: Bool)
    }

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(detailColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if phase == .reading {
                    Button("取消") { cancel() }
                        .font(.system(size: 13))
                        .buttonStyle(.borderless)
                }
            }
            if phase != .reading {
                // 一行里有好几个按钮：要用 borderless / bordered，否则点哪儿都算点整行
                HStack(spacing: 8) {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("相册", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                    if cameraAvailable {
                        Button { showCamera = true } label: {
                            Label("拍照", systemImage: "camera")
                        }
                        .buttonStyle(.bordered)
                    }
                    PasteButton(supportedContentTypes: [.image]) { providers in
                        paste(providers)
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    Spacer(minLength: 0)
                    if case .failed(_, true) = phase {
                        Button("去设置", action: openSettings)
                            .buttonStyle(.borderless)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .animation(.easeOut(duration: 0.2), value: phase)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data) {
                    read(picked)
                } else {
                    phase = .failed("这张图片读不出来，换一张试试", needsSettings: false)
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { read($0) }
                .ignoresSafeArea()
        }
        .onDisappear { task?.cancel() }
    }

    // MARK: - 显示

    @ViewBuilder
    private var thumbnail: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 46, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                }
                .overlay {
                    if phase == .reading {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.black.opacity(0.35))
                            ProgressView().tint(.white)
                        }
                    }
                }
        } else {
            Image(systemName: "text.viewfinder")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Palette.accent)
                .frame(width: 46, height: 46)
        }
    }

    private var headline: String {
        switch phase {
        case .idle: "从取票截图自动填写"
        case .reading: "正在识别…"
        case .done: "识别完成"
        case .failed(_, let needsSettings): needsSettings ? "还不能识别" : "没认出来"
        }
    }

    private var detail: String {
        switch phase {
        case .idle:
            cameraAvailable ? "选淘票票、猫眼的取票截图，或者拍下纸质票" : "选淘票票、猫眼的取票截图，或者粘贴一张"
        case .reading:
            "\(VisionSettings.provider.name) 在看这张票，通常要十几秒"
        case .done(let filled):
            filled.isEmpty ? "没认出能填的内容，换一张更清楚的试试" : "已填 \(filled.joined(separator: "、"))，请核对后保存"
        case .failed(let message, _):
            message
        }
    }

    private var detailColor: Color {
        if case .failed = phase { return .red }
        return Palette.muted
    }

    // MARK: - 识别

    private func paste(_ providers: [NSItemProvider]) {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: UIImage.self) }) else { return }
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            let pasted = object as? UIImage
            DispatchQueue.main.async {
                if let pasted { read(pasted) } else { phase = .failed("剪贴板里的图片读不出来", needsSettings: false) }
            }
        }
    }

    private func read(_ picked: UIImage) {
        image = picked
        let reader = VisionSettings.reader()
        guard reader.hasKey else {
            phase = .failed("先在设置里填 AI 识别的 API Key", needsSettings: true)
            return
        }
        guard let jpeg = picked.jpegForRecognition() else {
            phase = .failed("这张图片读不出来，换一张试试", needsSettings: false)
            return
        }
        phase = .reading
        task?.cancel()
        task = Task {
            do {
                let draft = try await reader.read(jpeg: jpeg)
                guard !Task.isCancelled else { return }
                phase = .done(fill(draft))
            } catch let error as TicketReaderError {
                guard !Task.isCancelled else { return }
                switch error {
                case .missingKey, .invalidKey, .modelNotFound:
                    phase = .failed(error.localizedDescription, needsSettings: true)
                default:
                    phase = .failed(error.localizedDescription, needsSettings: false)
                }
            } catch {
                guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
                phase = .failed(KeyChecker.describe(error, service: reader.provider.name), needsSettings: false)
            }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        image = nil
        phase = .idle
    }
}

extension UIImage {
    /// 识别用的 JPEG：最长边不超过 1600 像素，质量 0.92（与网页版一致）
    func jpegForRecognition(maxSide: CGFloat = 1600) -> Data? {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let ratio = min(1, maxSide / max(pixels.width, pixels.height))
        let target = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // 按方向画一遍，拍照的竖图不会躺着发出去
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.92)
    }
}

/// 系统相机：拍纸质票
private struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
