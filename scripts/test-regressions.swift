import Foundation

@main struct RegressionChecks {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }
    static func expect(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message) }
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        let suite = "ChatX.Tests." + UUID().uuidString
        let root = fm.temporaryDirectory.appendingPathComponent(suite)
        let preferences = UserDefaults(suiteName: suite)!
        defer {
            try? fm.removeItem(at: root)
            preferences.removePersistentDomain(forName: suite)
        }
        func openStore() -> LocalStore {
            LocalStore(directory: root, defaults: preferences, providerConfig: nil)
        }
        let store = openStore()
        try expect(store.storageError == nil, "first run failed")
        let file = root.appendingPathComponent("providers.json")
        let disk = root.appendingPathComponent("conversations.json")
        let input = root.appendingPathComponent("import.json")
        let provider = Provider(name: "test", apiKey: "synthetic", apiHost: "https://example.invalid/v1", models: [ModelInfo(id: "manual")])
        store.addProvider(provider)
        store.exa.apiKey = "example"
        let original = try Data(contentsOf: file)
        try expect(openStore().providers == [provider] && openStore().exa.apiKey == "example", "key round trip")
        for json in ["{", #"{"providers":[]}"#, #"{"providers":[{}]}"#,
                     #"{"providers":[{"apiHost":"https://example.invalid"},{"name":false}]}"#,
                     #"{"providers":[{"apiHost":"https://example.invalid","models":[{}]}]}"#,
                     #"{"providers":[{"apiHost":"https://example.invalid","id":"x"},{"apiHost":"https://example.invalid","id":"x"}]}"#] {
            try Data(json.utf8).write(to: input)
            let count = try? store.importProviders(from: input)
            try expect(count == nil && store.providers == [provider], "invalid import was accepted")
            try expect(try Data(contentsOf: file) == original, "invalid import changed disk")
        }
        let valid = #"{"providers":[{"name":"new","apiHost":"https://example.invalid","models":[{"id":"m"}]}]}"#
        try Data(valid.utf8).write(to: input)
        try expect(try store.importProviders(from: input) == 1, "valid import failed")
        let id = store.providers[0].id
        try expect(openStore().providers.first?.id == id && store.selectedModelID == "m", "import did not persist")
        store.titleProviderID = id
        store.imageSettings.providerID = id
        store.providers[0].enabled = false
        try expect(store.enabledProvider(id) == nil && store.selectedProviderID.isEmpty && store.titleProviderID.isEmpty && store.imageSettings.providerID == nil, "disabled channel selected")
        try expect(ModelInfo.merging(provider.models, with: [ModelInfo(id: "m"), ModelInfo(id: "m")]).map(\.id) == ["m", "manual"], "model merge")
        let regular = Conversation(title: "regular")
        let temp = Conversation(title: "private", temporary: true)
        store.conversations = [regular, temp]
        try expect(openStore().conversations.map(\.id) == [regular.id], "temporary chat persisted")
        store.setTemporary(true, for: regular.id)
        try expect(openStore().conversations.isEmpty, "conversion did not remove history")
        store.setTemporary(false, for: regular.id)
        try expect(openStore().conversations.first?.id == regular.id, "restore did not persist")
        let interrupted = ChatMessage(role: .assistant, text: "", searches: [WebSearchCall(id: "1"), WebSearchCall(id: "2")], isStreaming: true)
        store.conversations[0].messages = [interrupted]
        let resumed = openStore().conversations[0].messages[0]
        try expect(!resumed.isStreaming && !resumed.includeInRequest && resumed.searches?.map(\.status) == [.incomplete, .incomplete], "interrupted stream recovery")
        try expect(ChatMessage(role: .user, text: "", images: ["image"]).canResend, "image retry")
        try expect(ChatMessage(role: .user, text: "", files: [MessageFile(name: "a", contents: "b")]).canResend, "file retry")
        try expect(!ChatMessage(role: .assistant, text: "partial", requestFailed: true).includeInRequest, "failed message in context")
        try expect(!ChatMessage(role: .assistant, text: "请求失败：mock").includeInRequest, "legacy failure in context")
        try JSONEncoder().encode([temp]).write(to: disk)
        let migrated = openStore()
        try expect(migrated.conversations.first?.id == temp.id && migrated.storageError != nil, "legacy history was lost")
        migrated.clearHistory()
        try expect(openStore().conversations.isEmpty, "clear failed")
        let bad = Data("[{\"name\":false}]".utf8)
        try bad.write(to: file)
        try bad.write(to: disk)
        let damaged = LocalStore(directory: root, defaults: preferences, providerConfig: input.path)
        try expect(damaged.storageError != nil, "silent decode failure")
        damaged.addProvider(provider)
        damaged.conversations.append(regular)
        damaged.clearHistory()
        try expect(try Data(contentsOf: disk) == bad, "overwrote damaged history")
        try expect(try Data(contentsOf: file) == bad, "overwrote damaged providers")
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        let before = store.providers
        let failed = try? store.importProviders(from: input)
        try expect(failed == nil && store.providers == before, "write failure changed providers")
        print("PASS: storage recovery, import, selections, temporary history, retry and context")

        guard CommandLine.arguments.count == 2, let port = UInt16(CommandLine.arguments[1]) else { throw Failure("missing mock port") }
        let host = "http://127.0.0.1:\(port)/v1"
        for name in ["ok", "final", "chat", "searches", "failed", "incomplete", "empty", "partial", "cut", "malformed", "chaterror", "exaDecision", "eventError", "limited", "disabled"] {
            let style = ["chat", "chaterror", "limited"].contains(name) ? "openai" : "openai-response"
            let p = Provider(name: name, type: style, apiHost: host, enabled: name != "disabled")
            let mode: SearchMode = name == "exaDecision" ? .exa : (name == "searches" ? .model : .off)
            let success = ["ok", "final", "chat", "searches"].contains(name)
            do {
                let result = try await AIClient.complete(provider: p, key: "dummy", model: name, history: [ChatMessage(role: .user, text: "test")], mode: mode, exaKey: "dummy") { _ in }
                try expect(success && result.text == "OK", "unexpected result: \(name)")
                if name == "searches" { try expect(result.searches?.map(\.status) == [.incomplete, .incomplete], "unfinished searches") }
            } catch let error as AIClientError {
                try expect(!success, "\(name): \(error.localizedDescription)")
                if ["failed", "partial", "exaDecision", "eventError", "chaterror"].contains(name) {
                    try expect(error.localizedDescription.contains("mock"), "missing provider error: \(name)")
                }
            }
        }
        print("PASS: responses, chat completions, search, errors, truncation and cancellation guards")
    }
}
