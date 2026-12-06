import Foundation
import SwiftUI

// MARK: - 全局状态中枢：连接、会话列表、SSE 事件分发、权限

@MainActor
final class AppState: ObservableObject {
    // 连接状态
    @Published var connectionState: ConnState = .idle
    @Published var serverConfig: ServerConfig?
    @Published var serverError: String?

    // 会话
    @Published var sessions: [OCSession] = []
    @Published var activePermissions: [PermissionRequest] = []

    // opencode 当前工作区与已知项目
    @Published var openCodeWorkspace: String?
    @Published var openCodeProjects: [OCProject] = []
    // 文件页用户选择的工作区；所有工作区的浏览路径分别保存，切换 Tab 后恢复。
    @Published var selectedWorkspace: String?
    @Published var fileBrowserPaths: [String: String] = [:]

    // 正在流式输出的草稿（assistantMessageID → 累积文本）
    @Published var streamDrafts: [String: String] = [:]
    // 正在运行的会话
    @Published var busySessions: Set<String> = []

    // 每个会话的消息缓存（会话 ID → 消息数组）
    @Published var messagesBySession: [String: [OCMessage]] = [:]

    // 待回答的表单（question 工具）
    @Published var activeForms: [OCForm] = []
    @Published var formError: String?
    @Published var submittingForms: Set<String> = []

    var api: APIClient?
    private var sse: SSEClient?
    private var pollTimer: Timer?
    // 表单同步的并发保护：防止旧轮询结果覆盖刚到的 form.created 事件。
    private var formsRevision = 0
    private var formsPollSeq = 0
    private var focusedSessionID: String?

    enum ConnState: Equatable {
        case idle, connecting, connected, disconnected
    }

    // MARK: 连接生命周期

    func connect(config: ServerConfig, token: String) {
        serverConfig = config
        let client = APIClient(host: config.host, port: config.port, token: token)
        api = client
        connectionState = .connecting
        serverError = nil

        Task {
            do {
                let who = try await client.whoami()
                self.serverConfig?.opencodeVersion = who.opencode
                self.serverConfig?.directory = who.directory
                self.connectionState = .connected
                self.startSSE(client: client)
                await self.refreshSessions()
                await self.pollForms()
                await self.refreshWorkspace()
            } catch {
                self.connectionState = .disconnected
                self.serverError = error.localizedDescription
                // 尝试离线重连：SSE 会自动重试
                self.startSSE(client: client)
            }
        }
    }

    func loadSavedAndConnect() {
        if let (config, token) = ServerStore.load() {
            connect(config: config, token: token)
        }
    }

    func disconnect() {
        sse?.stop()
        sse = nil
        pollTimer?.invalidate()
        pollTimer = nil
        ServerStore.clear()
        api = nil
        serverConfig = nil
        sessions = []
        openCodeWorkspace = nil
        openCodeProjects = []
        selectedWorkspace = nil
        messagesBySession = [:]
        streamDrafts = [:]
        busySessions = []
        activePermissions = []
        activeForms = []
        formError = nil
        submittingForms = []
        connectionState = .idle
    }

    // MARK: SSE

    private func startSSE(client: APIClient) {
        sse?.stop()
        guard let config = serverConfig else { return }
        let streamURL = APIClient.eventURL(host: config.host, port: config.port, token: client.token)
        let stream = SSEClient(url: streamURL)
        stream.onConnected = { [weak self] in
            Task { @MainActor in
                if self?.connectionState != .connected {
                    self?.connectionState = .connected
                    self?.serverError = nil
                    await self?.refreshSessions()
                }
                await self?.pollForms()
            }
        }
        stream.onDisconnected = { [weak self] in
            Task { @MainActor in
                if self?.connectionState == .connected {
                    self?.connectionState = .disconnected
                }
            }
        }
        stream.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handle(event: event)
            }
        }
        stream.start()
        sse = stream

        // 权限轮询 + question 表单兜底（正常由 SSE 实时驱动）
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollPermissions()
                await self?.pollForms()
            }
        }
    }

    // MARK: SSE 事件处理

    private func handle(event: SSEEvent) {
        let data = event.data
        let sid = data?.sessionID ?? ""

        switch event.type {
        case "session.inbox.enqueued":
            // 用户消息入队 → 主动刷新该会话消息
            refreshMessages(sessionID: sid)

        case "session.execution.started":
            busySessions.insert(sid)

        case "session.step.started":
            busySessions.insert(sid)
            if let mid = data?.assistantMessageID, streamDrafts[mid] == nil {
                streamDrafts[mid] = ""
            }

        case "session.text.delta":
            if let mid = data?.assistantMessageID, let delta = data?.delta {
                streamDrafts[mid, default: ""] += delta
            }

        case "session.execution.succeeded", "session.execution.failed", "session.execution.interrupted":
            busySessions.remove(sid)
            refreshMessages(sessionID: sid)
            Task { await self.refreshSessions(fireAndForget: true) }

        case "form.created":
            // question 工具的真实事件结构：data.form 即完整 FormInfo。
            // 直接入列，不必等待下一次轮询。
            if let form = data?.form {
                formsRevision += 1
                activeForms.removeAll { $0.id == form.id }
                activeForms.append(form)
                formError = nil
            }

        case "form.replied", "form.cancelled":
            if let id = data?.id {
                formsRevision += 1
                activeForms.removeAll { $0.id == id }
                submittingForms.remove(id)
            }
            if !sid.isEmpty { refreshMessages(sessionID: sid) }

        default:
            break
        }
    }

    // MARK: 数据刷新

    /// 读取 opencode 自己的当前工作区和项目列表。
    /// 注意不能使用 ocbridge 的启动目录代替：opencode 可能已经被 CLI 切换到别的项目。
    func refreshWorkspace() async {
        guard let api else { return }
        if let location = try? await api.location() {
            openCodeWorkspace = location.directory
        }
        if let projects = try? await api.projects() {
            openCodeProjects = projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func selectWorkspace(_ directory: String) {
        selectedWorkspace = directory
    }

    private func workspaceKey(_ directory: String) -> String {
        var key = directory.replacingOccurrences(of: "\\", with: "/")
        while key.count > 1 && key.hasSuffix("/") { key.removeLast() }
        return key.lowercased()
    }

    func fileBrowserPath(for workspace: String) -> String {
        fileBrowserPaths[workspaceKey(workspace)] ?? ""
    }

    func setFileBrowserPath(_ relative: String, for workspace: String) {
        fileBrowserPaths[workspaceKey(workspace)] = relative
    }

    func refreshSessions(fireAndForget: Bool = false) async {
        guard let api else { return }
        do {
            let list = try await api.listSessions()
            if fireAndForget {
                // 合并 busy 状态（SSE 更权威）
                sessions = list
            } else {
                sessions = list
            }
            // 从会话时间推断 busy
            for s in list where s.isBusy {
                busySessions.insert(s.id)
            }
        } catch {
            if !fireAndForget {
                serverError = error.localizedDescription
                connectionState = .disconnected
            }
        }
    }

    func refreshMessages(sessionID: String) {
        guard let api else { return }
        Task {
            do {
                let msgs = try await api.messages(sessionID: sessionID)
                messagesBySession[sessionID] = msgs
                streamDrafts = streamDrafts.filter { draftKey in
                    // 清理属于该会话且已落盘的草稿（消息里已出现）
                    !msgs.contains { $0.id == draftKey.key }
                }
            } catch {
                // 静默失败：SSE 会继续
            }
        }
    }

    func createSession(title: String?, directory: String? = nil) async throws -> OCSession {
        guard let api else { throw APIError.server(status: 0, message: "未连接") }
        let s = try await api.createSession(title: title, directory: directory)
        await refreshSessions()
        return s
    }

    // MARK: 权限

    private func pollPermissions() async {
        guard let api, connectionState == .connected else { return }
        do {
            let reqs = try await api.permissionRequests()
            activePermissions = reqs
        } catch {
            // 静默
        }
    }

    private func pollForms() async {
        guard let api, connectionState == .connected else { return }
        formsPollSeq += 1
        let sequence = formsPollSeq
        let revisionAtStart = formsRevision

        // /api/form 只覆盖 bridge 当前工作目录；会话绑定到其它工作区时它返回空。
        // 因此必须同时查询会话级 /api/session/{id}/form。
        var collected: [OCForm] = []
        do {
            collected = try await api.forms()
        } catch {
            // 全局接口失败不致命，会话级接口仍可继续。
        }

        var sessionIDs = Set(activeForms.map(\.sessionID))
        if let focusedSessionID { sessionIDs.insert(focusedSessionID) }
        var failedSessions = Set<String>()
        for sid in sessionIDs {
            do {
                let sessionForms = try await api.forms(sessionID: sid)
                collected.removeAll { $0.sessionID == sid }
                collected.append(contentsOf: sessionForms)
            } catch {
                // 保留该会话已有表单，等下一轮再试。
                failedSessions.insert(sid)
            }
        }

        guard sequence == formsPollSeq else { return }

        // 请求发出后 SSE 又改了状态：以事件结果为准，绝不能用旧轮询覆盖。
        let revisionChanged = revisionAtStart != formsRevision
        if revisionChanged || !failedSessions.isEmpty {
            let ids = Set(collected.map(\.id))
            for local in activeForms where !ids.contains(local.id) {
                if revisionChanged || failedSessions.contains(local.sessionID) {
                    collected.append(local)
                }
            }
        }

        // 去重时保留顺序，避免同一个 form 重复入列。
        var seen = Set<String>()
        activeForms = collected.filter { seen.insert($0.id).inserted }
        if activeForms.isEmpty { formError = nil }
    }

    func setFocusedSession(_ id: String?) {
        focusedSessionID = id
    }

    func refreshForms() async {
        await pollForms()
    }

    /// 回答表单（question 工具）。成功后才移除，失败时保留答案并显示错误。
    func replyForm(_ form: OCForm, answers: [String: Any]) {
        guard let api, !submittingForms.contains(form.id) else { return }
        submittingForms.insert(form.id)
        formError = nil
        Task {
            do {
                try await api.replyForm(sessionID: form.sessionID, formID: form.id, answer: answers)
                activeForms.removeAll { $0.id == form.id }
                refreshMessages(sessionID: form.sessionID)
            } catch {
                formError = "回答提交失败：\(error.localizedDescription)"
            }
            submittingForms.remove(form.id)
            await pollForms()
        }
    }

    func cancelForm(_ form: OCForm) {
        guard let api else { return }
        formError = nil
        Task {
            do {
                try await api.cancelForm(sessionID: form.sessionID, formID: form.id)
                activeForms.removeAll { $0.id == form.id }
                refreshMessages(sessionID: form.sessionID)
            } catch {
                formError = "取消问题失败：\(error.localizedDescription)"
            }
            await pollForms()
        }
    }

    func replyPermission(_ req: PermissionRequest, allow: Bool, always: Bool) {
        guard let api else { return }
        activePermissions.removeAll { $0.id == req.id }
        let decision = allow ? (always ? "always" : "once") : "reject"
        Task {
            try? await api.replyPermission(sessionID: req.sessionID, requestID: req.id, decision: decision)
        }
    }

    // MARK: 发送

    func send(text: String, sessionID: String) async {
        guard let api, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // 乐观插入用户消息
        let optimistic = OCMessage(
            id: "local_\(UUID().uuidString)",
            type: "user",
            text: text,
            content: nil,
            agent: nil,
            model: nil,
            time: .init(created: Date().timeIntervalSince1970 * 1000),
            error: nil,
            outcome: nil
        )
        messagesBySession[sessionID, default: []].append(optimistic)
        busySessions.insert(sessionID)
        do {
            try await api.prompt(sessionID: sessionID, text: text)
            // SSE inbox 事件会触发刷新，这里也兜底刷一次
            refreshMessages(sessionID: sessionID)
        } catch {
            serverError = error.localizedDescription
            busySessions.remove(sessionID)
        }
    }

    func interrupt(sessionID: String) {
        guard let api else { return }
        Task {
            try? await api.interrupt(sessionID: sessionID)
        }
    }

    // MARK: 显示辅助

    /// 当前会话的流式草稿（取最新一个进行中的 assistant 消息）
    func currentDraft(for sessionID: String) -> (messageID: String, text: String)? {
        // 找出该会话中不在已落盘消息里的草稿
        let settled = Set((messagesBySession[sessionID] ?? []).map(\.id))
        let drafts = streamDrafts.filter { !settled.contains($0.key) }
        guard let newest = drafts.max(by: { $0.value.count < $1.value.count }) else { return nil }
        return (newest.key, newest.value)
    }
}
