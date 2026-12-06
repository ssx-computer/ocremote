import Foundation

// MARK: - 数据模型（与 opencode v2.4.3 实测 API 对齐）

struct OcInfo: Codable {
    let version: String?
    let pid: Int?
    let hostname: String?
    let urls: [String]?
}

struct SessionListResponse: Codable {
    let data: [OCSession]
}

struct SessionResponse: Codable {
    let data: OCSession
}

struct OCSession: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let title: String?
    let agent: String?
    let model: ModelRef?
    let cost: Double?
    struct TimeInfo: Codable, Hashable {
        let created: Double?
        let updated: Double?
        let busy: Double?
        let idle: Double?
    }
    let time: TimeInfo?
    let outcome: String?
    struct LocationInfo: Codable, Hashable {
        let directory: String?
    }
    let location: LocationInfo?

    var isBusy: Bool {
        guard let busy = time?.busy, let idle = time?.idle else { return false }
        return busy > idle
    }

    var updatedDate: Date? {
        time?.updated.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    static func == (l: OCSession, r: OCSession) -> Bool { l.id == r.id && l.updatedDate == r.updatedDate }
}

struct ModelRef: Codable, Equatable, Hashable {
    let id: String?
    let providerID: String?
    let variant: String?
}

struct ModelListResponse: Codable {
    let data: [OCModel]
}

struct OCModel: Codable, Identifiable, Equatable {
    var id: String { modelID ?? "" }
    let modelID: String?
    let providerID: String?
    let name: String?
    let type: String?
    struct Capabilities: Codable, Equatable {
        let tools: Bool?
    }
    let capabilities: Capabilities?

    var isChat: Bool { type == "chat" }
    var displayName: String {
        let provider = providerID ?? ""
        return name ?? modelID ?? id
    }
}

struct AgentResponse: Codable {
    let data: OCAgent?
}

struct AgentListResponse: Codable {
    let data: [OCAgent]
}

struct OCAgent: Codable, Identifiable, Equatable {
    let id: String
    let name: String?
    let description: String?
    let mode: String?
}

struct MessageListResponse: Codable {
    let data: [OCMessage]
}

struct PromptResponse: Codable {
    let data: OCMessage?
}

struct OCMessage: Codable, Identifiable, Equatable {
    let id: String
    let type: String // user | assistant | idle | system | ...
    let text: String?        // user 消息
    let content: [ContentPart]? // assistant 消息
    let agent: String?
    let model: ModelRef?
    struct TimeInfo: Codable, Equatable {
        let created: Double?
    }
    let time: TimeInfo?
    let error: StructuredError?
    let outcome: String?
}

struct ContentPart: Codable, Equatable {
    let type: String // text | tool | reasoning
    let text: String?
    let id: String?
    let name: String?
    struct ToolState: Codable, Equatable {
        let status: String?
        let input: AnyCodable?
        let output: AnyCodable?
        let title: String?
        let metadata: AnyCodable?
    }
    let state: ToolState?
}

struct StructuredError: Codable, Equatable {
    let type: String?
    let message: String?
}

struct FSListResponse: Codable {
    let data: [FSItem]
}

struct FSItem: Codable, Identifiable, Equatable {
    let path: String
    let type: String // file | directory（旧版本可能返回 dir）
    var id: String { path }
    var isDir: Bool { type == "directory" || type == "dir" }
}

struct PermissionListResponse: Codable {
    let data: [PermissionRequest]
}

struct PermissionRequest: Codable, Identifiable {
    let id: String
    let sessionID: String
    let action: String
    let resources: [String]
    let message: String?
}

// MARK: - Form（question 工具 / 交互式表单）

struct FormListResponse: Codable {
    let data: [OCForm]
}

struct FormDetailResponse: Codable {
    let data: OCForm
}

struct OCForm: Codable, Identifiable {
    let id: String
    let sessionID: String
    let title: String
    struct Metadata: Codable {
        let kind: String?
    }
    let metadata: Metadata?
    let fields: [FormField]
}

/// 宽松解析表单字段（string/number/integer/boolean/multiselect/external）
struct FormField: Codable, Identifiable {
    let key: String
    let type: String
    let title: String?
    let description: String?
    let required: Bool?
    let options: [FormOption]?
    let custom: Bool?
    let placeholder: String?
    let `default`: AnyCodable?

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, type, title, description, required, options, custom, placeholder
        case `default`
    }
}

struct FormOption: Codable, Identifiable {
    let value: String
    let label: String
    let description: String?
    var id: String { value }
}

// MARK: - Location / Project（opencode 工作区）

struct LocationInfo: Codable {
    let directory: String
    struct Project: Codable {
        let id: String
        let directory: String?
        let canonical: String?
    }
    let project: Project?
}

struct OCProject: Codable, Identifiable, Equatable {
    let id: String
    let canonical: String

    var name: String {
        let trimmed = canonical.replacingOccurrences(of: "\\", with: "/")
        let last = trimmed.components(separatedBy: "/").filter { !$0.isEmpty }.last
        return last ?? canonical
    }
}

// MARK: - 桥接服务器模型

struct DiscoveredServer: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let host: String
    let port: Int
}

struct BridgeManifest: Codable {
    let name: String?
    let version: String?
    let brand: String?
}

struct PairResponse: Codable {
    let token: String
    let name: String?
    let version: String?
    let directory: String?
}

struct WhoamiResponse: Codable {
    let ok: Bool
    let opencode: String?
    let bridge: String?
    let directory: String?
}

// MARK: - SSE 事件

struct SSEEvent: Codable {
    let id: String?
    let created: Double?
    let type: String
    struct EventData: Codable {
        let sessionID: String?
        let assistantMessageID: String?
        let delta: String?
        let inboxID: String?
        let error: StructuredError?
        let id: String?
        let name: String?
        let input: AnyCodable?
        let output: AnyCodable?
        let title: String?
        let state: AnyCodable?
        let form: OCForm?
    }
    let data: EventData?
}

// MARK: - AnyCodable（宽松 JSON 值）

struct AnyCodable: Codable, Equatable {
    let value: Any

    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(Bool.self) { value = v }
        else if let v = try? container.decode(Int.self) { value = v }
        else if let v = try? container.decode(Double.self) { value = v }
        else if let v = try? container.decode(String.self) { value = v }
        else if let v = try? container.decode([AnyCodable].self) { value = v.map(\.value) }
        else if let v = try? container.decode([String: AnyCodable].self) { value = v.mapValues(\.value) }
        else if container.decodeNil() { value = NSNull() }
        else { value = "" }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let v = value as? Bool { try container.encode(v) }
        else if let v = value as? Int { try container.encode(v) }
        else if let v = value as? Double { try container.encode(v) }
        else if let v = value as? String { try container.encode(v) }
        else if let v = value as? [Any] { try container.encode(v.map(AnyCodable.init)) }
        else if let v = value as? [String: Any] { try container.encode(v.mapValues(AnyCodable.init)) }
    }

    static func == (l: AnyCodable, r: AnyCodable) -> Bool {
        String(describing: l.value) == String(describing: r.value)
    }

    var description: String {
        prettyJSON(value)
    }
}

func prettyJSON(_ any: Any) -> String {
    if let data = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .sortedKeys]),
       let s = String(data: data, encoding: .utf8) {
        return s
    }
    return String(describing: any)
}
