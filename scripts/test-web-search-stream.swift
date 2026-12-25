import AppKit
import Foundation

@main struct WebSearchStreamCheck {
    static func main() async {
        do {
            try await run()
            print("PASS: built-in and Exa search events reached the Swift stream")
        } catch {
            fputs("FAIL: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func run() async throws {
        guard let host = ProcessInfo.processInfo.environment["CHATX_TEST_API_HOST"],
              let key = ProcessInfo.processInfo.environment["CHATX_TEST_API_KEY"],
              let model = ProcessInfo.processInfo.environment["CHATX_TEST_MODEL"],
              !host.isEmpty, !key.isEmpty, !model.isEmpty else {
            throw NSError(domain: "SearchStreamCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Set CHATX_TEST_API_HOST, CHATX_TEST_API_KEY and CHATX_TEST_MODEL to run this live test"])
        }
        let provider = Provider(name: "test", type: ProcessInfo.processInfo.environment["CHATX_TEST_API_STYLE"] ?? "openai-response", apiHost: host)
        let history = [ChatMessage(role: .user, text: "请用 web_search 搜索 Swift 6.0 的发布日期，只给出日期和一个来源 URL。")]

        var builtInStates = Set<WebSearchCall.Status>()
        let builtIn = try await AIClient.complete(provider: provider, key: key, model: model, history: history, mode: .model, exaKey: "") { update in
            for search in update.searches ?? [] { builtInStates.insert(search.status) }
        }
        guard builtInStates.contains(.searching), builtInStates.contains(.completed), !builtIn.sources.isEmpty else {
            throw NSError(domain: "SearchStreamCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: "Built-in web_search failed on \(host): states=\(builtInStates.map(\.rawValue).sorted()), sources=\(builtIn.sources.count)"])
        }

        guard let exaKey = ProcessInfo.processInfo.environment["CHATX_EXA_API_KEY"], !exaKey.isEmpty else {
            throw NSError(domain: "SearchStreamCheck", code: 3, userInfo: [NSLocalizedDescriptionKey: "Set CHATX_EXA_API_KEY to run the Exa portion of this test"])
        }
        var exaStates = Set<WebSearchCall.Status>()
        let exa = try await AIClient.complete(provider: provider, key: key, model: model, history: history, mode: .exa, exaKey: exaKey) { update in
            for search in update.searches ?? [] { exaStates.insert(search.status) }
        }
        guard exaStates.contains(.searching), exaStates.contains(.completed), !exa.sources.isEmpty else {
            throw NSError(domain: "SearchStreamCheck", code: 4, userInfo: [NSLocalizedDescriptionKey: "Exa search failed: states=\(exaStates.map(\.rawValue).sorted()), sources=\(exa.sources.count)"])
        }
    }
}
