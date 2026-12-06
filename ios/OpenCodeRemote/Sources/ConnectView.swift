import SwiftUI
import UIKit

// MARK: - 连接页：自动发现 + 手动输入 + 配对

struct ConnectView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var browser = BonjourBrowser()
    @State private var manualHost = ""
    @State private var manualPort = "8790"
    @State private var pairTarget: DiscoveredServer?
    @State private var manualSheet = false
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        NavigationView {
            List {
                if browser.isSearching && browser.servers.isEmpty {
                    HStack {
                        ProgressView()
                        Text("正在局域网中搜索 ocbridge…")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    }
                }

                Section("发现的电脑") {
                    ForEach(browser.servers) { server in
                        Button {
                            pairTarget = server
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(server.name, systemImage: "desktopcomputer")
                                    .foregroundStyle(.primary)
                                    .font(.body.weight(.medium))
                                Text("\(server.host):\(server.port)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        manualSheet = true
                    } label: {
                        Label("手动输入地址", systemImage: "keyboard")
                    }
                } footer: {
                    Text("电脑上先运行 ocbridge，然后输入其显示的局域网地址和 6 位配对码。")
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("连接电脑")
            .onAppear { browser.start() }
            .onDisappear { browser.stop() }
            .sheet(item: $pairTarget) { server in
                PairSheet(host: server.host, port: server.port, serverName: server.name)
            }
            .sheet(isPresented: $manualSheet) {
                NavigationView {
                    ManualConnectForm()
                }
            }
        }
    }
}

// MARK: - 配对输入

struct PairSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let host: String
    let port: Int
    let serverName: String

    @State private var code = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 24) {
            Capsule()
                .fill(.secondary.opacity(0.4))
                .frame(width: 36, height: 5)
                .padding(.top, 8)

            VStack(spacing: 6) {
                Image(systemName: "desktopcomputer.and.iphone")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text(serverName)
                    .font(.headline)
                Text("\(host):\(port)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                Text("输入电脑终端上显示的 6 位配对码")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("配对码", text: $code)
                    .keyboardType(.numberPad)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .onChange(of: code) { _ in
                        if code.count > 6 { code = String(code.prefix(6)) }
                    }
            }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                pair()
            } label: {
                if busy {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("配对并连接")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(code.count != 6 || busy)

            Spacer()
        }
        .padding(24)
    }

    private func pair() {
        busy = true
        error = nil
        Task {
            do {
                let deviceName = UIDeviceName.current
                let resp = try await APIClient.pair(host: host, port: port, code: code, deviceName: deviceName)
                var config = ServerConfig(host: host, port: port, name: resp.name ?? serverName, directory: resp.directory, opencodeVersion: resp.version)
                ServerStore.save(config: config, token: resp.token)
                app.connect(config: config, token: resp.token)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}

// MARK: - 手动输入

struct ManualConnectForm: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var port = "8790"
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("电脑地址") {
                TextField("IP 或主机名", text: $host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("端口", text: $port)
                    .keyboardType(.numberPad)
            }
            Section {
                TextField("配对码", text: $code)
                    .keyboardType(.numberPad)
            } footer: {
                Text("配对码显示在电脑的 ocbridge 终端窗口中。")
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
        }
        .navigationTitle("手动连接")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("连接") { connect() }
                    .disabled(host.isEmpty || code.count != 6 || busy)
            }
        }
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            do {
                let resp = try await APIClient.pair(host: host, port: Int(port) ?? 8790, code: code, deviceName: UIDeviceName.current)
                let config = ServerConfig(host: host, port: Int(port) ?? 8790, name: resp.name, directory: resp.directory, opencodeVersion: resp.version)
                ServerStore.save(config: config, token: resp.token)
                app.connect(config: config, token: resp.token)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}

enum UIDeviceName {
    static var current: String {
        #if os(iOS)
        return UIDevice.current.name
        #else
        return "iPhone"
        #endif
    }
}
