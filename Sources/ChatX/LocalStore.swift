import Foundation
import Combine

@MainActor
final class LocalStore: ObservableObject {
    @Published var providers: [Provider] = [] { didSet { if !loading { saveProviders(); reconcileSelection() } } }
    @Published var conversations: [Conversation] = [] { didSet { if !transientConversationUpdate { save("conversations.json", conversations.filter { !$0.temporary }) } } }
    @Published var fragments: [PromptFragment] = [] { didSet { save("prompts.json", fragments) } }
    @Published var exa = ExaSettings() { didSet { save("settings.json", exa) } }
    @Published var imageSettings = ImageSettings() { didSet { save("image-settings.json", imageSettings) } }
    @Published var selectedProviderID = "" { didSet { defaults.set(selectedProviderID, forKey: "selectedProviderID") } }
    @Published var selectedModelID = "" { didSet { defaults.set(selectedModelID, forKey: "selectedModelID") } }
    @Published var titleModelID = "" { didSet { defaults.set(titleModelID, forKey: "titleModelID") } }
    @Published var titleProviderID = "" { didSet { defaults.set(titleProviderID, forKey: "titleProviderID") } }
    @Published var reasoningEffort = "default" { didSet { defaults.set(reasoningEffort, forKey: "reasoningEffort") } }
    @Published var searchMode: SearchMode = .off { didSet { defaults.set(searchMode.rawValue, forKey: "searchMode") } }
    @Published var systemPrompt = "" { didSet { save("system-prompt.json", systemPrompt) } }
    @Published var sidebarVisible = true
    @Published var settingsTab: String? = nil

    private let directory: URL
    private var transientConversationUpdate = false
    @Published var storageError: String?
    func enabledProvider(_ id: String) -> Provider? { providers.first { $0.enabled && $0.id == id } }

    func setTemporary(_ temporary: Bool, for id: UUID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        var changed = conversations
        changed[i].temporary = temporary
        do {
            try persist("conversations.json", changed.filter { !$0.temporary })
            updateStreamingConversation { conversations = changed }
        } catch { storageError = "未能切换临时聊天：\(error.localizedDescription)" }
    }

    func clearHistory() {
        do {
            try persist("conversations.json", [Conversation]())
            updateStreamingConversation { conversations = [] }
        } catch { storageError = "无法清除记录：\(error.localizedDescription)" }
    }
    private var loading = true
    private var protectedFiles = Set<String>()
    private var importing = false
    private let defaults: UserDefaults

    init(directory customDirectory: URL? = nil, defaults: UserDefaults = .standard,
         providerConfig: String? = ProcessInfo.processInfo.environment["CHATX_PROVIDER_CONFIG"]) {
        self.defaults = defaults
        let root = customDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChatX", isDirectory: true)
        directory = root
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        } catch { storageError = "无法初始化数据目录：\(error.localizedDescription)" }
        providers = load("providers.json", default: [])
        var restored: [Conversation] = load("conversations.json", default: [])
        let needsCleanup = restored.contains { $0.messages.contains(where: { $0.isStreaming || $0.searches?.contains(where: { $0.status == .searching }) == true }) }
        // Earlier versions persisted these chats. Recover them as normal history until the user opts in again.
        let hasLegacyChats = restored.contains(where: { $0.temporary })
        if hasLegacyChats {
            for i in restored.indices { restored[i].temporary = false }
            storageError = [storageError, "旧版曾保存临时聊天，已作为普通记录保留。可在对话菜单中重新转为临时聊天或删除。"].compactMap { $0 }.joined(separator: "\n")
        }
        for i in restored.indices {
            for j in restored[i].messages.indices {
                if !restored[i].messages[j].isStreaming {
                    if restored[i].messages[j].searches?.contains(where: { $0.status == .searching }) == true {
                        restored[i].messages[j].interrupt(.incomplete)
                    }
                    continue
                }
                restored[i].messages[j].interrupt(.incomplete)
                restored[i].messages[j].requestFailed = true
                if restored[i].messages[j].text.isEmpty { restored[i].messages[j].text = "上次生成已中断，请重试。" }
            }
        }
        conversations = restored
        fragments = load("prompts.json", default: Self.defaultFragments)
        exa = load("settings.json", default: ExaSettings())
        imageSettings = load("image-settings.json", default: ImageSettings())
        selectedProviderID = defaults.string(forKey: "selectedProviderID") ?? ""
        selectedModelID = defaults.string(forKey: "selectedModelID") ?? ""
        titleModelID = defaults.string(forKey: "titleModelID") ?? ""
        titleProviderID = defaults.string(forKey: "titleProviderID") ?? ""
        let savedReasoningEffort = defaults.string(forKey: "reasoningEffort") ?? "default"
        reasoningEffort = savedReasoningEffort == "off" ? "default" : savedReasoningEffort
        searchMode = SearchMode(rawValue: defaults.string(forKey: "searchMode") ?? "off") ?? .off
        systemPrompt = load("system-prompt.json", default: "")
        loading = false
        if let config = providerConfig, providers.isEmpty, !protectedFiles.contains("providers.json") {
            do { try importProviders(from: URL(fileURLWithPath: config)) }
            catch { storageError = error.localizedDescription }
        }
        if !protectedFiles.contains("providers.json") { reconcileSelection() }
        if needsCleanup || hasLegacyChats {
            save("conversations.json", restored.filter { !$0.temporary })
        }
    }

    static let defaultFragments = [
        PromptFragment(name: "苏格拉底式追问", content: "请先提出关键问题，引导我自己推理。必要时再给出完整答案。", category: "学习"),
        PromptFragment(name: "严谨审查", content: "请审查下面的内容。优先指出可验证的问题、边界条件和潜在反例，并给出最小修正方案。", category: "工作"),
        PromptFragment(name: "模型能力评测", content: "请解决任务并说明关键判断：在一个只能称量两次的天平谜题中，如何从九枚外观相同的硬币中找出唯一一枚较重的硬币？", category: "评测"),
        PromptFragment(name: "简明回答", content: "请用简洁中文回答，先给结论，再列出必要步骤。", category: "常用")
    ]

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    private func load<T: Decodable>(_ name: String, default fallback: T) -> T {
        do {
            let data = try Data(contentsOf: file(name))
            return try JSONDecoder().decode(T.self, from: data)
        } catch CocoaError.fileReadNoSuchFile { return fallback }
        catch {
            protectedFiles.insert(name)
            let notice = "无法读取 \(name)，已停止写入该文件。请备份并修复原文件后重启。本次更改无法保存。"
            storageError = [storageError, notice].compactMap { $0 }.joined(separator: "\n")
            return fallback
        }
    }
    private func persist<T: Encodable>(_ name: String, _ value: T) throws {
        guard !protectedFiles.contains(name) else {
            throw StoreError("\(name) 读取失败，已保护原文件。请先备份并修复后重启。")
        }
        let data = try JSONEncoder().encode(value)
        let destination = file(name)
        let staging = file(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
        try data.write(to: staging, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        if rename(staging.path, destination.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
    private func save<T: Encodable>(_ name: String, _ value: T) {
        guard !loading else { return }
        do { try persist(name, value) }
        catch { storageError = "未能保存 \(name)：\(error.localizedDescription)" }
    }
    private func saveProviders() { if !importing { save("providers.json", providers) } }
    func apiKey(for provider: Provider) -> String { provider.apiKey }

    func reconcileSelection() {
        let provider = enabledProvider(selectedProviderID)
        if provider == nil && !selectedProviderID.isEmpty { selectedProviderID = "" }
        if provider?.models.contains(where: { $0.id == selectedModelID }) != true {
            let next = provider?.models.first?.id ?? ""
            if selectedModelID != next { selectedModelID = next }
        }
        if !titleProviderID.isEmpty && !providers.contains(where: { $0.enabled && $0.id == titleProviderID }) {
            titleProviderID = ""
            titleModelID = ""
        }
        if !titleModelID.isEmpty, let title = enabledProvider(titleProviderID.isEmpty ? selectedProviderID : titleProviderID),
           !title.models.contains(where: { $0.id == titleModelID }) { titleModelID = "" }
        if let id = imageSettings.providerID, !providers.contains(where: { $0.enabled && $0.id == id }) {
            imageSettings.providerID = nil
        }
    }

    struct StoreError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @discardableResult
    func importProviders(from url: URL) throws -> Int {
        struct Export: Decodable { let providers: [Provider] }
        let entries = try JSONDecoder().decode(Export.self, from: Data(contentsOf: url)).providers
        guard !entries.isEmpty else { throw StoreError("渠道列表为空，已保留原配置。") }
        var ids = Set<String>()
        for (index, p) in entries.enumerated() {
            let modelIDs = p.models.map(\.id)
            guard !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !p.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(p.id).inserted,
                  APIStyle(rawValue: p.type) != nil, p.baseURL != nil,
                  modelIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Set(modelIDs).count == modelIDs.count else {
                throw StoreError("第 \(index + 1) 个渠道的地址、类型、名称或 ID 无效或重复，已取消导入。")
            }
        }
        try persist("providers.json", entries)
        importing = true
        providers = entries
        importing = false
        let first = entries.first(where: { $0.enabled })
        selectedProviderID = first?.id ?? ""
        selectedModelID = first?.models.first?.id ?? ""
        return entries.count
    }
    func addProvider(_ provider: Provider) {
        providers.append(provider)
        if selectedProviderID.isEmpty && provider.enabled { selectedProviderID = provider.id; selectedModelID = provider.models.first?.id ?? "" }
    }
    func setAPIKey(_ value: String, for providerID: String) {
        if let index = providers.firstIndex(where: { $0.id == providerID }) { providers[index].apiKey = value }
    }
    func removeProvider(id: String) {
        providers.removeAll { $0.id == id }
    }
    func updateStreamingConversation(_ update: () -> Void) { transientConversationUpdate = true; update(); transientConversationUpdate = false }
}
