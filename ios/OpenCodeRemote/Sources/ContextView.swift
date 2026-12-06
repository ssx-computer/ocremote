import SwiftUI

// MARK: - 上下文查看器（opencode 当前会话的完整上下文消息）

struct ContextView: View {
    @EnvironmentObject var app: AppState
    let sessionID: String

    @State private var messages: [OCMessage] = []
    @State private var loading = true
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Group {
                if loading {
                    ProgressView("读取上下文…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    EmptyStateView(systemImage: "exclamationmark.triangle", title: "读取失败", message: error, actionTitle: "重试") {
                        load()
                    }
                } else if messages.isEmpty {
                    EmptyStateView(systemImage: "doc.text.magnifyingglass", title: "暂无上下文", message: "这个会话还没有加载到上下文消息")
                } else {
                    List {
                        Section("共 \(messages.count) 条上下文消息") {
                            ForEach(messages) { msg in
                                ContextMessageRow(message: msg)
                            }
                        }
                    }
                }
            }
            .navigationTitle("上下文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task { load() }
    }

    private func load() {
        guard let api = app.api else { return }
        loading = true
        error = nil
        Task {
            do {
                messages = try await api.context(sessionID: sessionID)
                loading = false
            } catch {
                self.error = error.localizedDescription
                loading = false
            }
        }
    }
}

struct ContextMessageRow: View {
    let message: OCMessage
    @State private var expanded = false

    private var preview: String {
        if let text = message.text { return text }
        if let content = message.content {
            let texts = content.compactMap { $0.text }.joined(separator: " ")
            if !texts.isEmpty { return texts }
            let tools = content.filter { $0.type == "tool" }.compactMap { $0.name }
            if !tools.isEmpty { return "工具: " + tools.joined(separator: ", ") }
        }
        return message.type
    }

    private var detail: String {
        var parts: [String] = ["ID: \(message.id)", "类型: \(message.type)"]
        if let agent = message.agent { parts.append("Agent: \(agent)") }
        if let model = message.model?.id { parts.append("模型: \(model)") }
        if let outcome = message.outcome { parts.append("结果: \(outcome)") }
        if let error = message.error?.message { parts.append("错误: \(error)") }
        if let content = message.content {
            for (i, part) in content.enumerated() {
                parts.append("[\(i)] \(part.type): \(part.text ?? part.name ?? "")")
            }
        }
        if let text = message.text { parts.append("内容: \(text)") }
        return parts.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(message.type)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let date = message.time?.created {
                    Text(Date(timeIntervalSince1970: date / 1000), style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(preview)
                .font(.subheadline)
                .lineLimit(expanded ? nil : 2)
                .textSelection(.enabled)

            if expanded {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { expanded.toggle() } }
    }

    private var icon: String {
        switch message.type {
        case "user": "person.fill"
        case "assistant": "sparkles"
        case "idle": "checkmark.circle"
        case "system": "gearshape.fill"
        default: "doc"
        }
    }

    private var color: Color {
        switch message.type {
        case "user": .blue
        case "assistant": .purple
        case "idle": .green
        default: .secondary
        }
    }
}
