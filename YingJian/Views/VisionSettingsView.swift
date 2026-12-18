import SwiftUI
import MovieTrackerCore

/// 识别电影票：只在本机，或者再交给 AI；AI 的服务商、API Key、模型（与网页版设置里的「识别方式」一致）
struct VisionSettingsView: View {
    @AppStorage(VisionSettings.providerKey) private var providerID = VisionProvider.moonshot.id
    @AppStorage(VisionSettings.localOnlyKey) private var localOnly = false
    @State private var key = ""
    @State private var model = ""
    @State private var check: KeyCheck = .idle
    @State private var saveError: String?
    @State private var loaded = false

    private var provider: VisionProvider { .find(providerID) }

    var body: some View {
        Form {
            Section {
                Toggle("只在本机识别", isOn: $localOnly)
            } header: {
                Text("识别方式")
            } footer: {
                Text(localOnly
                    ? "截图不离开这台设备：用系统自带的文字识别按规则填。片名是猜的，日期、票价也可能要改，保存前核对"
                    : "先在本机认一遍；填了下面的 Key 时，再把截图（二维码、条形码先涂掉）和认出的字一起交给 AI，认得更准。没填 Key 时只在本机识别")
            }
            .listRowBackground(Palette.surface)

            Section {
                Picker("服务商", selection: $providerID) {
                    ForEach(VisionProvider.all) { provider in
                        Text(provider.name).tag(provider.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("服务商")
            } footer: {
                Text("交给这家的视觉模型认出片名、日期、影院、座位、票价，你核对后再保存。图片只发给这一家")
            }
            .listRowBackground(Palette.surface)

            Section {
                HStack(spacing: 14) {
                    Text("Key")
                        .foregroundStyle(Palette.muted)
                    SecureField("API Key", text: $key, prompt: Text("\(provider.name) API Key"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { save(provider) }
                }
                KeyCheckRow(state: check, disabled: key.trimmingCharacters(in: .whitespaces).isEmpty) {
                    runCheck()
                }
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("API Key")
            } footer: {
                Text("在 \(provider.console) 申请。Key 只存在这台设备的钥匙串里，不会同步到其他设备")
            }
            .listRowBackground(Palette.surface)

            Section {
                TextField("模型", text: $model, prompt: Text(provider.defaultModel))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(Typeface.mono(15))
                FlowLayout(spacing: 6) {
                    ForEach(provider.models, id: \.self) { name in
                        let selected = (model.isEmpty ? provider.defaultModel : model) == name
                        Button(name) { model = name == provider.defaultModel ? "" : name }
                            .font(Typeface.mono(12, weight: selected ? .semibold : .regular))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(selected ? Palette.accent : Palette.ink.opacity(0.78))
                            .background(selected ? Palette.accent.opacity(0.14) : Palette.ink.opacity(0.06), in: Capsule())
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("模型")
            } footer: {
                Text("要选能看图的模型；留空用默认的 \(provider.defaultModel)")
            }
            .listRowBackground(Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("识别电影票")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            load(provider)
        }
        // 换服务商：先存下这一家的，再读出另一家的
        .onChange(of: providerID) { old, new in
            save(.find(old))
            load(.find(new))
        }
        .onChange(of: key) { check = .idle }
        .onChange(of: model) { if case .warning = check { check = .idle } }
        .onDisappear { save(provider) }
    }

    private func load(_ provider: VisionProvider) {
        key = VisionSettings.apiKey(for: provider)
        model = VisionSettings.savedModel(for: provider)
        check = .idle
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
        save(provider)
        check = .checking
        let (provider, key, model) = (provider, key, model)
        Task {
            let result = await KeyChecker.vision(provider: provider, key: key, model: model)
            // 检查期间换了服务商或改了 Key，这个结果作废
            guard provider == self.provider, key == self.key else { return }
            check = result
        }
    }
}
