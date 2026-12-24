import SwiftUI
import MovieTrackerCore

struct SyncSettingsView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var url        = ""
    @State private var username   = ""
    @State private var password   = ""
    @State private var passphrase = ""
    @State private var autoSync    = false
    @State private var syncAPIKeys = false
    @State private var saveError: Error?

    private var draft: SyncConfig {
        SyncConfig(
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, passphrase: passphrase,
            autoSync: autoSync,
            syncAPIKeys: syncAPIKeys
        )
    }

    private var isComplete: Bool {
        let d = draft
        return !d.url.isEmpty && !d.username.isEmpty && !d.password.isEmpty && !d.passphrase.isEmpty
    }

    /// 从设置页推入；保存后返回设置页
    var body: some View {
        Form {
            Section {
                TextField("WebDAV 地址", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码（应用密码）", text: $password)
            } header: {
                Text("WebDAV 服务器")
            } footer: {
                Text("坚果云等请在网页端生成「应用密码」，不要填登录密码")
                    .font(.caption)
            }
            .listRowBackground(Palette.surface)

            Section {
                SecureField("同步口令", text: $passphrase)
            } header: {
                Text("端对端加密")
            } footer: {
                Text("所有设备使用同一口令。口令用于本地加密，服务器只存密文；口令丢失后数据无法恢复")
                    .font(.caption)
            }
            .listRowBackground(Palette.surface)

            Section {
                Toggle("自动同步", isOn: $autoSync)
                Toggle("同步 TMDB / OMDb Key", isOn: $syncAPIKeys)
            } footer: {
                Text("开启自动同步后，打开 App、回到前台或修改记录时会自动同步。开启 Key 同步后，TMDB / OMDb Key 的修改和清空会通过加密快照同步到其他设备。关闭后保留网盘已有的 Key。云端 AI 视觉识别 Key 仅存本机。")
                    .font(.caption)
            }
            .listRowBackground(Palette.surface)

            Section {
                Button {
                    Task { await saveAndSync() }
                } label: {
                    HStack {
                        Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if store.isSyncing {
                            ProgressView().scaleEffect(0.8)
                        }
                    }
                }
                .disabled(!isComplete || store.isSyncing)

                if let err = saveError ?? store.syncError {
                    Label(err.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color(light: 0xDC2626, dark: 0xFB7185))
                }
                if let date = store.lastSyncDate {
                    Label("上次同步：\(date.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Palette.surface)
        }
        .highRefreshWhileScrolling()
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("WebDAV 同步")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { if persist() { dismiss() } }
                    .disabled(!isComplete)
            }
        }
        .onAppear(perform: fillFromSaved)
    }

    private func fillFromSaved() {
        guard let c = store.syncConfig else { return }
        url = c.url
        username = c.username
        password = c.password
        passphrase = c.passphrase
        autoSync = c.autoSync
        syncAPIKeys = c.syncAPIKeys
    }

    private func persist() -> Bool {
        do {
            try store.saveSyncConfig(draft)
            saveError = nil
            return true
        } catch {
            saveError = error
            return false
        }
    }

    private func saveAndSync() async {
        guard persist() else { return }
        await store.syncNow()
    }
}
