import SwiftUI
import UniformTypeIdentifiers
import MovieTrackerCore

/// 设置：同步、识别电影票、海报（TMDB Key）、评分（OMDb Key）、外观
struct SettingsView: View {
    enum Route: Hashable { case sync, vision }

    @Environment(MovieStore.self) private var store
    @Environment(RefreshRateController.self) private var refreshRate
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(VisionSettings.modeKey) private var visionModeRaw = ""
    @AppStorage(VisionSettings.providerKey) private var visionProviderID = VisionProvider.deepseek.id

    @State private var path: [Route]
    @State private var tmdbDraft: String?
    private var tmdbKey: String { tmdbDraft ?? store.tmdbKey }
    @State private var keyError: Error?
    @State private var tmdbCheck: KeyCheck = .idle
    @State private var omdbDraft: String?
    private var omdbKey: String { omdbDraft ?? store.omdbKey }
    @State private var omdbKeyError: Error?
    @State private var omdbCheck: KeyCheck = .idle
    /// 从识别设置页回来时刷新摘要
    @State private var visionSummary = VisionSettings.settingsSummary
    @State private var exportItem: ExportItem?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var pendingImport: ParsedImport?
    @State private var transferNotice: TransferNotice?

    private struct ExportItem {
        let document: BackupFileDocument
        let contentType: UTType
        let filename: String
    }

    private enum TransferNotice: Equatable {
        case success(String)
        case failure(String)
    }

    /// open：直接打开某一页（首页还没配同步时点同步按钮、识别时还没填 Key）
    init(open route: Route? = nil) {
        _path = State(initialValue: route.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                syncSection
                dataSection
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
                if refreshRate.maximum > 0 {
                    HighRefreshRateSetting()
                }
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
        .onChange(of: path) {
            refreshVisionStatus()
            if path.last == .sync && !saveKey() { path.removeLast() }
        }
        .onChange(of: tmdbKey) { tmdbCheck = .idle }
        .onChange(of: omdbKey) { omdbCheck = .idle }
        .onDisappear {
            if !saveKey() { store.saveError = (keyError ?? omdbKeyError)?.localizedDescription }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportItem?.document,
            contentType: exportItem?.contentType ?? .json,
            defaultFilename: exportItem?.filename ?? "影见观影记录.json"
        ) { result in
            exportItem = nil
            switch result {
            case .success:
                transferNotice = .success("已导出备份文件")
            case .failure(let error):
                transferNotice = .failure("导出失败：\(error.localizedDescription)")
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .confirmationDialog(
            pendingImport?.isFullBackup == true ? "导入完整备份" : "导入观影记录",
            isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
            titleVisibility: .visible,
            presenting: pendingImport
        ) { parsed in
            let isBackup = parsed.isFullBackup || !parsed.posters.isEmpty || !parsed.cinemaCorrections.isEmpty || parsed.settings != nil
            Button(isBackup ? "合并导入（去重，合并海报与设置）" : "合并导入（保留现有，自动去重）") {
                do {
                    if isBackup {
                        let res = try store.mergeBackup(parsed)
                        resetImportedDrafts(parsed.settings)
                        var parts = ["已合并 \(res.added) 条（跳过 \(res.skipped) 条重复）"]
                        if res.posterCount > 0 { parts.append("海报 \(res.posterCount) 项") }
                        if res.appliedSettings { parts.append("已恢复偏好设置") }
                        transferNotice = .success(parts.joined(separator: "，"))
                    } else {
                        let res = try store.mergeImported(parsed.records)
                        transferNotice = .success("已合并导入 \(res.added) 条（跳过 \(res.skipped) 条重复）")
                    }
                } catch {
                    transferNotice = .failure("未能保存导入记录：\(error.localizedDescription)")
                }
                pendingImport = nil
            }
            Button(isBackup ? "替换全部记录（保留/合并海报与设置）" : "替换全部现有记录", role: .destructive) {
                do {
                    if isBackup {
                        try store.replaceBackup(parsed)
                        resetImportedDrafts(parsed.settings)
                        transferNotice = .success("已恢复备份（\(parsed.records.count) 条记录）")
                    } else {
                        try store.replaceImported(parsed.records)
                        transferNotice = .success("已替换导入 \(parsed.records.count) 条记录")
                    }
                } catch {
                    transferNotice = .failure("未能保存导入记录：\(error.localizedDescription)")
                }
                pendingImport = nil
            }
            Button("取消", role: .cancel) {
                pendingImport = nil
            }
        } message: { parsed in
            let droppedNote = parsed.dropped > 0 ? "，忽略 \(parsed.dropped) 条空片名" : ""
            let posterNote = parsed.posters.isEmpty ? "" : "、\(parsed.posters.count) 条海报缓存"
            let locationNote = parsed.cinemaCorrections.isEmpty ? "" : "、影院位置校正"
            let settingsNote = parsed.settings == nil ? "" : "及本机偏好设置"
            Text("读取到 \(parsed.records.count) 条有效记录\(posterNote)\(locationNote)\(settingsNote)\(droppedNote)。\(keyImportNote(parsed.settings))请选择导入方式。")
        }
    }

    // MARK: - 识别电影票

    private var visionSection: some View {
        Section {
            NavigationLink(value: Route.vision) {
                LabeledContent("识别方式", value: visionSummary)
            }
        } header: {
            Text("识别电影票")
        } footer: {
            Text("新增记录时可从取票截图或纸质票自动填写。支持离线本机识别，也支持接入云端视觉模型。")
        }
        .listRowBackground(Palette.surface)
        .onAppear { refreshVisionStatus() }
    }

    private func refreshVisionStatus() {
        visionSummary = VisionSettings.settingsSummary
    }

    // MARK: - 评分

    private var ratingSection: some View {
        Section {
            HStack(spacing: 14) {
                Text("Key")
                    .foregroundStyle(Palette.muted)
                SecureField("OMDb API Key", text: Binding(
                    get: { omdbKey }, set: { omdbDraft = $0 }
                ), prompt: Text("OMDb API Key（可不填）"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveKey() }
            }
            KeyCheckRow(state: omdbCheck, disabled: omdbKey.trimmingCharacters(in: .whitespaces).isEmpty) {
                guard saveKey() else { return }
                omdbCheck = .checking
                let key = omdbKey
                Task {
                    let result = await KeyChecker.omdb(key)
                    if key == omdbKey { omdbCheck = result }
                }
            }
            if let omdbKeyError {
                Label(omdbKeyError.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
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
                    guard saveKey() else { return }
                    Task { await store.syncNow() }
                } label: {
                    HStack {
                        Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if store.isSyncing { ProgressView() }
                    }
                }
                .disabled(store.isSyncing)
            }
            if let error = store.syncError {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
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

    // MARK: - 本地备份与导入

    private var dataSection: some View {
        let photos = store.ticketPhotoSummary
        return Section {
            Button {
                startExportFullBackup()
            } label: {
                Label("导出完整备份（含海报与设置）", systemImage: "archivebox")
            }

            Button {
                startExportJSON()
            } label: {
                Label("导出 JSON（仅记录）", systemImage: "doc.text")
            }
            .disabled(store.records.isEmpty)

            Button {
                startExportCSV()
            } label: {
                Label("导出 CSV（表格）", systemImage: "tablecells")
            }
            .disabled(store.records.isEmpty)

            Button {
                showImporter = true
            } label: {
                Label("导入备份 / JSON / CSV", systemImage: "tray.and.arrow.down")
            }

            LabeledContent(
                "票根原图留档",
                value: photos.count == 0 ? "暂无" : "\(photos.count) 张 · \(TicketPhotoStore.formatBytes(photos.bytes))"
            )

            if let transferNotice {
                switch transferNotice {
                case .success(let message):
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color(light: 0x059669, dark: 0x34D399))
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
                }
            }
        } header: {
            Text("数据备份与导入")
        } footer: {
            Text("完整备份包含记录、删除标记、手动校正的影院位置、海报匹配缓存与本机偏好设置（含明文 TMDB / OMDb Key；不含云端 AI 视觉识别 Key、同步密码与票根原图，请妥善保管备份文件）。JSON / CSV 与网页版通用")
        }
        .listRowBackground(Palette.surface)
    }

    private func startExportFullBackup() {
        do {
            let data = try RecordTransfer.exportFullBackup(
                payload: store.payload,
                settings: AppBackupBridge.capture(tmdbKey: tmdbKey, omdbKey: omdbKey)
            )
            exportItem = ExportItem(
                document: BackupFileDocument(data: data),
                contentType: .json,
                filename: "影见完整备份_\(todayStamp).json"
            )
            showExporter = true
        } catch {
            transferNotice = .failure("导出失败：\(error.localizedDescription)")
        }
    }

    private func startExportJSON() {
        do {
            let data = try RecordTransfer.exportJSON(store.records)
            exportItem = ExportItem(
                document: BackupFileDocument(data: data),
                contentType: .json,
                filename: "观影数据库_\(todayStamp).json"
            )
            showExporter = true
        } catch {
            transferNotice = .failure("导出失败：\(error.localizedDescription)")
        }
    }

    private func startExportCSV() {
        let data = RecordTransfer.exportCSV(store.records)
        exportItem = ExportItem(
            document: BackupFileDocument(data: data),
            contentType: .commaSeparatedText,
            filename: "观影数据库_\(todayStamp).csv"
        )
        showExporter = true
    }

    private func keyImportNote(_ settings: AppBackupSettings?) -> String {
        var names: [String] = []
        if settings?.importedTMDBKey != nil { names.append("TMDB") }
        if settings?.importedOMDbKey != nil { names.append("OMDb") }
        guard !names.isEmpty else { return "" }
        let sync = store.syncConfig?.syncAPIKeys == true ? "，并参与下次 WebDAV 同步" : ""
        return "两种方式都会覆盖本机的 \(names.joined(separator: " / ")) Key\(sync)。"
    }

    private func resetImportedDrafts(_ settings: AppBackupSettings?) {
        if settings?.importedTMDBKey != nil { tmdbDraft = nil; keyError = nil }
        if settings?.importedOMDbKey != nil { omdbDraft = nil; omdbKeyError = nil }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            transferNotice = .failure("读取文件失败：\(error.localizedDescription)")
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let parsed = try RecordTransfer.parse(data: data, fileExtension: url.pathExtension)
                if parsed.records.isEmpty && parsed.tombstones.isEmpty && parsed.cinemaCorrections.isEmpty && parsed.posters.isEmpty && parsed.settings == nil {
                    transferNotice = .failure("文件里没有可导入的有效数据")
                } else {
                    transferNotice = nil
                    pendingImport = parsed
                }
            } catch {
                transferNotice = .failure(error.localizedDescription)
            }
        }
    }

    private var todayStamp: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04ld%02ld%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: - 海报

    private var posterSection: some View {
        Section {
            HStack(spacing: 14) {
                Text("Key")
                    .foregroundStyle(Palette.muted)
                SecureField("TMDB API Key", text: Binding(
                    get: { tmdbKey }, set: { tmdbDraft = $0 }
                ), prompt: Text("TMDB API Key（v3）"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveKey() }
            }
            KeyCheckRow(state: tmdbCheck, disabled: tmdbKey.trimmingCharacters(in: .whitespaces).isEmpty) {
                guard saveKey() else { return }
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
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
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
        do {
            try store.saveAPIKeys(tmdb: tmdbDraft, omdb: omdbDraft)
            tmdbDraft = nil
            omdbDraft = nil
            keyError = nil
            omdbKeyError = nil
            return true
        } catch {
            if tmdbDraft != nil { keyError = error }
            if omdbDraft != nil { omdbKeyError = error }
            return false
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }
}

private struct HighRefreshRateSetting: View {
    @Environment(RefreshRateController.self) private var refreshRate
    @AppStorage(Appearance.preferFullRefreshRateKey) private var preferFullRefreshRate = false

    var body: some View {
        Section {
            if refreshRate.maximum > 60 {
                Toggle("尽可能跑满 \(refreshRate.maximum) Hz", isOn: $preferFullRefreshRate)
                if preferFullRefreshRate {
                    LabeledContent("当前回调频率") {
                        Text(refreshRate.measuredRate.map { "约 \($0) Hz" } ?? "采样中…")
                            .monospacedDigit()
                    }
                }
            } else {
                LabeledContent("当前屏幕最高刷新率", value: "\(refreshRate.maximum) Hz")
            }
        } header: {
            Text("高级")
        } footer: {
            if refreshRate.maximum > 60 {
                Text("开启后在前台持续请求 \(refreshRate.maximum) Hz，让开合转场、背景展开、滑动与系统动画尽可能跑满最高帧率。会增加耗电，切到后台自动暂停；低电量模式与系统「限制帧速率」会覆盖此选项。")
            }
        }
        .listRowBackground(Palette.surface)
        .onAppear {
            refreshRate.setSamplingForUI(preferFullRefreshRate)
        }
        .onChange(of: preferFullRefreshRate) { _, enabled in
            refreshRate.setSamplingForUI(enabled)
        }
        .onDisappear {
            refreshRate.setSamplingForUI(false)
        }
    }
}

private struct BackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
