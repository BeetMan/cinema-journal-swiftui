import SwiftUI
import MovieTrackerCore

/// 识别电影票设置：明确区分「本机识别」与「云端 AI」两档模式；
/// 云端支持主流多模态服务商与自定义 OpenAI 兼容接口，并在检查 Key 后直接列出账号可用模型供点选。
struct VisionSettingsView: View {
    @AppStorage(VisionSettings.providerKey) private var providerID = VisionProvider.deepseek.id
    @State private var mode: VisionRecognitionMode = VisionSettings.mode
    @State private var customBaseURL = ""
    @State private var key = ""
    @State private var model = ""
    @State private var check: KeyCheck = .idle
    @State private var fetchedModels: [String] = []
    @State private var showAllFetched = false
    @State private var saveError: String?
    @State private var loaded = false

    private var provider: VisionProvider { .find(providerID) }

    var body: some View {
        Form {
            Section {
                Picker("识别方式", selection: $mode) {
                    ForEach(VisionRecognitionMode.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("识别方式")
            } footer: {
                Text(mode == .local
                    ? "图片完全不离开这台设备，离线可用，无需 API Key。"
                    : "先涂掉取票二维码/条形码，再把截图与本机读出的文字一起交给云端视觉模型，识别更准确。")
            }
            .listRowBackground(Palette.surface)

            if mode == .local {
                localEngineSection
            } else {
                cloudProviderSection
                apiKeySection
                modelSection
            }
        }
        .highRefreshWhileScrolling()
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("识别电影票")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.snappy(duration: 0.22), value: mode)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            mode = VisionSettings.mode
            customBaseURL = VisionSettings.customBaseURL
            load(provider)
        }
        .onChange(of: mode) { _, value in
            VisionSettings.mode = value
        }
        .onChange(of: providerID) { old, new in
            save(.find(old))
            load(.find(new))
        }
        .onChange(of: customBaseURL) { _, value in
            VisionSettings.customBaseURL = value
            check = .idle
            fetchedModels = []
        }
        .onChange(of: key) {
            check = .idle
            fetchedModels = []
        }
        .onChange(of: model) {
            if case .warning = check { check = .idle }
        }
        .onDisappear {
            VisionSettings.mode = mode
            VisionSettings.customBaseURL = customBaseURL
            save(provider)
        }
    }

    // MARK: - 本机识别状态

    private var localEngineSection: some View {
        Section {
            switch OnDeviceTicketLLM.status {
            case .available:
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 34, height: 34)
                        .background(Palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple 智能（本机大模型）")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text("系统 Vision OCR + 本机大模型结构化提取")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                .padding(.vertical, 2)
            case .unavailable(let reason):
                HStack(spacing: 12) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 34, height: 34)
                        .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("离线规则解析")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(reason)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("当前本机引擎")
        } footer: {
            Text("系统先识别票面上的文字，再自动整理成片名、日期、影院、影厅、座位和票价。保存前均可核对修改。")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: - 云端服务商

    private var cloudProviderSection: some View {
        Section {
            Picker("服务商", selection: $providerID) {
                ForEach(VisionProvider.all) { item in
                    Text(item.name).tag(item.id)
                }
            }
            if provider.isCustom {
                HStack(spacing: 12) {
                    Text("地址")
                        .foregroundStyle(Palette.muted)
                    TextField("Base URL", text: $customBaseURL, prompt: Text("https://api.example.com/v1"))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(Typeface.mono(14))
                }
            }
        } header: {
            Text("服务商")
        } footer: {
            Text(provider.isCustom
                ? "填写兼容 OpenAI /chat/completions 的接口根地址（支持 OpenRouter、中转站或自建网关）。"
                : "图片仅发给 \(provider.name)（\(provider.baseURL.host ?? "")），并在上传前自动涂掉二维码与条形码。")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: - API Key

    private var apiKeySection: some View {
        let canCheck = !key.trimmingCharacters(in: .whitespaces).isEmpty
            && (!provider.isCustom || TicketReader.normalizeBaseURL(customBaseURL) != nil)
        return Section {
            HStack(spacing: 14) {
                Text("Key")
                    .foregroundStyle(Palette.muted)
                SecureField("API Key", text: $key, prompt: Text("\(provider.shortName) API Key"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { save(provider) }
            }
            KeyCheckRow(state: check, disabled: !canCheck) {
                runCheck()
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
            }
        } header: {
            Text("API Key")
        } footer: {
            Text(provider.isCustom
                ? "Key 只存在本机钥匙串，不会同步到其他设备。点「检查 Key」会自动拉取可用模型列表。"
                : "在 \(provider.console) 申请。Key 只存在本机钥匙串，不会同步；点「检查 Key」可验证并拉取可用模型。")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: - 模型选择

    private var modelSection: some View {
        let recommended = provider.models
        let liveModels = prioritizedLiveModels(excluding: Set(recommended))
        let shownLive = showAllFetched ? liveModels : Array(liveModels.prefix(12))

        return Section {
            TextField(
                "模型",
                text: $model,
                prompt: Text(provider.defaultModel.isEmpty ? "填写支持看图的模型 ID" : provider.defaultModel)
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(Typeface.mono(15))

            if !recommended.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("推荐视觉模型").eyebrow()
                    modelChips(recommended)
                }
                .padding(.vertical, 2)
            }

            if !liveModels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("账号可用模型（\(liveModels.count)）").eyebrow()
                        Spacer()
                        if liveModels.count > 12 {
                            Button(showAllFetched ? "收起" : "展开全部") {
                                withAnimation(.snappy(duration: 0.2)) { showAllFetched.toggle() }
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.borderless)
                        }
                    }
                    modelChips(shownLive)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("模型")
        } footer: {
            Text(provider.defaultModel.isEmpty
                ? "需选择支持图片输入（Vision / 多模态）的模型。"
                : "需选择支持图片输入的模型；留空默认使用 \(provider.defaultModel)。")
        }
        .listRowBackground(Palette.surface)
    }

    private func modelChips(_ list: [String]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(list, id: \.self) { name in
                let active = (model.isEmpty ? provider.defaultModel : model) == name
                Button(name) {
                    model = (!provider.isCustom && name == provider.defaultModel) ? "" : name
                }
                .font(Typeface.mono(12, weight: active ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(active ? Palette.accent : Palette.ink.opacity(0.78))
                .background(active ? Palette.accent.opacity(0.14) : Palette.ink.opacity(0.06), in: Capsule())
                .buttonStyle(.plain)
            }
        }
    }

    /// 将拉回的可用模型排序：含多模态/视觉关键词的放前面，纯 embedding/tts/whisper 等放后面
    private func prioritizedLiveModels(excluding: Set<String>) -> [String] {
        let filtered = fetchedModels
            .filter { !excluding.contains($0) }
            .filter { id in
                let lower = id.lowercased()
                return !lower.contains("embedding")
                    && !lower.contains("tts")
                    && !lower.contains("whisper")
                    && !lower.contains("rerank")
                    && !lower.contains("moderation")
            }
        return filtered.sorted { a, b in
            let scoreA = visionScore(a)
            let scoreB = visionScore(b)
            if scoreA != scoreB { return scoreA > scoreB }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    private func visionScore(_ id: String) -> Int {
        let lower = id.lowercased()
        if lower.contains("vision") || lower.contains("-vl") || lower.contains("flash") || lower.contains("k2.5") || lower.contains("k3") {
            return 3
        }
        if lower.contains("gemini") || lower.contains("gpt-4") || lower.contains("gpt-5") || lower.contains("gpt-6") || lower.contains("qwen3") || lower.contains("qwen4") || lower.contains("doubao") || lower.contains("claude") {
            return 2
        }
        return 1
    }

    // MARK: - 存取与校验

    private func load(_ provider: VisionProvider) {
        key = VisionSettings.apiKey(for: provider)
        model = VisionSettings.savedModel(for: provider)
        check = .idle
        fetchedModels = []
        showAllFetched = false
        saveError = nil
    }

    private func save(_ provider: VisionProvider) {
        do {
            try VisionSettings.saveAPIKey(key, for: provider)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
        VisionSettings.saveModel(model, for: provider)
    }

    private func runCheck() {
        VisionSettings.customBaseURL = customBaseURL
        save(provider)
        check = .checking
        let (provider, baseURL, key, model) = (provider, customBaseURL, key, model)
        Task {
            let result = await KeyChecker.vision(
                provider: provider,
                baseURL: provider.isCustom ? baseURL : nil,
                key: key,
                model: model
            )
            guard provider == self.provider, key == self.key else { return }
            check = result.check
            fetchedModels = result.models
            showAllFetched = false
        }
    }
}
