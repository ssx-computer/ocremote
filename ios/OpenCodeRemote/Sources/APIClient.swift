import Foundation

// MARK: - REST 客户端（手机 → ocbridge → opencode）

actor APIClient {
    let baseURL: URL
    let token: String
    private let session: URLSession

    init(host: String, port: Int, token: String) {
        self.baseURL = URL(string: "http://\(host):\(port)")!
        self.token = token
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    // MARK: 基础请求

    private func buildRequest(_ method: String, _ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = comps.queryItems ?? []
            comps.queryItems!.append(contentsOf: query)
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func run<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        var req = buildRequest(method, path, query: query)
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func runVoid(_ method: String, _ path: String, body: Data? = nil) async throws {
        var req = buildRequest(method, path)
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
    }

    private func check(_ resp: URLResponse, _ data: Data) throws {
        guard let http = resp as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if let s = String(data: data, encoding: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: .init(s.utf8)) as? [String: Any],
               let msg = obj["message"] as? String {
                throw APIError.server(status: http.statusCode, message: msg)
            }
            throw APIError.server(status: http.statusCode, message: String(data: data.prefix(200), encoding: .utf8) ?? "未知错误")
        }
    }

    // MARK: 静态辅助（配对阶段，无需 token）

    static func manifest(host: String, port: Int) async throws -> BridgeManifest {
        let url = URL(string: "http://\(host):\(port)/manifest")!
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw APIError.server(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, message: "不是 ocbridge 服务器")
        }
        return try JSONDecoder().decode(BridgeManifest.self, from: data)
    }

    static func pair(host: String, port: Int, code: String, deviceName: String) async throws -> PairResponse {
        let url = URL(string: "http://\(host):\(port)/pair")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["code": code, "name": deviceName])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            if let s = String(data: data, encoding: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: .init(s.utf8)) as? [String: Any],
               let msg = obj["message"] as? String {
                throw APIError.server(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, message: msg)
            }
            throw APIError.server(status: 0, message: "连接失败")
        }
        return try JSONDecoder().decode(PairResponse.self, from: data)
    }

    // MARK: 业务端点

    func whoami() async throws -> WhoamiResponse { try await run("GET", "whoami") }

    func listSessions() async throws -> [OCSession] {
        let r: SessionListResponse = try await run("GET", "api/session")
        return r.data
    }

    func createSession(title: String? = nil, directory: String? = nil) async throws -> OCSession {
        var body: [String: Any] = [:]
        if let title { body["title"] = title }
        if let directory {
            body["location"] = ["directory": directory]
        }
        let r: SessionResponse = try await run("POST", "api/session", body: try JSONSerialization.data(withJSONObject: body))
        return r.data
    }

    func deleteSession(_ id: String) async throws { try await runVoid("DELETE", "api/session/\(id)") }

    func messages(sessionID: String) async throws -> [OCMessage] {
        let r: MessageListResponse = try await run("GET", "api/session/\(sessionID)/message")
        return r.data.reversed() // API 返回最新在前，聊天需要时间正序
    }

    func prompt(sessionID: String, text: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["text": text])
        let _: PromptResponse = try await run("POST", "api/session/\(sessionID)/prompt", body: body)
    }

    func interrupt(sessionID: String) async throws {
        try await runVoid("POST", "api/session/\(sessionID)/interrupt")
    }

    func setModel(sessionID: String, model: OCModel) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["model": ["id": model.modelID ?? model.id, "providerID": model.providerID ?? ""]])
        try await runVoid("POST", "api/session/\(sessionID)/model", body: body)
    }

    func setAgent(sessionID: String, agentID: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["agentID": agentID])
        try await runVoid("POST", "api/session/\(sessionID)/agent", body: body)
    }

    func models(directory: String) async throws -> [OCModel] {
        let r: ModelListResponse = try await run("GET", "api/model", query: [URLQueryItem(name: "location[directory]", value: directory)])
        return r.data.filter { $0.isChat }
    }

    func agent(_ id: String) async throws -> OCAgent? {
        let r: AgentResponse = try await run("GET", "api/agent/\(id)")
        return r.data
    }

    // MARK: 权限

    // MARK: Form（question 工具）

    func forms() async throws -> [OCForm] {
        let r: FormListResponse = try await run("GET", "api/form")
        return r.data
    }

    /// 会话级表单列表：即使会话绑定到其它工作区，也能拿到该会话的 pending question。
    func forms(sessionID: String) async throws -> [OCForm] {
        let r: FormListResponse = try await run("GET", "api/session/\(sessionID)/form")
        return r.data
    }

    func replyForm(sessionID: String, formID: String, answer: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["answer": answer])
        try await runVoid("POST", "api/session/\(sessionID)/form/\(formID)/reply", body: body)
    }

    func cancelForm(sessionID: String, formID: String) async throws {
        try await runVoid("DELETE", "api/session/\(sessionID)/form/\(formID)")
    }

    // MARK: 上下文

    func context(sessionID: String) async throws -> [OCMessage] {
        struct ContextResponse: Codable { let data: [OCMessage] }
        let r: ContextResponse = try await run("GET", "api/session/\(sessionID)/context")
        return r.data.reversed()
    }

    // MARK: 工作区

    func location() async throws -> LocationInfo {
        try await run("GET", "api/location")
    }

    /// opencode 已知的项目/工作区目录。
    func projects() async throws -> [OCProject] {
        try await run("GET", "api/project")
    }

    func permissionRequests() async throws -> [PermissionRequest] {
        let r: PermissionListResponse = try await run("GET", "api/permission/request")
        return r.data
    }

    func replyPermission(sessionID: String, requestID: String, decision: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["decision": decision])
        try await runVoid("POST", "api/session/\(sessionID)/permission/\(requestID)/reply", body: body)
    }

    // MARK: 文件系统

    func listDir(path: String, location: String) async throws -> [FSItem] {
        var query = [URLQueryItem(name: "path", value: path)]
        // 不带 location 时，opencode 返回的是相对于它当前目录的路径（可能含 ..\）。
        if !location.isEmpty {
            query.append(URLQueryItem(name: "location[directory]", value: location))
        }
        let r: FSListResponse = try await run("GET", "api/fs/list", query: query)
        return r.data
    }

    func readFileData(absPath: String, location: String) async throws -> Data {
        // /api/fs/read/<路径>：路径整体放进 URL path。
        let encoded = absPath.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "/").union(.alphanumerics)) ?? absPath
        guard var comps = URLComponents(string: baseURL.absoluteString + "/api/fs/read/" + encoded) else {
            throw APIError.server(status: 0, message: "非法路径")
        }
        if !location.isEmpty {
            comps.queryItems = [URLQueryItem(name: "location[directory]", value: location)]
        }
        guard let url = comps.url else {
            throw APIError.server(status: 0, message: "非法路径")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 120
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
        return data
    }

    func readTextFile(absPath: String, location: String) async throws -> String {
        let data = try await readFileData(absPath: absPath, location: location)
        return String(data: data, encoding: .utf8) ?? "（非 UTF-8 文本文件，无法预览）"
    }

    /// 写入原始字节（文本、图片、任意文件相同）。
    /// opencode 的接口：POST /api/experimental/fs/write?path=<绝对或相对路径>
    func writeFile(absPath: String, data: Data, location: String) async throws {
        var comps = URLComponents(url: baseURL.appendingPathComponent("api/experimental/fs/write"), resolvingAgainstBaseURL: false)!
        var query = [URLQueryItem(name: "path", value: absPath)]
        if !location.isEmpty {
            query.append(URLQueryItem(name: "location[directory]", value: location))
        }
        comps.queryItems = query
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 180
        req.httpBody = data
        let (respData, resp) = try await session.data(for: req)
        try check(resp, respData)
    }

    // MARK: SSE 流地址（静态，主线程可直接调用）

    static func eventURL(host: String, port: Int, token: String) -> URL {
        let base = URL(string: "http://\(host):\(port)")!
        var comps = URLComponents(url: base.appendingPathComponent("api/event"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "token", value: token)]
        return comps.url!
    }
}

enum APIError: LocalizedError {
    case server(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .server(let s, let m): return "错误 \(s): \(m)"
        }
    }
}
