import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VisionKit
import MovieTrackerCore

/// 新增表单顶部的「从取票截图自动填写」：从相册选、扫描纸质票或粘贴一张票，
/// 先在本机认一遍，填了 AI 的 Key 再交给 AI，认出的各栏填进表单。与网页版录入对话框的截图识别区对应
struct TicketScanner: View {
    /// 选好的图，表单拿去对照
    @Binding var image: UIImage?
    /// 把认出的内容填进表单，返回填了哪些栏
    let fill: (TicketScan) -> [String]
    let showImage: () -> Void
    let openSettings: () -> Void

    @Environment(MovieStore.self) private var store
    @State private var phase: Phase = .idle
    @State private var photo: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showDocumentCamera = false
    @State private var task: Task<Void, Never>?

    private enum Phase: Equatable {
        case idle
        case reading(String)
        case done([String], TicketScan.Source)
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
                if isReading {
                    Button("取消") { cancel() }
                        .font(.system(size: 13))
                        .buttonStyle(.borderless)
                }
            }
            if !isReading {
                // 一行里有好几个按钮：要用 borderless / bordered，否则点哪儿都算点整行
                HStack(spacing: 8) {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("相册", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                    if VNDocumentCameraViewController.isSupported {
                        // 纸质票：自动找边、拉正，比直接拍照好认
                        Button { showDocumentCamera = true } label: {
                            Label("扫描", systemImage: "doc.viewfinder")
                        }
                        .buttonStyle(.bordered)
                    } else if cameraAvailable {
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
                    if showsSettingsButton {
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
        .fullScreenCover(isPresented: $showDocumentCamera) {
            DocumentCamera { read($0) }
                .ignoresSafeArea()
        }
        .onDisappear { task?.cancel() }
    }

    private var isReading: Bool {
        if case .reading = phase { return true }
        return false
    }

    // MARK: - 显示

    @ViewBuilder
    private var thumbnail: some View {
        if let image {
            Button(action: showImage) {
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
                        if isReading {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.black.opacity(0.35))
                                ProgressView().tint(.white)
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !isReading {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(3)
                        }
                    }
            }
            .buttonStyle(.borderless)
            .disabled(isReading)
            .accessibilityLabel("看原图")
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
        case .done(let filled, let source):
            if filled.isEmpty { "没认出来" } else if case .ai = source { "识别完成" } else { "本机识别完成" }
        case .failed(_, let needsSettings): needsSettings ? "还不能识别" : "没认出来"
        }
    }

    private var detail: String {
        switch phase {
        case .idle:
            if VNDocumentCameraViewController.isSupported || cameraAvailable {
                return "选淘票票、猫眼的取票截图，或者扫描纸质票"
            }
            return "选淘票票、猫眼的取票截图，或者粘贴一张"
        case .reading(let stage):
            return stage
        case .done(let filled, let source):
            if filled.isEmpty {
                if case .local(.noKey) = source { return "换一张更清楚的试试；填上 AI 的 Key 能认得更准" }
                return "没认出能填的内容，换一张更清楚的试试"
            }
            let list = "已填 \(filled.joined(separator: "、"))"
            switch source {
            case .ai: return "\(list)，请核对后保存"
            case .local(.noKey): return "\(list)，请核对；填上 AI 的 Key 能认得更准"
            case .local(.localOnly): return "\(list)，请核对后保存"
            case .local(.aiFailed(let message, _)): return "AI 没认成（\(message)），先用本机认出的：\(list)"
            }
        case .failed(let message, _):
            return message
        }
    }

    private var detailColor: Color {
        switch phase {
        case .failed: .red
        case .done(_, .local(.aiFailed)): .orange
        default: Palette.muted
        }
    }

    private var showsSettingsButton: Bool {
        switch phase {
        case .failed(_, true), .done(_, .local(.noKey)), .done(_, .local(.aiFailed(_, true))): true
        default: false
        }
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
        phase = .reading("在本机读票面上的字…")
        task?.cancel()
        let regions = store.library.regions
        task = Task {
            do {
                let scan = try await TicketRecognizer.recognize(picked, knownRegions: regions) { stage in
                    phase = .reading(stage)
                }
                guard !Task.isCancelled else { return }
                phase = .done(fill(scan), scan.source)
            } catch is CancellationError {
            } catch let error as TicketScanError {
                guard !Task.isCancelled else { return }
                phase = .failed(error.message, needsSettings: error.needsSettings)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription, needsSettings: false)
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

/// 系统相机：不支持文档扫描的设备上拍纸质票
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

/// 系统的文档扫描：自动找到票的边、拉正、去阴影。扫了好几页时只用第一页
private struct DocumentCamera: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCamera

        init(_ parent: DocumentCamera) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            if scan.pageCount > 0 { parent.onImage(scan.imageOfPage(at: 0)) }
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
        }
    }
}
