import SwiftUI

// MARK: - 会话列表

struct SessionsView: View {
    @EnvironmentObject var app: AppState
    @State private var newSessionSheet = false

    var body: some View {
        NavigationStack {
            Group {
                if app.sessions.isEmpty {
                    ContentUnavailableView {
                        Label("暂无会话", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("点右上角 + 新建一个 opencode 会话")
                    } actions: {
                        Button("新建会话") { newSessionSheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    List {
                        ForEach(app.sessions) { session in
                            NavigationLink(value: session) {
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
            .navigationDestination(for: OCSession.self) { session in
                ChatView(sessionID: session.id, sessionTitle: session.title)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newSessionSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if let dir = app.serverConfig?.directory {
                        Text((dir as NSString).lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .sheet(isPresented: $newSessionSheet) {
                NewSessionSheet()
                    .presentationDetents([.medium])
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
                        .symbolEffect(.variableColor.iterative)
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
                    Text(model)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("会话标题（可留空）", text: $title)
                } footer: {
                    Text("将使用默认 agent（build）与默认模型，进入会话后可切换。")
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("新建会话")
            .navigationBarTitleDisplayMode(.inline)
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
                _ = try await app.createSession(title: title.isEmpty ? nil : title)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}
