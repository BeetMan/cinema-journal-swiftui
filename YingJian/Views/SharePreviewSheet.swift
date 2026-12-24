import SwiftUI
import UIKit
import Photos
import UniformTypeIdentifiers
import MovieTrackerCore

struct ShareablePNG: Transferable, Sendable {
    let data: Data
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.data
        }
        .suggestedFileName { item in
            item.filename
        }
    }
}

/// 分享图片预览弹窗：切换深浅风格、票根版式或报告年份，一键系统分享或保存到相册
struct SharePreviewSheet: View {
    enum Mode {
        case ticket(record: MovieRecord)
        case annualReview(year: Int, availableYears: [Int])
    }

    let mode: Mode

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var style: ShareCardStyle = .dark
    @State private var ticketLayout: TicketCardLayout = .portrait
    @State private var reviewYear: Int
    @State private var rendered: UIImage?
    @State private var pngData: Data?
    @State private var isRendering = false
    @State private var saveState: SaveState = .idle

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    private struct RenderKey: Equatable {
        let revision: Int
        let style: ShareCardStyle
        let layout: TicketCardLayout
        let year: Int
    }

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .ticket(let record):
            _reviewYear = State(initialValue: MovieStats.viewingYear(of: record))
        case .annualReview(let year, _):
            _reviewYear = State(initialValue: year)
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .ticket: "分享票根"
        case .annualReview: "\(reviewYear) 年度报告"
        }
    }

    private var exportFilename: String {
        switch mode {
        case .ticket(let record):
            let cleanTitle = record.title
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let base = cleanTitle.isEmpty ? "影见票根" : "\(cleanTitle)-票根"
            return "\(base).png"
        case .annualReview:
            return "\(reviewYear)观影报告.png"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controlsBar
                Rectangle().fill(Palette.hairline).frame(height: 1)

                ScrollView {
                    VStack(spacing: 16) {
                        if let rendered {
                            Image(uiImage: rendered)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                                .opacity(isRendering ? 0.55 : 1)
                                .overlay {
                                    if isRendering {
                                        ProgressView()
                                            .tint(Palette.accent)
                                            .padding(12)
                                            .background(.ultraThinMaterial, in: Circle())
                                    }
                                }
                        } else {
                            VStack(spacing: 12) {
                                ProgressView()
                                    .tint(Palette.accent)
                                Text("正在生成分享图…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Palette.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 280)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .highRefreshWhileScrolling()
            }
            .background(Palette.background)
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
            .task(id: RenderKey(revision: store.revision, style: style, layout: ticketLayout, year: reviewYear)) {
                await renderCard()
            }
        }
        .tint(Palette.accent)
    }

    // MARK: - 顶部选项栏

    private var controlsBar: some View {
        HStack(spacing: 12) {
            Picker("风格", selection: $style) {
                ForEach(ShareCardStyle.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 160)

            Spacer(minLength: 8)

            switch mode {
            case .ticket:
                Picker("版式", selection: $ticketLayout) {
                    ForEach(TicketCardLayout.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)

            case .annualReview(_, let availableYears):
                if availableYears.count > 1 {
                    Menu {
                        ForEach(availableYears, id: \.self) { y in
                            Button {
                                reviewYear = y
                            } label: {
                                if y == reviewYear {
                                    Label("\(String(y)) 年", systemImage: "checkmark")
                                } else {
                                    Text(verbatim: "\(y) 年")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: "\(reviewYear) 年")
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Palette.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - 底部操作栏

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if case .failed(let message) = saveState {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 12) {
                Button {
                    saveToPhotoLibrary()
                } label: {
                    HStack(spacing: 6) {
                        switch saveState {
                        case .saving:
                            ProgressView().controlSize(.small)
                            Text("正在保存…")
                        case .saved:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color(light: 0x059669, dark: 0x34D399))
                            Text("已保存到相册")
                        case .idle, .failed:
                            Image(systemName: "square.and.arrow.down")
                            Text("保存相册")
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Palette.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(rendered == nil || saveState == .saving)

                if let rendered, let pngData {
                    ShareLink(
                        item: ShareablePNG(data: pngData, filename: exportFilename),
                        preview: SharePreview(exportFilename, image: Image(uiImage: rendered))
                    ) {
                        shareLabel
                    }
                    .buttonStyle(.plain)
                } else {
                    shareLabel
                        .opacity(0.45)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.bar)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
    }

    private var shareLabel: some View {
        Label("分享图片", systemImage: "square.and.arrow.up")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 渲染与保存

    @MainActor
    private func renderCard() async {
        isRendering = true
        saveState = .idle
        defer { isRendering = false }

        let image: UIImage?
        switch mode {
        case .ticket(let record):
            image = await ShareCardRenderer.renderTicket(
                record: record,
                library: store.library,
                style: style,
                layout: ticketLayout
            )
        case .annualReview:
            image = await ShareCardRenderer.renderAnnualReview(
                records: store.records,
                year: reviewYear,
                library: store.library,
                style: style
            )
        }

        guard !Task.isCancelled else { return }
        if let image {
            rendered = image
            pngData = image.pngData()
        }
    }

    private func saveToPhotoLibrary() {
        guard let rendered else { return }
        saveState = .saving
        Task {
            do {
                try await PhotoLibrarySaver.save(image: rendered)
                saveState = .saved
            } catch {
                saveState = .failed(error.localizedDescription)
            }
        }
    }
}

private enum PhotoLibrarySaver {
    enum SaveError: LocalizedError {
        case denied

        var errorDescription: String? {
            switch self {
            case .denied:
                return "没有写入相册权限，请在系统「设置 → 影见 → 照片」中允许添加照片"
            }
        }
    }

    static func save(image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.denied
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}
