import SwiftUI

// MARK: - 主界面：会话 / 文件 / 设置

struct MainTabView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        TabView {
            SessionsView()
                .tabItem { Label("会话", systemImage: "bubble.left.and.bubble.right") }
            FilesView()
                .tabItem { Label("工作区", systemImage: "folder") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .overlay(alignment: .top) {
            if app.connectionState == .disconnected {
                ConnectionBanner()
            }
        }
        .overlay(alignment: .center) {
            if !app.activeForms.isEmpty {
                FormOverlay()
            } else {
                PermissionOverlay()
            }
        }
    }
}

// MARK: 断线横幅

struct ConnectionBanner: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
            Text("连接已断开，正在重试…")
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.92), in: Capsule())
        .foregroundStyle(.white)
        .padding(.top, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.spring, value: app.connectionState)
    }
}

// MARK: 权限请求弹层（opencode 请求执行危险操作时）

struct PermissionOverlay: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        if let req = app.activePermissions.first {
            VStack(spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                Text("opencode 请求权限")
                    .font(.headline)
                VStack(spacing: 6) {
                    Text(req.message ?? "\(req.action) \(req.resources.joined(separator: ", "))")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .lineLimit(6)
                    if !req.resources.isEmpty {
                        Text(req.resources.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                }
                HStack(spacing: 12) {
                    Button(role: .destructive) {
                        app.replyPermission(req, allow: false, always: false)
                    } label: {
                        Text("拒绝")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        app.replyPermission(req, allow: true, always: false)
                    } label: {
                        Text("允许")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        app.replyPermission(req, allow: true, always: true)
                    } label: {
                        Text("总是允许")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(radius: 24)
            .padding(30)
            .transition(.scale.combined(with: .opacity))
        }
    }
}
