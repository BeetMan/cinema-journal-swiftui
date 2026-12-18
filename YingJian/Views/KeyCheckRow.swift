import SwiftUI

/// 设置页 Key 下面的「检查 Key」一行：点一下真的请求一次，结果写在下面
struct KeyCheckRow: View {
    let state: KeyCheck
    /// 没填 Key 时不能点
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: action) {
                HStack {
                    Label("检查 Key", systemImage: "checkmark.shield")
                    Spacer()
                    if state == .checking {
                        ProgressView()
                    } else if let symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(color)
                    }
                }
            }
            .disabled(disabled || state == .checking)
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: state)
    }

    private var symbol: String? {
        switch state {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .idle, .checking: nil
        }
    }

    private var message: String? {
        switch state {
        case .ok(let text), .warning(let text), .failed(let text): text
        case .checking: "正在请求…"
        case .idle: nil
        }
    }

    private var color: Color {
        switch state {
        case .ok: .green
        case .warning: .orange
        case .failed: .red
        case .idle, .checking: Palette.muted
        }
    }
}
