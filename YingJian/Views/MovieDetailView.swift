import SwiftUI
import MovieTrackerCore

/// 详情页：海报 + 票根，背景是虚化的海报
struct MovieDetailView: View {
    let recordID: String

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var deleteOnExit = false

    var body: some View {
        let library = store.library
        if let record = library.record(id: recordID) {
            let match = library.poster(for: record)
            ScrollView {
                VStack(spacing: 26) {
                    PosterArt(path: match?.poster, title: record.title, size: "w500")
                        .frame(width: 210, height: 315)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 26, y: 16)
                        .padding(.top, 12)

                    titleBlock(record, match: match)

                    TicketStub(
                        record: record,
                        ordinal: library.ordinal(of: record.id),
                        yearOrdinal: library.yearOrdinal(of: record.id)
                    )

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("删除这条记录", systemImage: "trash")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 48)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background { Backdrop(path: match?.poster, title: record.title) }
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("删除这条记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                // 先退出再删，免得页面在转场时闪成「已删除」
                Button("删除", role: .destructive) {
                    deleteOnExit = true
                    dismiss()
                }
            } message: {
                Text("「\(record.title)」会从所有同步的设备上删除")
            }
            .onDisappear {
                if deleteOnExit { store.delete(id: recordID) }
            }
        } else {
            ContentUnavailableView("这条记录已删除", systemImage: "film")
        }
    }

    private func titleBlock(_ record: MovieRecord, match: PosterMatch?) -> some View {
        VStack(spacing: 8) {
            Text(record.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            if let caption = caption(record, match: match) {
                Text(verbatim: caption)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// TMDB 片名与本地不同时附上，再加上映年份
    private func caption(_ record: MovieRecord, match: PosterMatch?) -> String? {
        guard let match else { return nil }
        var parts: [String] = []
        if match.title != record.title { parts.append(match.title) }
        if let year = match.year { parts.append("\(year) 年上映") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// 虚化海报做底，往下渐隐到背景色
private struct Backdrop: View {
    let path: String?
    let title: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background
            PosterArt(path: path, title: title)
                .frame(height: 560)
                .frame(maxWidth: .infinity)
                .clipped()
                .blur(radius: 60, opaque: true)
                .opacity(colorScheme == .dark ? 0.7 : 0.5)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.7), location: 0.55),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
        .ignoresSafeArea()
    }
}
