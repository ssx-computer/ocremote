import SwiftUI

// MARK: - 文件浏览器（浏览/阅读 PC 上的文件，包括 opencode 源码）

struct FilesView: View {
    @EnvironmentObject var app: AppState

    @State private var items: [FSItem] = []
    @State private var pathStack: [String] = [] // 面包屑路径
    @State private var loading = false
    @State private var error: String?

    private var currentPath: String {
        pathStack.joined()
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading && items.isEmpty {
                    ProgressView("读取目录…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    ContentUnavailableView {
                        Label("读取失败", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { load() }
                    }
                } else {
                    List {
                        if !pathStack.isEmpty {
                            Section {
                                Button {
                                    pathStack.removeLast()
                                    load()
                                } label: {
                                    Label("返回上级", systemImage: "arrow.up.backward")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        Section(pathStack.isEmpty ? "工作目录" : (pathStack.last as NSString?)?.lastPathComponent ?? "") {
                            ForEach(items.sorted(by: { l, r in
                                if l.isDir != r.isDir { return l.isDir }
                                return l.path.localizedCaseInsensitiveCompare(r.path) == .orderedAscending
                            })) { item in
                                if item.isDir {
                                    Button {
                                        pathStack.append(item.path + (item.path.hasSuffix("/") || item.path.hasSuffix("\\") ? "" : "/"))
                                        load()
                                    } label: {
                                        Label(item.path, systemImage: "folder.fill")
                                            .foregroundStyle(.primary)
                                    }
                                } else {
                                    NavigationLink {
                                        FileViewerView(absPath: absPath(of: item))
                                    } label: {
                                        Label(item.path, systemImage: "doc.text")
                                            .font(.subheadline)
                                    }
                                }
                            }
                        }
                    }
                    .refreshable { load() }
                }
            }
            .navigationTitle("文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(shortPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .task {
                if items.isEmpty { load() }
            }
        }
    }

    private var shortPath: String {
        let dir = app.serverConfig?.directory ?? ""
        if currentPath.hasPrefix(dir) {
            let rest = String(currentPath.dropFirst(dir.count))
            return "…" + rest
        }
        return currentPath
    }

    private func absPath(of item: FSItem) -> String {
        currentPath + item.path
    }

    private func load() {
        guard let api = app.api else { return }
        loading = true
        error = nil
        let path = currentPath.isEmpty ? (app.serverConfig?.directory ?? "") : currentPath
        Task {
            do {
                let list = try await api.listDir(path: path)
                items = list
                loading = false
            } catch {
                self.error = error.localizedDescription
                loading = false
            }
        }
    }
}

// MARK: - 文件查看器（文本/代码）

struct FileViewerView: View {
    @EnvironmentObject var app: AppState
    let absPath: String

    @State private var content: String?
    @State private var loading = true
    @State private var error: String?
    @State private var showLineNumbers = true

    private var lines: [String] {
        (content ?? "").components(separatedBy: "\n")
    }

    private var fileName: String {
        (absPath as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if loading {
                ProgressView("读取文件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ContentUnavailableView {
                    Label("无法读取", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text(error)
                }
            } else {
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 0) {
                        if showLineNumbers {
                            VStack(alignment: .trailing, spacing: 0) {
                                ForEach(0..<min(lines.count, 50000), id: \.self) { i in
                                    Text("\(i + 1)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color(.systemGray3))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 1)
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<min(lines.count, 50000), id: \.self) { i in
                                Text(lines[i].isEmpty ? " " : lines[i])
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 1)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .background(Color(.systemBackground))
            }
        }
        .navigationTitle(fileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("行号", isOn: $showLineNumbers)
                    .toggleStyle(.checkbox)
            }
        }
        .task { load() }
    }

    private func load() {
        guard let api = app.api else { return }
        Task {
            do {
                let text = try await api.readTextFile(absPath: absPath)
                content = String(text.prefix(2_000_000))
                loading = false
            } catch {
                self.error = error.localizedDescription
                loading = false
            }
        }
    }
}
