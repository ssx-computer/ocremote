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

    // 正在流式输出的草稿（assistantMessageID → 累积文本）
    @Published var streamDrafts: [String: String] = [:]
    // 正在运行的会话
    @Published var busySessions: Set<String> = []

    // 每个会话的消息缓存（会话 ID → 消息数组）
    @Published var messagesBySession: [String: [OCMessage]] = [:]

    // 待回答的表单（question 工具）
    @Published var activeForms: [OCForm] = []

    var api: APIClient?
    private var sse: SSEClient?
    private var pollTimer: Timer?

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
        messagesBySession = [:]
        streamDrafts = [:]
        busySessions = []
        activePermissions = []
        activeForms = []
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

        // 权限轮询（SSE 没有可靠权限事件时兜底）
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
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

        default:
            break
        }
    }

    // MARK: 数据刷新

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
        do {
            let forms = try await api.forms()
            activeForms = forms
        } catch {
            // 静默
        }
    }

    /// 回答表单（question 工具）
    func replyForm(_ form: OCForm, answers: [String: Any]) {
        activeForms.removeAll { $0.id == form.id }
        guard let api else { return }
        Task {
            try? await api.replyForm(sessionID: form.sessionID, formID: form.id, answer: answers)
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
