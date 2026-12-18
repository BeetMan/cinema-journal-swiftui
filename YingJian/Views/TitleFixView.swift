import SwiftUI
import MovieTrackerCore

/// 片名纠错：疑似错别字、同一部片的不同写法、和匹配到的影片对不上的片名；也能搜索片名手动改
struct TitleFixView: View {
    @Environment(MovieStore.self) private var store
    @AppStorage(IgnoreList.titleFixes) private var ignored = IgnoreList()
    @State private var query = ""
    @State private var renaming: RenameTarget?
    @State private var picking: PosterTarget?

    var body: some View {
        let report = store.cleanup?.titles
        let fixes = (report?.fixes ?? []).filter { !ignored.contains($0.id) }
        let reviews = (report?.reviews ?? []).filter { !ignored.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                search

                if !query.isEmpty {
                    searchResults
                } else if report == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    if !fixes.isEmpty {
                        sectionTitle("建议改正", detail: "同一部片统一成一种写法，海报跟着走")
                        ForEach(fixes) { fix in
                            TitleFixCard(fix: fix, rename: { renaming = RenameTarget(title: $0) }) {
                                withAnimation { ignored.insert(fix.id) }
                            }
                        }
                    }
                    if !reviews.isEmpty {
                        sectionTitle("核对海报", detail: "这些片名和自动匹配到的影片差得比较多：可能只是译名不同，也可能配错了海报")
                            .padding(.top, fixes.isEmpty ? 0 : 14)
                        ForEach(reviews) { review in
                            ReviewCard(
                                review: review,
                                rename: { _ = withAnimation { store.renameTitle(review.title, to: review.match.title) } },
                                rematch: { picking = PosterTarget(title: review.title) },
                                ignore: { withAnimation { ignored.insert(review.id) } }
                            )
                        }
                    }
                    if fixes.isEmpty, reviews.isEmpty {
                        ContentUnavailableView(
                            "没发现问题",
                            systemImage: "checkmark.seal",
                            description: Text("可以在上面搜索片名，手动改")
                        )
                        .padding(.top, 20)
                    }
                    if !ignored.ids.isEmpty {
                        Button("恢复已忽略的 \(ignored.ids.count) 条") {
                            withAnimation { ignored = IgnoreList() }
                        }
                        .font(.system(size: 14))
                        .padding(.top, 8)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .navigationTitle("片名纠错")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.revision) { await store.refreshCleanup() }
        .sheet(item: $renaming) { TitleRenameSheet(title: $0.title) }
        .sheet(item: $picking) { PosterPickerSheet(title: $0.title) }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Palette.muted)
            TextField("搜索片名，手动改名", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .card(radius: 14)
    }

    private var searchResults: some View {
        let library = store.library
        let q = comparableName(query)
        var seen = Set<String>()
        let titles = library.records.compactMap { r -> String? in
            guard comparableName(r.title).contains(q), seen.insert(r.title).inserted else { return nil }
            return r.title
        }
        return VStack(alignment: .leading, spacing: 0) {
            if titles.isEmpty {
                Text("没有片名包含「\(query)」")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .padding(16)
            }
            ForEach(Array(titles.prefix(60).enumerated()), id: \.element) { i, title in
                Button { renaming = RenameTarget(title: title) } label: {
                    HStack(spacing: 12) {
                        PosterArt(path: library.poster(forTitle: title)?.poster, title: title, size: "w92")
                            .frame(width: 34, height: 51)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title)
                                .font(.system(size: 15))
                                .foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.leading)
                            Text("\(library.count(ofTitle: title)) 场")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "pencil")
                            .foregroundStyle(Palette.accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < min(titles.count, 60) - 1 {
                    Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 60)
                }
            }
        }
        .card()
    }

    private func sectionTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Palette.ink)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RenameTarget: Identifiable {
    let title: String
    var id: String { title }
}

struct PosterTarget: Identifiable {
    let title: String
    var id: String { title }
}

// MARK: - 建议改正

private struct TitleFixCard: View {
    let fix: TitleFix
    let rename: (String) -> Void
    let onIgnore: () -> Void

    @Environment(MovieStore.self) private var store
    @State private var keep: String

    init(fix: TitleFix, rename: @escaping (String) -> Void, onIgnore: @escaping () -> Void) {
        self.fix = fix
        self.rename = rename
        self.onIgnore = onIgnore
        _keep = State(initialValue: fix.suggested)
    }

    private var options: [String] {
        fix.titles.contains(fix.suggested) ? fix.titles : fix.titles + [fix.suggested]
    }

    var body: some View {
        let library = store.library
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                PosterArt(path: library.poster(forTitle: fix.titles[0])?.poster, title: fix.titles[0], size: "w154")
                    .frame(width: 52, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Label(fix.reason == .typo ? "疑似错别字（读音相同）" : "同一部片有几种写法",
                          systemImage: fix.reason == .typo ? "character.cursor.ibeam" : "textformat.alt")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                    VStack(spacing: 0) {
                        ForEach(options, id: \.self) { title in
                            Button { keep = title } label: { option(title, library: library) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    withAnimation {
                        for title in fix.titles where title != keep { store.renameTitle(title, to: keep) }
                    }
                } label: {
                    Text("统一为所选")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black.opacity(0.85))
                .disabled(fix.titles == [keep])
                Menu {
                    ForEach(fix.titles, id: \.self) { title in
                        Button("把「\(title)」改成…") { rename(title) }
                    }
                    Button("不用改", systemImage: "eye.slash", action: onIgnore)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 22)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("更多")
            }
        }
        .padding(16)
        .card()
    }

    private func option(_ title: String, library: Library) -> some View {
        let count = library.count(ofTitle: title)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: keep == title ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(keep == title ? Palette.accent : Palette.muted.opacity(0.6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: keep == title ? .semibold : .regular))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                Text(count > 0 ? "\(count) 场" : "TMDB 上的片名")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - 核对海报

private struct ReviewCard: View {
    let review: MatchReview
    let rename: () -> Void
    let rematch: () -> Void
    let ignore: () -> Void

    @Environment(MovieStore.self) private var store

    var body: some View {
        let count = store.library.count(ofTitle: review.title)
        HStack(alignment: .top, spacing: 14) {
            PosterArt(path: review.match.poster, title: review.match.title, size: "w154")
                .frame(width: 64, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("你的片名 · \(count) 场").eyebrow()
                    Text(review.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("匹配到的影片").eyebrow()
                    Text([review.match.title, review.match.year.map { "\($0) 年" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.ink.opacity(0.85))
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 8) {
                    Button("换海报", action: rematch)
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(.black.opacity(0.85))
                    Menu {
                        Button("改用「\(cleanedName(review.match.title))」做片名", systemImage: "character.cursor.ibeam", action: rename)
                        Button("没问题，不再提示", systemImage: "checkmark", action: ignore)
                    } label: {
                        Text("其他")
                    }
                    .buttonStyle(.bordered)
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .card()
    }
}

// MARK: - 改片名

/// 一部片的所有记录改片名；改成已有的片名就是合并成一部
struct TitleRenameSheet: View {
    let title: String

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool

    init(title: String) {
        self.title = title
        _text = State(initialValue: title)
    }

    private var target: String { cleanedName(text) }

    var body: some View {
        let library = store.library
        let count = library.count(ofTitle: title)
        let existing = target == title ? 0 : library.count(ofTitle: target)
        NavigationStack {
            Form {
                Section {
                    TextField("片名", text: $text, axis: .vertical)
                        .focused($focused)
                } footer: {
                    if existing > 0 {
                        Text("已经有 \(existing) 条「\(target)」的记录，改完会算作同一部片，共 \(count + existing) 场")
                    } else {
                        Text("会改动「\(title)」的 \(count) 条记录，海报跟着改，并同步到其他设备")
                    }
                }
                .listRowBackground(Palette.surface)
                if let match = library.poster(forTitle: title), cleanedName(match.title) != title {
                    Section("TMDB 上的片名") {
                        Button(cleanedName(match.title)) { text = cleanedName(match.title) }
                    }
                    .listRowBackground(Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle("改片名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.renameTitle(title, to: target)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(target.isEmpty || target == title)
                }
            }
        }
        .tint(Palette.accent)
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}
