import SwiftUI
import MovieTrackerCore

/// 换海报：在 TMDB 上搜，选中的影片决定这部片的海报和详情页资料（随同步分享给其他设备）
struct PosterPickerSheet: View {
    let title: String

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [TMDBCandidate] = []
    @State private var searching = false
    @State private var error: String?
    @State private var searchID = 0

    init(title: String) {
        self.title = title
        _query = State(initialValue: title)
    }

    var body: some View {
        let current = store.library.poster(forTitle: title)
        NavigationStack {
            List {
                if store.tmdbKey.isEmpty {
                    ContentUnavailableView(
                        "还没填 TMDB Key",
                        systemImage: "key",
                        description: Text("在设置 › 海报里填写后就能搜索换海报")
                    )
                    .listRowBackground(Color.clear)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
                        .listRowBackground(Palette.surface)
                } else if searching && results.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .listRowBackground(Color.clear)
                } else if results.isEmpty {
                    Text("没有找到，换个关键词试试（原名、英文名都可以）")
                        .foregroundStyle(Palette.muted)
                        .listRowBackground(Color.clear)
                }
                ForEach(results) { candidate in
                    Button {
                        store.setPoster(candidate.match, forTitle: title)
                        dismiss()
                    } label: {
                        CandidateRow(candidate: candidate, selected: candidate.match.id == current?.id)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Palette.surface)
                }
                if current != nil {
                    Section {
                        Button("不匹配任何影片（用文字海报）", role: .destructive) {
                            store.setPoster(nil, forTitle: title)
                            dismiss()
                        }
                    }
                    .listRowBackground(Palette.surface)
                }
            }
            .highRefreshWhileScrolling()
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "片名、原名或英文名")
            .onSubmit(of: .search) { searchID += 1 }
            .navigationTitle("换海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            // 打开时先按片名搜；之后每次提交搜索再搜
            .task(id: searchID) { await search() }
        }
        .tint(Palette.accent)
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !store.tmdbKey.isEmpty, !q.isEmpty else { return }
        searching = true
        defer { searching = false }
        do {
            // 不限年份：重映的老片也能找到
            results = try await TMDBClient(apiKey: store.tmdbKey).candidates(query: q, year: nil)
            error = nil
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct CandidateRow: View {
    let candidate: TMDBCandidate
    let selected: Bool

    var body: some View {
        let m = candidate.match
        HStack(alignment: .top, spacing: 12) {
            PosterArt(path: m.poster, title: m.title, size: "w154")
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    if let year = m.year {
                        Text(verbatim: String(year))
                            .font(Typeface.mono(12))
                            .foregroundStyle(Palette.muted)
                    }
                }
                if !candidate.originalTitle.isEmpty, candidate.originalTitle != m.title {
                    Text(candidate.originalTitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                if !candidate.overview.isEmpty {
                    Text(candidate.overview)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.accent)
                    .accessibilityLabel("当前")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}
