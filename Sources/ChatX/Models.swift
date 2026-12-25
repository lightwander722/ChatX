import Foundation
import AppKit

enum APIStyle: String, Codable, CaseIterable, Identifiable {
    case openAI = "openai"
    case responses = "openai-response"
    case gemini = "gemini"
    var id: String { rawValue }
    var title: String {
        switch self { case .openAI: "Chat Completions"; case .responses: "Responses API"; case .gemini: "Gemini（OpenAI 兼容接口）" }
    }
}

struct ModelInfo: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var vision: Bool?
    var reasoning: Bool?
    var image: Bool?
    var webSearch: Bool?
    var displayName: String { name ?? id }

    static func merging(_ current: [ModelInfo], with incoming: [ModelInfo]) -> [ModelInfo] {
        var seen = Set<String>()
        return (incoming + current).filter { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0.id).inserted }
    }
}

struct Provider: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var type: String
    var apiKey: String
    var apiHost: String
    var models: [ModelInfo]
    var enabled: Bool
    var isSystem: Bool?

    var style: APIStyle { APIStyle(rawValue: type) ?? .openAI }
    var baseURL: URL? {
        guard let url = URL(string: apiHost.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host?.isEmpty == false, url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    enum CodingKeys: String, CodingKey { case id, name, type, apiKey, apiHost, models, enabled, isSystem }
    init(id: String = UUID().uuidString, name: String, type: String = "openai", apiKey: String = "", apiHost: String, models: [ModelInfo] = [], enabled: Bool = true, isSystem: Bool? = false) {
        self.id = id; self.name = name; self.type = type; self.apiKey = apiKey; self.apiHost = apiHost; self.models = models; self.enabled = enabled; self.isSystem = isSystem
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Provider"
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "openai"
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        apiHost = try c.decodeIfPresent(String.self, forKey: .apiHost) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        isSystem = try c.decodeIfPresent(Bool.self, forKey: .isSystem)
        models = try c.decodeIfPresent([ModelInfo].self, forKey: .models) ?? []
    }
}

struct Conversation: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var createdAt: Date = .now
    var updatedAt: Date = .now
    var pinned = false
    var temporary = false
    var messages: [ChatMessage] = []
}

struct ChatMessage: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var role: Role
    var text: String
    var reasoning: String? = nil
    var createdAt: Date = .now
    var images: [String] = []
    var files: [MessageFile]?
    var sources: [Source] = []
    // nil: search off or a legacy message; []: enabled, no call reported.
    var searches: [WebSearchCall]?
    var isStreaming = false
    var requestFailed: Bool? = nil
    var hasAttachments: Bool { !images.isEmpty || files?.isEmpty == false }
    var canResend: Bool { role == .user && (hasAttachments || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    var includeInRequest: Bool {
        role != .assistant || (!isStreaming && requestFailed != true && !text.isEmpty && !(requestFailed == nil && text.hasPrefix("请求失败：")))
    }
    var metrics: ResponseMetrics?
    enum Role: String, Codable { case user, assistant, system }

    mutating func interrupt(_ status: WebSearchCall.Status) {
        isStreaming = false
        guard var calls = searches else { return }
        for i in calls.indices where calls[i].status == .searching { calls[i].status = status }
        searches = calls
    }

    var requestText: String {
        (files ?? []).reduce(text) { result, file in
            result + (file.contents.map { "\n\n--- 附件：\(file.name) ---\n" + $0 } ?? "\n\n[附件：\(file.name)]")
        }
    }
}

struct MessageFile: Codable, Hashable {
    var name: String
    var contents: String?
}

struct ResponseMetrics: Codable, Hashable {
    var duration: TimeInterval
    var inputTokens: Int?
    var outputTokens: Int?
}

struct Source: Codable, Hashable, Identifiable {
    var title: String
    var url: String
    var id: String { url }
}

struct WebSearchCall: Codable, Hashable, Identifiable {
    enum Status: String, Codable { case searching, completed, failed, cancelled, incomplete }
    enum Action: String, Codable { case search, openPage, findInPage }
    var id: String
    var isExa = false
    var status: Status = .searching
    var action: Action = .search
    var queries: [String] = []
    var urls: [String] = []
}

enum SearchMode: String, Codable, CaseIterable, Identifiable {
    case off, model, exa
    var id: String { rawValue }
    var label: String { switch self { case .off: "搜索已关闭"; case .model: "内置搜索"; case .exa: "第三方搜索" } }
    var icon: String { switch self { case .off: "globe"; case .model: "sparkle.magnifyingglass"; case .exa: "magnifyingglass" } }
}

struct ExaSettings: Codable { var apiKey = "" }

struct PromptFragment: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var content: String
    var category = "常用"
}

struct ImageSettings: Codable {
    var providerID: String?
    var model = ""
    var size = "1024x1024"
}

struct ImageResult: Identifiable { var id = UUID(); var image: NSImage; var prompt: String }

extension URL {
    func appendingAPIPath(_ path: String) -> URL {
        let base = absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.hasSuffix("/v1"), suffix.hasPrefix("v1/") { return URL(string: base + "/" + suffix.dropFirst(3)) ?? self }
        return URL(string: base + "/" + suffix) ?? self
    }
}
