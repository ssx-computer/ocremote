import SwiftUI
import UIKit

// MARK: - 原生 Markdown 渲染（iOS 15+，无第三方依赖）
// 支持标题、段落、无序/有序列表、引用、代码块、分割线、表格，以及行内粗体/斜体/代码/链接。

struct MarkdownView: View {
    let text: String

    private var blocks: [MarkdownBlock] {
        MarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                MarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MarkdownBlock: Identifiable {
    let id: Int
    let kind: Kind

    enum Kind {
        case paragraph(String)
        case heading(level: Int, text: String)
        case code(code: String, language: String)
        case unordered(items: [String])
        case ordered(items: [(number: Int, text: String)])
        case quote(String)
        case table(headers: [String], rows: [[String]])
        case divider
    }
}

private enum MarkdownParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        func append(_ kind: MarkdownBlock.Kind) {
            blocks.append(MarkdownBlock(id: blocks.count, kind: kind))
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                index += 1
                continue
            }

            // ``` 代码块（流式输出时未闭合也能即时显示）
            if line.hasPrefix("```") {
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                append(.code(code: codeLines.joined(separator: "\n"), language: language))
                continue
            }

            if let heading = heading(line) {
                append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if isDivider(line) {
                append(.divider)
                index += 1
                continue
            }

            // GitHub 风格表格：当前行是表头，下一行是 | --- | --- |
            if line.contains("|"), index + 1 < lines.count,
               isTableSeparator(lines[index + 1]) {
                let headers = tableCells(line)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    if row.isEmpty || !row.contains("|") { break }
                    rows.append(tableCells(row))
                    index += 1
                }
                append(.table(headers: headers, rows: rows))
                continue
            }

            if line.hasPrefix(">") {
                var quoted: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard item.hasPrefix(">") else { break }
                    var content = String(item.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoted.append(content)
                    index += 1
                }
                append(.quote(quoted.joined(separator: "\n")))
                continue
            }

            if unorderedItem(line) != nil {
                var items: [String] = []
                while index < lines.count {
                    let itemLine = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let item = unorderedItem(itemLine) else { break }
                    items.append(item)
                    index += 1
                }
                append(.unordered(items: items))
                continue
            }

            if orderedItem(line) != nil {
                var items: [(number: Int, text: String)] = []
                while index < lines.count {
                    let itemLine = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let item = orderedItem(itemLine) else { break }
                    items.append(item)
                    index += 1
                }
                append(.ordered(items: items))
                continue
            }

            // 普通段落：保留源文本中的换行，遇到下一个块级结构停止。
            var paragraph: [String] = []
            while index < lines.count {
                let item = lines[index]
                let trimmed = item.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { break }
                if !paragraph.isEmpty && isBlockStart(lines, at: index) { break }
                paragraph.append(item)
                index += 1
            }
            append(.paragraph(paragraph.joined(separator: "\n")))
        }
        return blocks
    }

    private static func isBlockStart(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("```") || line.hasPrefix(">") || isDivider(line) { return true }
        if heading(line) != nil || unorderedItem(line) != nil || orderedItem(line) != nil { return true }
        return line.contains("|") && index + 1 < lines.count && isTableSeparator(lines[index + 1])
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let count = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(count), line.count > count else { return nil }
        let rest = line.dropFirst(count)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return (count, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func unorderedItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func orderedItem(_ line: String) -> (number: Int, text: String)? {
        let digits = line.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let marker = rest.first, marker == "." || marker == ")" else { return nil }
        let afterMarker = rest.dropFirst()
        guard afterMarker.first == " " else { return nil }
        return (number, afterMarker.trimmingCharacters(in: .whitespaces))
    }

    private static func isDivider(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }
    }

    private static func tableCells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("|") || line.contains("-") else { return false }
        let cells = tableCells(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let compact = cell.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "")
            return compact.count >= 3 && compact.allSatisfy { $0 == "-" }
        }
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            MarkdownInlineText(text: text)
                .font(.body)
                .textSelection(.enabled)

        case .heading(let level, let text):
            MarkdownInlineText(text: text)
                .font(headingFont(level))
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 4 : 0)

        case .code(let code, let language):
            MarkdownCodeBlock(code: code, language: language)

        case .unordered(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        MarkdownInlineText(text: item)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .ordered(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(item.number).")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        MarkdownInlineText(text: item.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .quote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 3)
                MarkdownInlineText(text: text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case .table(let headers, let rows):
            MarkdownTable(headers: headers, rows: rows)

        case .divider:
            Divider().padding(.vertical, 2)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title2.bold()
        case 2: return .title3.bold()
        case 3: return .headline
        default: return .body.weight(.semibold)
        }
    }
}

private struct MarkdownInlineText: View {
    let text: String

    private var attributed: AttributedString {
        // inlineOnly 不会把 <tag> 当 HTML 执行，因此无需再转义 < >。
        // 块级结构已经由 MarkdownParser 处理，这里只处理粗体、斜体、行内代码、链接和删除线。
        if let parsed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return parsed
        }
        return AttributedString(text)
    }

    var body: some View {
        Text(attributed)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownCodeBlock: View {
    let code: String
    let language: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "代码" : language)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct MarkdownTable: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        MarkdownInlineText(text: header)
                            .font(.caption.weight(.semibold))
                            .padding(8)
                            .frame(width: 140, alignment: .leading)
                    }
                }
                .background(Color(.tertiarySystemFill))
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { columnIndex, _ in
                            MarkdownInlineText(text: columnIndex < row.count ? row[columnIndex] : "")
                                .font(.caption)
                                .padding(8)
                                .frame(width: 140, alignment: .leading)
                        }
                    }
                    if rowIndex < rows.count - 1 { Divider() }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
        }
    }
}
