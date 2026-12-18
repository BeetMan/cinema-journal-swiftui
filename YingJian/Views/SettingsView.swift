import SwiftUI
import MovieTrackerCore

/// 设置：同步、识别电影票、海报（TMDB Key）、评分（OMDb Key）、外观
struct SettingsView: View {
    enum Route: Hashable { case sync, vision }

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(VisionSettings.providerKey) private var visionProviderID = VisionProvider.moonshot.id
    @AppStorage(VisionSettings.localOnlyKey) private var visionLocalOnly = false

    @State private var path: [Route]
    @State private var tmdbKey = ""
    @State private var keyError: Error?
    @State private var tmdbCheck: KeyCheck = .idle
    @State private var omdbKey = ""
    @State private var omdbKeyError: Error?
    @State private var omdbCheck: KeyCheck = .idle
    /// 从识别设置页回来时刷新「已填 Key」
    @State private var visionKeyFilled = false

    /// open：直接打开某一页（首页还没配同步时点同步按钮、识别时还没填 Key）
    init(open route: Route? = nil) {
        _path = State(initialValue: route.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                syncSection
                visionSection
                posterSection
                ratingSection
                Section("外观") {
                    Picker("外观", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Palette.surface)
                Section("关于") {
                    LabeledContent("观影记录", value: "\(store.records.count) 条")
                    LabeledContent("版本", value: version)
                }
                .listRowBackground(Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .sync: SyncSettingsView()
                case .vision: VisionSettingsView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { if saveKey() { dismiss() } }
                        .fontWeight(.semibold)
                }
            }
        }
        // 弹出的表单不继承首页的强调色
        .tint(Palette.accent)
        .onAppear {
            tmdbKey = store.tmdbKey
            omdbKey = store.omdbKey
        }
        .onChange(of: path) { refreshVisionStatus() }
        .onChange(of: tmdbKey) { tmdbCheck = .idle }
        .onChange(of: omdbKey) { omdbCheck = .idle }
        // 下滑关掉也保存，和系统设置的习惯一致
        .onDisappear { saveKey() }
    }

    // MARK: - 识别电影票

    private var visionSection: some View {
        Section {
            NavigationLink(value: Route.vision) {
                LabeledContent("识别方式", value: visionStatus)
            }
        } header: {
            Text("识别电影票")
        } footer: {
            Text("新增记录时从取票截图自动填写。不填 Key 也能在本机识别；填一个视觉模型的 API Key 认得更准")
        }
        .listRowBackground(Palette.surface)
        .onAppear { refreshVisionStatus() }
    }

    private var visionStatus: String {
        let provider = VisionProvider.find(visionProviderID)
        let short = provider.name.components(separatedBy: "（").first ?? provider.name
        return visionKeyFilled && !visionLocalOnly ? "本机 + \(short)" : "只在本机"
    }

    private func refreshVisionStatus() {
        visionKeyFilled = !VisionSettings.apiKey(for: .find(visionProviderID)).isEmpty
    }

    // MARK: - 评分

    private var ratingSection: some View {
        Section {
            HStack(spacing: 14) {
                Text("Key")
                    .foregroundStyle(Palette.muted)
                SecureField("OMDb API Key", text: $omdbKey, prompt: Text("OMDb API Key（可不填）"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveKey() }
            }
            KeyCheckRow(state: omdbCheck, disabled: omdbKey.trimmingCharacters(in: .whitespaces).isEmpty) {
                saveKey()
                omdbCheck = .checking
                let key = omdbKey
                Task {
                    let result = await KeyChecker.omdb(key)
                    if key == omdbKey { omdbCheck = result }
                }
            }
            if let omdbKeyError {
                Label(omdbKeyError.localizedDescription, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("IMDb 评分")
        } footer: {
            Text("详情页默认显示 TMDB 评分。在 omdbapi.com 免费申请 Key（每天 1000 次）后，再加上 IMDb、烂番茄和 Metacritic 评分。豆瓣没有开放接口，只提供跳转")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: - 同步

    private var syncSection: some View {
        Section {
            NavigationLink(value: Route.sync) {
                LabeledContent("WebDAV 同步", value: syncStatus)
            }
            if store.syncConfig != nil {
                Button {
                    Task { await store.syncNow() }
                } label: {
                    HStack {
                        Text("立即同步")
                        Spacer()
                        if store.isSyncing { ProgressView() }
                    }
                }
                .disabled(store.isSyncing)
            }
            if let error = store.syncError {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("同步")
        } footer: {
            Text("和网页版、桌面版、安卓版用同一份数据，端对端加密")
        }
        .listRowBackground(Palette.surface)
    }

    private var syncStatus: String {
        guard let config = store.syncConfig else { return "未设置" }
        if store.isSyncing { return "同步中…" }
        if store.syncError != nil { return "上次失败" }
        if let date = store.lastSyncDate { return date.formatted(.relative(presentation: .named)) }
        return config.autoSync ? "自动同步" : "已设置"
    }

    // MARK: - 海报

    private var posterSection: some View {
        Section {
            HStack(spacing: 14) {
                Text("Key")
                    .foregroundStyle(Palette.muted)
                SecureField("TMDB API Key", text: $tmdbKey, prompt: Text("TMDB API Key（v3）"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveKey() }
            }
            KeyCheckRow(state: tmdbCheck, disabled: tmdbKey.trimmingCharacters(in: .whitespaces).isEmpty) {
                saveKey()
                tmdbCheck = .checking
                let key = tmdbKey
                Task {
                    let result = await KeyChecker.tmdb(key)
                    if key == tmdbKey { tmdbCheck = result }
                }
            }
            posterStatus
        } header: {
            Text("海报")
        } footer: {
            Text("在 themoviedb.org 免费申请。填好后，缺海报的影片会自动匹配，结果随同步分享给其他设备")
        }
        .listRowBackground(Palette.surface)
    }

    @ViewBuilder
    private var posterStatus: some View {
        if let error = keyError ?? store.posterError {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        } else if !store.matchingPosterKeys.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在匹配海报，还剩 \(store.matchingPosterKeys.count) 部")
                    .foregroundStyle(Palette.muted)
            }
        } else {
            let coverage = posterCoverage
            LabeledContent("已有海报", value: "\(coverage.found) / \(coverage.films) 部")
        }
    }

    /// 有海报的影片数 / 影片总数（同名算一部）
    private var posterCoverage: (found: Int, films: Int) {
        let library = store.library
        var seen = Set<String>()
        var found = 0
        for r in library.records where seen.insert(r.title).inserted {
            if !(library.poster(for: r)?.poster ?? "").isEmpty { found += 1 }
        }
        return (found, seen.count)
    }

    @discardableResult
    private func saveKey() -> Bool {
        var ok = true
        do {
            try store.saveTMDBKey(tmdbKey)
            keyError = nil
        } catch {
            keyError = error
            ok = false
        }
        do {
            try store.saveOMDbKey(omdbKey)
            omdbKeyError = nil
        } catch {
            omdbKeyError = error
            ok = false
        }
        return ok
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }
}
