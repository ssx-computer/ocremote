import SwiftUI

// MARK: - 聊天界面

struct ChatView: View {
    @EnvironmentObject var app: AppState
    let sessionID: String
    let sessionTitle: String?

    @State private var draft = ""
    @State private var showModelSheet = false
    @State private var showContext = false
    @State private var models: [OCModel] = []
    @State private var agents: [OCAgent] = []
    @State private var currentModel: ModelRef?
    @State private var currentAgent: String?
    @State private var autoScroll = true
    @FocusState private var composerFocused: Bool

    private var messages: [OCMessage] {
        app.messagesBySession[sessionID] ?? []
    }

    private var isBusy: Bool {
        app.busySessions.contains(sessionID)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(messages) { msg in
                            MessageBubble(message: msg)
                                .id(msg.id)
                        }
                        // 流式草稿
                        if let draftInfo = app.currentDraft(for: sessionID) {
                            StreamingBubble(text: draftInfo.text)
                                .id("streaming")
                        }
                        // 占位：等待首个事件
                        if isBusy && app.currentDraft(for: sessionID) == nil {
                            TypingBubble()
                                .id("typing")
                        }
                        Color.clear.frame(height: 4).id("bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                }
                .onChange(of: messages.count) { _ in
                    if autoScroll { withAnimation { proxy.scrollTo("bottom") } }
                }
                .onChange(of: app.streamDrafts) { _ in
                    if autoScroll { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                .onTapGesture { composerFocused = false }
            }

            ComposerBar(
                text: $draft,
                isBusy: isBusy,
                onSend: {
                    let text = draft
                    draft = ""
                    autoScroll = true
                    Task { await app.send(text: text, sessionID: sessionID) }
                },
                onInterrupt: { app.interrupt(sessionID: sessionID) }
            )
        }
        .navigationTitle(sessionTitle ?? "会话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showContext = true
                    } label: {
                        Label("查看上下文", systemImage: "doc.text.magnifyingglass")
                    }
                    Button {
                        loadModels()
                        showModelSheet = true
                    } label: {
                        Label("切换模型", systemImage: "cpu")
                    }
                    Menu {
                        ForEach(agents) { agent in
                            Button(agent.name ?? agent.id) {
                                switchAgent(agent.id)
                            }
                        }
                    } label: {
                        Label("切换 Agent", systemImage: "person.crop.circle.badge.gearshape")
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
        }
        .sheet(isPresented: $showContext) {
            ContextView(sessionID: sessionID)
        }
        .sheet(isPresented: $showModelSheet) {
            ModelPickerSheet(models: models, onSelect: { model in
                switchModel(model)
            })
        }
        .task {
            app.setFocusedSession(sessionID)
            app.refreshMessages(sessionID: sessionID)
            await app.refreshSessions()
            await app.refreshForms()
            loadAgents()
            if let s = app.sessions.first(where: { $0.id == sessionID }) {
                currentModel = s.model
                currentAgent = s.agent
            }
        }
        .onDisappear {
            autoScroll = false
        }
    }

    private func loadModels() {
        guard let api = app.api else { return }
        let directory = app.serverConfig?.directory ?? ""
        Task {
            models = (try? await api.models(directory: directory)) ?? []
        }
    }

    private func loadAgents() {
        guard let api = app.api else { return }
        Task {
            // v2.4.3 的 /api/agent 列表可能为空（内置 agent），逐个探测常见内置 agent
            var result: [OCAgent] = []
            for id in ["build", "plan", "general"] {
                if let a = try? await api.agent(id) {
                    result.append(a)
                }
            }
            agents = result
        }
    }

    private func switchModel(_ model: OCModel) {
        guard let api = app.api else { return }
        currentModel = ModelRef(id: model.modelID, providerID: model.providerID, variant: nil)
        Task {
            try? await api.setModel(sessionID: sessionID, model: model)
        }
    }

    private func switchAgent(_ id: String) {
        guard let api = app.api else { return }
        currentAgent = id
        Task {
            try? await api.setAgent(sessionID: sessionID, agentID: id)
        }
    }
}

// MARK: - 输入栏

struct ComposerBar: View {
    @Binding var text: String
    let isBusy: Bool
    let onSend: () -> Void
    let onInterrupt: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(isBusy ? "opencode 正在工作…" : "输入消息…", text: $text)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .submitLabel(.send)
                .onSubmit {
                    if !text.isEmpty && !isBusy { onSend() }
                }
                .disabled(isBusy)

            if isBusy {
                Button(action: onInterrupt) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("中断")
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(text.trimmingCharacters(in: .whitespaces).isEmpty ? Color(.systemGray3) : Color(.tintColor))
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

// MARK: - 模型选择

struct ModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let models: [OCModel]
    let onSelect: (OCModel) -> Void

    @State private var search = ""

    private var filtered: [OCModel] {
        models.filter { search.isEmpty || $0.displayName.localizedCaseInsensitiveContains(search) || ($0.providerID ?? "").localizedCaseInsensitiveContains(search) }
    }

    /// 按厂商分组（按厂商名字排序）
    private var grouped: [(provider: String, models: [OCModel])] {
        let dict = Dictionary(grouping: filtered) { $0.providerID ?? "其他" }
        return dict.keys.sorted().map { (provider: $0, models: dict[$0]!) }
    }

    var body: some View {
        NavigationView {
            List {
                ForEach(grouped, id: \.provider) { group in
                    Section(header: HStack(spacing: 6) {
                        ProviderBadge(provider: group.provider)
                        Text(group.provider)
                            .font(.caption.weight(.semibold))
                        Text("\(group.models.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }) {
                        ForEach(group.models) { model in
                            Button {
                                onSelect(model)
                                dismiss()
                            } label: {
                                HStack(spacing: 8) {
                                    ProviderBadge(provider: model.providerID ?? "", size: 8)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(model.displayName)
                                            .foregroundStyle(.primary)
                                            .font(.subheadline)
                                        Text(model.modelID ?? model.id)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if model.capabilities?.tools == true {
                                        Image(systemName: "wrench.and.screwdriver")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "搜索模型或厂商")
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 厂商彩色徽章（类似 opencode 官方客户端的 provider 配色）

enum ProviderTheme {
    static func color(for provider: String) -> Color {
        switch provider.lowercased() {
        case "anthropic": .orange
        case "openai": .green
        case "openrouter": .purple
        case "amd": .red
        case "nvidia": .green
        case "google", "google-vertex": .blue
        case "deepseek": .indigo
        case "ollama", "local": .teal
        case "mistral": .orange
        case "xai": .gray
        case "moonshot", "kimi": .pink
        default: .blue
        }
    }

    static func icon(for provider: String) -> String {
        switch provider.lowercased() {
        case "anthropic": "a.circle.fill"
        case "openai": "o.circle.fill"
        case "openrouter": "network"
        case "amd", "nvidia": "cpu.fill"
        case "google", "google-vertex": "g.circle.fill"
        case "deepseek": "d.circle.fill"
        case "ollama", "local": "house.fill"
        default: "circle.fill"
        }
    }
}

struct ProviderBadge: View {
    let provider: String
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: ProviderTheme.icon(for: provider))
            .font(.system(size: size))
            .foregroundStyle(ProviderTheme.color(for: provider))
    }
}
