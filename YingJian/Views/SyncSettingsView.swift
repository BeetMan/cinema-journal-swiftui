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

    private var canSync: Bool {
        !url.isEmpty && !username.isEmpty && !password.isEmpty && !passphrase.isEmpty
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
                    Text("坚果云等请在网页端生成"应用密码"，不要填登录密码")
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
                }

                Section {
                    Button {
                        Task { await sync() }
                    } label: {
                        HStack {
                            Text("立即同步")
                            Spacer()
                            if store.isSyncing {
                                ProgressView().scaleEffect(0.8)
                            }
                        }
                    }
                    .disabled(!canSync || store.isSyncing)

                    if let err = store.syncError {
                        Label(err.localizedDescription, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if let date = store.lastSyncDate {
                        Label("上次同步：\(date.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("同步设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func sync() async {
        let config = SyncConfig(
            url: url, username: username,
            password: password, passphrase: passphrase,
            autoSync: autoSync
        )
        await store.sync(config: config)
    }
}
