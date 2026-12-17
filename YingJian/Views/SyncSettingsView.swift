import SwiftUI
import MovieTrackerCore

struct SyncSettingsView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var url        = ""
    @State private var username   = ""
    @State private var password   = ""
    @State private var passphrase = ""
    @State private var autoSync   = false
    @State private var saveError: Error?

    private var draft: SyncConfig {
        SyncConfig(
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, passphrase: passphrase,
            autoSync: autoSync
        )
    }

    private var isComplete: Bool {
        let d = draft
        return !d.url.isEmpty && !d.username.isEmpty && !d.password.isEmpty && !d.passphrase.isEmpty
    }

    var body: some View {
        NavigationStack {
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

                Section {
                    SecureField("同步口令", text: $passphrase)
                } header: {
                    Text("端对端加密")
                } footer: {
                    Text("所有设备使用同一口令。口令用于本地加密，服务器只存密文；口令丢失后数据无法恢复")
                        .font(.caption)
                }

                Section {
                    Toggle("自动同步", isOn: $autoSync)
                } footer: {
                    Text("打开 App、回到前台，以及修改记录后自动同步")
                        .font(.caption)
                }

                Section {
                    Button {
                        Task { await saveAndSync() }
                    } label: {
                        HStack {
                            Text("立即同步")
                            Spacer()
                            if store.isSyncing {
                                ProgressView().scaleEffect(0.8)
                            }
                        }
                    }
                    .disabled(!isComplete || store.isSyncing)

                    if let err = saveError ?? store.syncError {
                        Label(err.localizedDescription, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if let date = store.lastSyncDate {
                        Label("上次同步：\(date.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("同步设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if persist() { dismiss() } }
                        .disabled(!isComplete)
                }
            }
            .onAppear(perform: fillFromSaved)
        }
    }

    private func fillFromSaved() {
        guard let c = store.syncConfig else { return }
        url = c.url
        username = c.username
        password = c.password
        passphrase = c.passphrase
        autoSync = c.autoSync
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
