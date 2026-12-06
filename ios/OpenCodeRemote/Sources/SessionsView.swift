import SwiftUI

// MARK: - 会话列表

struct SessionsView: View {
    @EnvironmentObject var app: AppState
    @State private var newSessionSheet = false

    var body: some View {
        NavigationView {
            Group {
                if app.sessions.isEmpty {
                    EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "暂无会话", message: "点右上角 + 新建一个 opencode 会话", actionTitle: "新建会话") {
                        newSessionSheet = true
                    }
                } else {
                    List {
                        ForEach(app.sessions) { session in
                            NavigationLink(destination: ChatView(sessionID: session.id, sessionTitle: session.title)) {
                                SessionRow(session: session)
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    delete(session)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .refreshable {
                        await app.refreshSessions()
                    }
                }
            }
            .navigationTitle("会话")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newSessionSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if let dir = app.serverConfig?.directory {
                        Text((dir as NSString).lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .sheet(isPresented: $newSessionSheet) {
                NewSessionSheet()
            }
            .task {
                await app.refreshSessions()
            }
        }
    }

    private func delete(_ session: OCSession) {
        app.sessions.removeAll { $0.id == session.id }
        Task {
            try? await app.api?.deleteSession(session.id)
            await app.refreshSessions()
        }
    }
}

struct SessionRow: View {
    @EnvironmentObject var app: AppState
    let session: OCSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if app.busySessions.contains(session.id) {
                    Image(systemName: "ellipsis.bubble")
                        .foregroundStyle(.tint)
                }
                Text(session.title ?? "未命名会话")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                if let outcome = session.outcome {
                    Image(systemName: iconForOutcome(outcome))
                        .foregroundStyle(colorForOutcome(outcome))
                        .font(.caption)
                }
            }
            HStack(spacing: 10) {
                if let agent = session.agent {
                    Text(agent)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.15), in: Capsule())
                        .foregroundStyle(.purple)
                }
                if let model = session.model?.id {
                    HStack(spacing: 3) {
                        if let provider = session.model?.providerID {
                            ProviderBadge(provider: provider, size: 9)
                        }
                        Text(model)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let date = session.updatedDate {
                    Text(date.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func iconForOutcome(_ o: String) -> String {
        switch o {
        case "succeeded": "checkmark.circle.fill"
        case "failed": "xmark.circle.fill"
        case "interrupted": "pause.circle.fill"
        default: "circle"
        }
    }

    private func colorForOutcome(_ o: String) -> Color {
        switch o {
        case "succeeded": .green
        case "failed": .red
        default: .secondary
        }
    }
}

// MARK: 新建会话

struct NewSessionSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var busy = false
    @State private var error: String?
    @State private var selectedDirectory: String?
    @State private var showWorkspacePicker = false

    /// 可选工作区：当前目录 + 历史会话目录 + 手动输入
    private var workspaceOptions: [String] {
        var dirs: [String] = []
        if let current = app.serverConfig?.directory { dirs.append(current) }
        for s in app.sessions {
            if let d = s.location?.directory, !d.isEmpty, !dirs.contains(d) { dirs.append(d) }
        }
        return dirs
    }

    private var resolvedDirectory: String? {
        selectedDirectory ?? app.serverConfig?.directory
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("会话标题（可留空）", text: $title)
                } footer: {
                    Text("将使用默认 agent（build）与默认模型，进入会话后可切换。")
                }

                Section("工作区") {
                    Button {
                        showWorkspacePicker = true
                    } label: {
                        HStack {
                            Image(systemName: "folder")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((resolvedDirectory as NSString?)?.lastPathComponent ?? "默认工作区")
                                    .foregroundStyle(.primary)
                                Text(resolvedDirectory ?? "")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("opencode 将在这个目录中读写文件、执行命令。")
                }

                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("新建会话")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showWorkspacePicker) {
                WorkspacePicker(directories: workspaceOptions, selected: $selectedDirectory)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        create()
                    }
                    .disabled(busy)
                }
            }
        }
    }

    private func create() {
        busy = true
        Task {
            do {
                _ = try await app.createSession(title: title.isEmpty ? nil : title, directory: resolvedDirectory)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}

// MARK: - 工作区选择器

struct WorkspacePicker: View {
    @Environment(\.dismiss) private var dismiss
    let directories: [String]
    @Binding var selected: String?
    @State private var custom = ""

    var body: some View {
        NavigationView {
            List {
                Section("可选目录") {
                    ForEach(directories, id: \.self) { dir in
                        Button {
                            selected = dir
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((dir as NSString).lastPathComponent)
                                    Text(dir)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                                Spacer()
                                if selected == dir || (selected == nil && dir == directories.first) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }

                Section("手动输入路径") {
                    TextField("电脑上的绝对路径", text: $custom)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .textFieldStyle(.roundedBorder)
                    Button("使用此路径") {
                        if !custom.isEmpty { selected = custom }
                        dismiss()
                    }
                    .disabled(custom.isEmpty)
                }
            }
            .navigationTitle("选择工作区")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
