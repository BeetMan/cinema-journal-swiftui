import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 分享扩展入口：接收相册、猫眼/淘票票等应用分享的票根图片，
/// 写入 App Group 共享收件箱并尝试直接唤起「影见」进入识票录入。
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareSheetView(
            model: model,
            onOpenApp: { [weak self] in self?.openMainAppAndComplete() },
            onClose: { [weak self] in self?.complete() }
        )
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        Task { await processInput() }
    }

    private func processInput() async {
        guard let image = await loadSharedImage() else {
            model.state = .failed("未读取到图片，请分享一张票根截图或照片")
            return
        }
        model.preview = image
        do {
            try SharedTicketInbox.enqueue(image)
            model.state = .ready
            // 自动尝试拉起主 App；若宿主 App 限制跳转，用户可点按钮或下次打开影见自动弹出
            openMainAppIfPossible { [weak self] opened in
                if opened {
                    self?.complete()
                }
            }
        } catch {
            model.state = .failed("导入失败：\(error.localizedDescription)")
        }
    }

    private func loadSharedImage() async -> UIImage? {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return nil }
        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let image = await loadImage(from: provider) {
                        return image
                    }
                }
            }
        }
        return nil
    }

    private func loadImage(from provider: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                if let image = item as? UIImage {
                    continuation.resume(returning: image)
                } else if let url = item as? URL {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(returning: nil)
                    }
                } else if let data = item as? Data, let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func openMainAppAndComplete() {
        openMainAppIfPossible { [weak self] _ in
            self?.complete()
        }
    }

    private func openMainAppIfPossible(completion: @escaping (Bool) -> Void) {
        let url = SharedTicketInbox.importURL
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: completion)
                return
            }
            responder = current.next
        }
        if let extensionContext {
            extensionContext.open(url, completionHandler: completion)
        } else {
            completion(false)
        }
    }

    private func complete() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

@MainActor
@Observable
private final class ShareModel {
    enum State: Equatable {
        case loading
        case ready
        case failed(String)
    }

    var state: State = .loading
    var preview: UIImage?
}

private struct ShareSheetView: View {
    let model: ShareModel
    let onOpenApp: () -> Void
    let onClose: () -> Void

    private var background: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.051, green: 0.047, blue: 0.043, alpha: 1) : UIColor(red: 0.953, green: 0.933, blue: 0.898, alpha: 1) })
    }

    private var surface: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.102, green: 0.094, blue: 0.086, alpha: 1) : UIColor(red: 1.0, green: 0.992, blue: 0.973, alpha: 1) })
    }

    private var accent: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1) : UIColor(red: 0.706, green: 0.325, blue: 0.035, alpha: 1) })
    }

    private var ink: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.957, green: 0.945, blue: 0.918, alpha: 1) : UIColor(red: 0.110, green: 0.098, blue: 0.090, alpha: 1) })
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("影见 · 识票导入")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(ink)
                Spacer()
                Button("完成", action: onClose)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
            }

            if let preview = model.preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ink.opacity(0.1), lineWidth: 1)
                    )
            }

            switch model.state {
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在接收票根图片…")
                        .font(.system(size: 14))
                        .foregroundStyle(ink.opacity(0.75))
                }
                .padding(.vertical, 8)
            case .ready:
                VStack(spacing: 12) {
                    Label("已加入影见识票队列", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                    Button(action: onOpenApp) {
                        Text("打开影见开始识别")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .foregroundStyle(.white)
                            .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Text("若系统未自动跳转，下次打开影见会自动弹出这张票根")
                        .font(.system(size: 12))
                        .foregroundStyle(ink.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
    }
}
