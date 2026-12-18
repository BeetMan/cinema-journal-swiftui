import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VisionKit
import MovieTrackerCore

/// 打开新增表单时直接触发的识票入口（首页长按底部 FAB 快捷触发）
enum InitialScanAction: Hashable {
    case photoLibrary
    case documentScan
}

/// 新增表单顶部的「识票自动填写」：从相册选、扫描纸质票或粘贴一张票，
/// 按当前模式使用本机（Apple 智能 / 规则）或云端视觉模型提取并填进表单。
struct TicketScanner: View {
    /// 选好的图，表单拿去对照
    @Binding var image: UIImage?
    var initialAction: InitialScanAction? = nil
    /// 从分享扩展传入的初始图片：打开表单即自动开始识别
    var initialImage: UIImage? = nil
    /// 从识别设置页回来时递增，触发刷新引擎标签
    var settingsRevision: Int = 0
    /// 把认出的内容填进表单，返回填了哪些栏
    let fill: (TicketScan) -> [String]
    let showImage: () -> Void
    let openSettings: () -> Void

    @Environment(MovieStore.self) private var store
    @State private var phase: Phase = .idle
    @State private var photo: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showDocumentCamera = false
    @State private var handledInitialAction = false
    @State private var engineBadge = VisionSettings.activeEngineBadge
    @State private var task: Task<Void, Never>?

    private enum Phase: Equatable {
        case idle
        case reading(String)
        case done([String], TicketScan.Source)
        case failed(String, needsSettings: Bool)
    }

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    private var engineIcon: String {
        if VisionSettings.mode == .cloud { return "cloud" }
        return OnDeviceTicketLLM.isAvailable ? "sparkles" : "text.viewfinder"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(headline)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        if !isReading {
                            Button(action: openSettings) {
                                HStack(spacing: 3) {
                                    Image(systemName: engineIcon)
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(engineBadge)
                                        .lineLimit(1)
                                }
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .foregroundStyle(Palette.accent)
                                .background(Palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("识别引擎：\(engineBadge)，点击修改")
                        }
                    }
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(detailColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if isReading {
                    Button("取消") { cancel() }
                        .font(.system(size: 13))
                        .buttonStyle(.borderless)
                        .fixedSize()
                } else if let image {
                    Button {
                        read(image)
                    } label: {
                        Label("重识", systemImage: "arrow.clockwise")
                            .labelStyle(.titleAndIcon)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .accessibilityLabel("使用当前引擎重新识别")
                } else if showsSettingsButton {
                    Button("去设置", action: openSettings)
                        .font(.system(size: 13, weight: .medium))
                        .buttonStyle(.borderless)
                        .fixedSize()
                }
            }
            if !isReading {
                HStack(spacing: 8) {
                    actionButton("相册", systemImage: "photo.on.rectangle") {
                        showPhotoPicker = true
                    }
                    if VNDocumentCameraViewController.isSupported {
                        // 纸质票：自动找边、拉正，比直接拍照好认
                        actionButton("扫描", systemImage: "doc.viewfinder") {
                            showDocumentCamera = true
                        }
                    } else if cameraAvailable {
                        actionButton("拍照", systemImage: "camera") {
                            showCamera = true
                        }
                    }
                    actionButton("粘贴", systemImage: "doc.on.clipboard") {
                        pasteFromClipboard()
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .animation(.easeOut(duration: 0.2), value: phase)
        .photosPicker(isPresented: $showPhotoPicker, selection: $photo, matching: .images)
        .onAppear {
            engineBadge = VisionSettings.activeEngineBadge
            guard !handledInitialAction else { return }
            if let initialImage {
                handledInitialAction = true
                read(initialImage)
                return
            }
            guard let initialAction else { return }
            handledInitialAction = true
            switch initialAction {
            case .photoLibrary:
                showPhotoPicker = true
            case .documentScan:
                if VNDocumentCameraViewController.isSupported {
                    showDocumentCamera = true
                } else if cameraAvailable {
                    showCamera = true
                } else {
                    showPhotoPicker = true
                }
            }
        }
        .onChange(of: settingsRevision) { _, _ in
            engineBadge = VisionSettings.activeEngineBadge
        }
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

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(Palette.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(Palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.accent.opacity(0.22), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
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
        case .idle: "识票自动填写"
        case .reading: "正在识别…"
        case .done(let filled, let source):
            if filled.isEmpty {
                "没认出来"
            } else {
                switch source {
                case .cloud: "AI 识别完成"
                case .local(let engine, _): "\(engine.label)识别完成"
                }
            }
        case .failed(_, let needsSettings): needsSettings ? "还不能识别" : "没认出来"
        }
    }

    private var detail: String {
        switch phase {
        case .idle:
            if VNDocumentCameraViewController.isSupported || cameraAvailable {
                return "选淘票票、猫眼取票截图，或扫描纸质电影票"
            }
            return "选淘票票、猫眼取票截图，或粘贴一张"
        case .reading(let stage):
            return stage
        case .done(let filled, let source):
            if filled.isEmpty {
                return "没认出能填的内容，换一张更清晰的试试，或点右上角标签切换识别引擎"
            }
            let list = "已填 \(filled.joined(separator: "、"))"
            switch source {
            case .cloud(_, let model):
                return "\(list)（\(model)），请核对后保存"
            case .local(_, nil):
                return "\(list)，请核对后保存"
            case .local(_, .notConfigured(let reason)):
                return "\(reason)，已用本机识别：\(list)"
            case .local(_, .cloudFailed(let message, _)):
                return "云端失败（\(message)），已降级本机识别：\(list)"
            }
        case .failed(let message, _):
            return message
        }
    }

    private var detailColor: Color {
        switch phase {
        case .failed: .red
        case .done(_, .local(_, .some)): .orange
        default: Palette.muted
        }
    }

    private var showsSettingsButton: Bool {
        switch phase {
        case .failed(_, true), .done(_, .local(_, .notConfigured)), .done(_, .local(_, .cloudFailed(_, true))): true
        default: false
        }
    }

    // MARK: - 识别

    private func pasteFromClipboard() {
        let board = UIPasteboard.general
        if let image = board.image {
            read(image)
            return
        }
        for type in [UTType.image.identifier, UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier] {
            if let data = board.data(forPasteboardType: type), let image = UIImage(data: data) {
                read(image)
                return
            }
        }
        phase = .failed("剪贴板里没有图片，先截图或复制一张票再试", needsSettings: false)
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
