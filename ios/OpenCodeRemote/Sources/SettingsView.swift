import SwiftUI

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationView {
            Form {
                Section("电脑") {
                    LabeledRow(label: "名称", value: app.serverConfig?.name ?? "-")
                    LabeledRow(label: "地址", value: "\(app.serverConfig?.host ?? ""):\(app.serverConfig?.port ?? 0)")
                    LabeledRow(label: "opencode", value: app.serverConfig?.opencodeVersion ?? "-")
                    LabeledRow(label: "工作目录", value: app.serverConfig?.directory ?? "-")
                }

                Section {
                    LabeledRow(label: "连接状态", value: statusText)
                        .foregroundStyle(app.connectionState == .connected ? Color.green : Color.orange)
                } footer: {
                    Text("手机与电脑需在同一网络。出门在外可通过 Tailscale 等 VPN 组网后用其虚拟 IP 连接。")
                }

                Section {
                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        Label("解除配对", systemImage: "iphone.slash")
                    }
                } footer: {
                    Text("解除后需要重新输入配对码才能连接。")
                }

                Section("关于") {
                    LabeledRow(label: "App", value: "OpenCode Remote 1.0")
                    LabeledRow(label: "桥接协议", value: "ocbridge v1")
                }
            }
            .navigationTitle("设置")
            .confirmationDialog("确定解除与这台电脑的配对？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("解除配对", role: .destructive) {
                    app.disconnect()
                }
            }
        }
    }

    private var statusText: String {
        switch app.connectionState {
        case .connected: "已连接"
        case .connecting: "连接中…"
        case .disconnected: "已断开（自动重试中）"
        case .idle: "未连接"
        }
    }
}

struct LabeledRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
}
