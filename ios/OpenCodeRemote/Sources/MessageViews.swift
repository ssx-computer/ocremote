import SwiftUI

// MARK: - 消息气泡

struct MessageBubble: View {
    let message: OCMessage

    var body: some View {
        switch message.type {
        case "user":
            UserBubble(text: message.text ?? "")
        case "assistant":
            AssistantBubble(message: message)
        case "idle":
            IdleBubble(message: message)
        default:
            EmptyView()
        }
    }
}

// MARK: 用户消息（右侧蓝气泡，iOS 风格）

struct UserBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 60)
            Text(text)
                .font(.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.blue, in: BubbleShape(right: true))
                .textSelection(.enabled)
        }
    }
}

// MARK: 助手消息（左侧，含文本/工具/推理块）

struct AssistantBubble: View {
    let message: OCMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 模型信息头
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.tint)
                if let provider = message.model?.providerID {
                    ProviderBadge(provider: provider, size: 10)
                }
                Text([message.agent ?? "", message.model?.id ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            // 错误
            if let err = message.error, message.content?.isEmpty != false {
                Label(err.message ?? err.type ?? "执行出错", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // 内容部件
            ForEach(Array((message.content ?? []).enumerated()), id: \.offset) { _, part in
                switch part.type {
                case "text":
                    MarkdownishText(text: part.text ?? "")
                case "tool":
                    ToolPartView(part: part)
                case "reasoning":
                    if let text = part.text, !text.isEmpty {
                        ReasoningView(text: text)
                    }
                default:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: BubbleShape(right: false))
    }
}

// MARK: 流式输出气泡

struct StreamingBubble: View {
    let text: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.tint)
                    Text("正在生成…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !text.isEmpty {
                    MarkdownishText(text: text)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: BubbleShape(right: false))
            Spacer(minLength: 60)
        }
    }
}

struct TypingBubble: View {
    var body: some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(Color(.systemGray2))
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemBackground), in: BubbleShape(right: false))
            Spacer(minLength: 60)
        }
    }
}

// MARK: 空闲/结束状态

struct IdleBubble: View {
    let message: OCMessage

    var body: some View {
        HStack {
            Label(
                message.outcome == "succeeded" ? "已完成" : (message.outcome == "interrupted" ? "已中断" : "执行失败"),
                systemImage: message.outcome == "succeeded" ? "checkmark.circle" : (message.outcome == "interrupted" ? "pause.circle" : "xmark.circle")
            )
            .font(.caption)
            .foregroundStyle(message.outcome == "succeeded" ? .green : (message.outcome == "interrupted" ? .secondary : .red))
            Spacer()
        }
        .padding(.horizontal, 4)
    }
}

// MARK: 工具调用卡片

struct ToolPartView: View {
    let part: ContentPart
    @State private var expanded = false

    private var statusIcon: (String, Color) {
        switch part.state?.status {
        case "running", "streaming": ("gearshape.2", .orange)
        case "error": ("exclamationmark.triangle.fill", .red)
        case "completed": ("checkmark.circle.fill", .green)
        default: ("wrench.and.screwdriver", .secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: statusIcon.0)
                        .foregroundStyle(statusIcon.1)
                        .font(.subheadline)
                    Text(part.name ?? part.id ?? "工具")
                        .font(.subheadline.monospaced().weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if let input = part.state?.input, !input.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("输入")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(input.description)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 160, alignment: .top)
                            .clipped()
                        }
                    }
                    if let output = part.state?.output, !output.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("输出")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(String(output.description.prefix(4000)))
                                .font(.system(.caption, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(expanded ? nil : 4)
                        }
                    }
                }
                .padding(12)
            }
        }
        .background(Color(.tertiarySystemFill).opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: 推理过程（可折叠）

struct ReasoningView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut) { expanded.toggle() }
            } label: {
                Label("思考过程", systemImage: "brain.head.profile")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if expanded {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: 轻量 Markdown 文本（代码块 + 代码字体 + 粗体）

struct MarkdownishText: View {
    let text: String

    /// 拆出 ``` 代码块
    private var segments: [Segment] {
        var result: [Segment] = []
        var current = ""
        var inCode = false
        var language = ""
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode {
                    result.append(.code(current, language))
                    current = ""
                    inCode = false
                } else {
                    if !current.isEmpty {
                        result.append(.text(current))
                        current = ""
                    }
                    inCode = true
                    language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            } else {
                current += line + "\n"
            }
        }
        if inCode {
            result.append(.code(current, ""))
        } else if !current.isEmpty {
            result.append(.text(current))
        }
        return result
    }

    enum Segment {
        case text(String)
        case code(String, String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                switch seg {
                case .text(let t):
                    Text(AttributedString(markdownish: t))
                        .font(.body)
                        .textSelection(.enabled)
                case .code(let code, let lang):
                    VStack(alignment: .leading, spacing: 0) {
                        if !lang.isEmpty {
                            Text(lang)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                        }
                    }
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }
}

extension AttributedString {
    init(markdownish raw: String) {
        // 先转义 < > 以避免被当作 HTML；` **bold** ` `code`
        var result = AttributedString()
        var pattern: String
        let escaped = raw
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        pattern = escaped
        // 用 Do try 解析基础 Markdown（行内代码、粗体）
        if let parsed = try? AttributedString(
            markdown: pattern,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            result = parsed
        } else {
            result = AttributedString(escaped)
        }
        self = result
    }
}

// MARK: - 气泡形状

struct BubbleShape: Shape {
    let right: Bool

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 18
        let tail: CGFloat = 6
        var p = Path()
        if right {
            p.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
            // 右下角收一个小尾巴（用一个三角形近似）
            p.addPath(Path { path in
                path.move(to: CGPoint(x: rect.maxX - tail, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tail))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.closeSubpath()
            })
        } else {
            p.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
        }
        return p
    }
}
