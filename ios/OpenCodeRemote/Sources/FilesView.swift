import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 工作区文件浏览器（浏览 / 上传 / 下载 / 新建 txt）

struct FilesView: View {
    @EnvironmentObject var app: AppState

    @State private var items: [FSItem] = []
    @State private var currentRel = ""          // 相对工作区根目录，空字符串代表根
    @State private var loading = false
    @State private var error: String?
    @State private var uploading = false
    @State private var showImporter = false
    @State private var showNewFile = false
    @State private var showWorkspacePicker = false
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var alertText = ""
    @State private var showAlert = false

    private var workspace: String {
        app.selectedWorkspace ?? app.openCodeWorkspace ?? app.serverConfig?.directory ?? ""
    }

    /// 全部 opencode 工作区：已知项目 + 各会话绑定的目录 + 当前目录，去重。
    private var workspaceChoices: [WorkspaceChoice] {
        var seen = Set<String>()
        var out: [WorkspaceChoice] = []
        func add(_ path: String?) {
            guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return }
            let key = path.replacingOccurrences(of: "\\", with: "/").lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            out.append(WorkspaceChoice(path: path))
        }
        add(app.selectedWorkspace)
        add(app.openCodeWorkspace)
        for project in app.openCodeProjects { add(project.canonical) }
        for session in app.sessions { add(session.location?.directory) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var workspaceName: String {
        let trimmed = workspace.replacingOccurrences(of: "\\", with: "/")
        return trimmed.components(separatedBy: "/").filter { !$0.isEmpty }.last ?? workspace
    }

    private var currentAbs: String {
        pathJoin(workspace, currentRel)
    }

    private var sortedItems: [FSItem] {
        items.sorted { l, r in
            if l.isDir != r.isDir { return l.isDir }
            return displayName(l).localizedCaseInsensitiveCompare(displayName(r)) == .orderedAscending
        }
    }

    var body: some View {
        NavigationView {
            Group {
                if workspace.isEmpty {
                    EmptyStateView(systemImage: "folder.badge.questionmark", title: "尚未连接工作区", message: "连接电脑后会显示它的工作区目录。")
                } else if loading && items.isEmpty {
                    ProgressView("读取工作区…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error, items.isEmpty {
                    EmptyStateView(systemImage: "externaldrive.badge.exclamationmark", title: "读取失败", message: error, actionTitle: "重试") {
                        load()
                    }
                } else {
                    List {
                        Section {
                            Button {
                                showWorkspacePicker = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "folder.badge.gearshape")
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(workspaceName)
                                            .foregroundStyle(.primary)
                                        Text(workspace)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                    }
                                    Spacer()
                                    Text("\(workspaceChoices.count) 个")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } header: {
                            Text("opencode 工作区")
                        }

                        if !currentRel.isEmpty {
                            Section {
                                Button {
                                    goUp()
                                } label: {
                                    Label("返回上级", systemImage: "arrow.up.backward")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }

                        Section {
                            if sortedItems.isEmpty {
                                Text("这个目录是空的")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(sortedItems) { item in
                                row(item)
                            }
                        } header: {
                            Text(currentRel.isEmpty ? workspace : currentRel)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    }
                    .refreshable { load() }
                }
            }
            .navigationTitle(currentRel.isEmpty ? "工作区" : (currentRel as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showImporter = true
                        } label: {
                            Label("上传文件", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            showNewFile = true
                        } label: {
                            Label("新建文本文件", systemImage: "doc.badge.plus")
                        }
                        Divider()
                        Button {
                            load()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        if uploading {
                            ProgressView()
                        } else {
                            Image(systemName: "plus.circle")
                        }
                    }
                    .disabled(uploading)
                }
            }
            .task {
                await app.refreshWorkspace()
                await app.refreshSessions(fireAndForget: true)
                if app.selectedWorkspace == nil {
                    app.selectWorkspace(app.openCodeWorkspace ?? app.serverConfig?.directory ?? "")
                }
                currentRel = app.fileBrowserPath(for: workspace)
                load()
            }
            .onAppear {
                // 初次进入由 .task 初始化；之后从其它 Tab 切回来时恢复该工作区路径。
                guard app.selectedWorkspace != nil else { return }
                let saved = app.fileBrowserPath(for: workspace)
                if saved != currentRel || items.isEmpty {
                    currentRel = saved
                    items = []
                    load()
                }
            }
            .onChange(of: workspace) { _ in
                currentRel = app.fileBrowserPath(for: workspace)
                items = []
                load()
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                upload(urls)
            case .failure(let err):
                showOperationError(err.localizedDescription)
            }
        }
        .sheet(isPresented: $showNewFile) {
            NewTextFileSheet(
                directory: currentAbs,
                location: workspace,
                existingNames: Set(items.map { displayName($0).lowercased() })
            ) {
                load()
            }
        }
        .sheet(isPresented: $showWorkspacePicker) {
            WorkspacePickerSheet(workspaces: workspaceChoices, selected: workspace)
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ActivityView(items: [shareURL])
            }
        }
        .alert("操作失败", isPresented: $showAlert) {
            Button("好") {}
        } message: {
            Text(alertText)
        }
    }

    @ViewBuilder
    private func row(_ item: FSItem) -> some View {
        if item.isDir {
            Button {
                navigate(to: trimmedRelative(item.path))
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.tint)
                    Text(displayName(item))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            NavigationLink {
                FileViewerView(absPath: pathJoin(workspace, item.path), displayPath: trimmedRelative(item.path), workspace: workspace)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: fileIcon(item))
                        .foregroundStyle(.secondary)
                    Text(displayName(item))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                    download(item)
                } label: {
                    Label("下载", systemImage: "square.and.arrow.down")
                }
                .tint(.blue)
            }
        }
    }

    private func displayName(_ item: FSItem) -> String {
        trimmedRelative(item.path).components(separatedBy: "/").last ?? item.path
    }

    private func fileIcon(_ item: FSItem) -> String {
        let name = displayName(item).lowercased()
        if name.hasSuffix(".swift") { return "swift" }
        if name.hasSuffix(".md") { return "doc.richtext" }
        if name.hasSuffix(".json") || name.hasSuffix(".yaml") || name.hasSuffix(".yml") { return "curlybraces" }
        if name.hasSuffix(".png") || name.hasSuffix(".jpg") || name.hasSuffix(".jpeg") || name.hasSuffix(".gif") { return "photo" }
        if name.hasSuffix(".zip") || name.hasSuffix(".ipa") { return "archivebox" }
        return "doc.text"
    }

    private func navigate(to relative: String) {
        currentRel = trimmedRelative(relative)
        app.setFileBrowserPath(currentRel, for: workspace)
        items = []
        load()
    }

    private func goUp() {
        var parts = trimmedRelative(currentRel).components(separatedBy: "/").filter { !$0.isEmpty }
        if !parts.isEmpty { parts.removeLast() }
        navigate(to: parts.joined(separator: "/"))
    }

    private func load() {
        guard let api = app.api, !workspace.isEmpty else {
            if workspace.isEmpty {
                error = "尚未连接电脑工作区"
            }
            return
        }
        loading = true
        error = nil
        app.setFileBrowserPath(currentRel, for: workspace)
        let path = currentAbs
        let location = workspace
        Task {
            do {
                let list = try await api.listDir(path: path, location: location)
                await MainActor.run {
                    items = list
                    loading = false
                }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    loading = false
                }
            }
        }
    }

    private func upload(_ urls: [URL]) {
        guard let api = app.api, !urls.isEmpty else { return }
        let destDir = currentAbs
        let location = workspace
        var used = Set(items.map { displayName($0).lowercased() })
        uploading = true
        Task {
            var failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    // 限制单文件 100MB，避免手机内存被直接打爆。
                    let values = try url.resourceValues(forKeys: [.fileSizeKey])
                    if let size = values.fileSize, size > 100 * 1024 * 1024 {
                        throw NSError(domain: "OCRemote", code: 1, userInfo: [NSLocalizedDescriptionKey: "文件超过 100MB"])
                    }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    let name = uniqueName(url.lastPathComponent.isEmpty ? "未命名文件" : url.lastPathComponent, used: &used)
                    try await api.writeFile(absPath: pathJoin(destDir, name), data: data, location: location)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            await MainActor.run {
                uploading = false
                load()
                if !failures.isEmpty {
                    alertText = failures.joined(separator: "\n")
                    showAlert = true
                }
            }
        }
    }

    private func download(_ item: FSItem) {
        guard let api = app.api else { return }
        let abs = pathJoin(workspace, item.path)
        let location = workspace
        Task {
            do {
                let data = try await api.readFileData(absPath: abs, location: location)
                let url = try makeDownloadFile(name: displayName(item), data: data)
                await MainActor.run {
                    shareURL = url
                    showShare = true
                }
            } catch {
                await MainActor.run {
                    showOperationError("下载失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func showOperationError(_ message: String) {
        alertText = message
        showAlert = true
    }

    private func uniqueName(_ raw: String, used: inout Set<String>) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !used.contains(name.lowercased()) {
            used.insert(name.lowercased())
            return name
        }
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ext.isEmpty ? name : ns.deletingPathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            if !used.contains(candidate.lowercased()) {
                used.insert(candidate.lowercased())
                return candidate
            }
            index += 1
        }
    }
}

// MARK: - 工作区选择

struct WorkspaceChoice: Identifiable {
    let path: String
    var id: String { path.replacingOccurrences(of: "\\", with: "/").lowercased() }

    var name: String {
        let parts = path.replacingOccurrences(of: "\\", with: "/")
            .components(separatedBy: "/")
            .filter { !$0.isEmpty }
        return parts.last ?? path
    }
}

struct WorkspacePickerSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let workspaces: [WorkspaceChoice]
    let selected: String
    @State private var search = ""

    private var filtered: [WorkspaceChoice] {
        workspaces.filter {
            search.isEmpty
                || $0.name.localizedCaseInsensitiveContains(search)
                || $0.path.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(filtered) { workspace in
                        Button {
                            app.selectWorkspace(workspace.path)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(workspace.name)
                                        .foregroundStyle(.primary)
                                    Text(workspace.path)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                                Spacer()
                                if samePath(workspace.path, selected) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("opencode 全部工作区（\(workspaces.count)）")
                }
            }
            .searchable(text: $search, prompt: "搜索工作区")
            .navigationTitle("选择工作区")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await app.refreshWorkspace()
                            await app.refreshSessions(fireAndForget: true)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }
}

// MARK: - 新建文本文件

struct NewTextFileSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let directory: String
    let location: String
    let existingNames: Set<String>
    let onCreated: () -> Void

    @State private var name = "新建文本.txt"
    @State private var content = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("文件名")) {
                    TextField("文件名", text: $name)
                        .autocapitalization(.none)
                }
                Section(header: Text("内容（可留空）")) {
                    TextEditor(text: $content)
                        .frame(minHeight: 180)
                        .font(.system(.body, design: .monospaced))
                }
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("新建文本文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        create()
                    } label: {
                        if busy { ProgressView() } else { Text("创建") }
                    }
                    .disabled(busy)
                }
            }
        }
    }

    private func create() {
        guard let api = app.api else {
            error = "尚未连接"
            return
        }
        var fileName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if fileName.isEmpty { fileName = "新建文本.txt" }
        if !fileName.lowercased().hasSuffix(".txt") { fileName += ".txt" }
        if fileName.contains("/") || fileName.contains("\\") {
            error = "文件名不能包含路径分隔符"
            return
        }
        if existingNames.contains(fileName.lowercased()) {
            error = "同名文件已存在"
            return
        }
        busy = true
        error = nil
        let abs = pathJoin(directory, fileName)
        let data = Data(content.utf8)
        Task {
            do {
                try await api.writeFile(absPath: abs, data: data, location: location)
                await MainActor.run {
                    busy = false
                    onCreated()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busy = false
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - 文件查看器（文本/代码，带下载）

struct FileViewerView: View {
    @EnvironmentObject var app: AppState
    let absPath: String
    let displayPath: String
    let workspace: String

    @State private var data: Data?
    @State private var content: String?
    @State private var binary = false
    @State private var loading = true
    @State private var error: String?
    @State private var showLineNumbers = true
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var alertText = ""
    @State private var showAlert = false

    private var lines: [String] {
        (content ?? "").components(separatedBy: "\n")
    }

    private var fileName: String {
        (displayPath as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if loading {
                ProgressView("读取文件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                EmptyStateView(systemImage: "doc.badge.ellipsis", title: "无法读取", message: error)
            } else if binary {
                VStack(spacing: 14) {
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 46))
                        .foregroundStyle(.secondary)
                    Text("二进制文件")
                        .font(.headline)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(data?.count ?? 0), countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        export()
                    } label: {
                        Label("下载文件", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    if !binary && content != nil {
                        Button {
                            showLineNumbers.toggle()
                        } label: {
                            Label(showLineNumbers ? "隐藏行号" : "显示行号", systemImage: "number")
                        }
                    }
                    Button {
                        export()
                    } label: {
                        Label("下载 / 分享", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { load() }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                ActivityView(items: [shareURL])
            }
        }
        .alert("操作失败", isPresented: $showAlert) {
            Button("好") {}
        } message: {
            Text(alertText)
        }
    }

    private func load() {
        guard let api = app.api else { return }
        Task {
            do {
                let fileData = try await api.readFileData(absPath: absPath, location: workspace)
                let text = String(data: fileData, encoding: .utf8)
                await MainActor.run {
                    data = fileData
                    content = text.map { String($0.prefix(2_000_000)) }
                    binary = text == nil
                    loading = false
                }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    loading = false
                }
            }
        }
    }

    private func export() {
        guard let data else { return }
        do {
            let url = try makeDownloadFile(name: fileName, data: data)
            shareURL = url
            showShare = true
        } catch {
            alertText = "创建临时文件失败：\(error.localizedDescription)"
            showAlert = true
        }
    }
}

// MARK: - 分享面板（iOS 15）

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 路径工具

func samePath(_ lhs: String, _ rhs: String) -> Bool {
    func normalize(_ s: String) -> String {
        var v = s.replacingOccurrences(of: "\\", with: "/")
        while v.count > 1 && v.hasSuffix("/") { v.removeLast() }
        return v.lowercased()
    }
    return normalize(lhs) == normalize(rhs)
}

func pathJoin(_ base: String, _ relative: String) -> String {
    var b = base.replacingOccurrences(of: "\\", with: "/")
    var r = relative.replacingOccurrences(of: "\\", with: "/")
    while b.count > 1 && b.hasSuffix("/") { b.removeLast() }
    while r.hasPrefix("/") { r.removeFirst() }
    return r.isEmpty ? b : b + "/" + r
}

func trimmedRelative(_ raw: String) -> String {
    var s = raw.replacingOccurrences(of: "\\", with: "/")
    while s.hasPrefix("/") { s.removeFirst() }
    while s.hasSuffix("/") { s.removeLast() }
    return s
}

func makeDownloadFile(name: String, data: Data) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OCRemoteDownloads", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
    let safeName = (name as NSString).lastPathComponent
    let url = dir.appendingPathComponent(safeName.isEmpty ? "download" : safeName)
    try data.write(to: url, options: .atomic)
    return url
}
