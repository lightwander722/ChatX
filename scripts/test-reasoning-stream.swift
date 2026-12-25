import AppKit
import Foundation
import WebKit

@main struct ReasoningStreamCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); print("PASS: live provider reasoning reached the transcript UI"); exit(0) }
            catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        guard CommandLine.arguments.count > 1 else { fatalError("Pass the built Transcript/index.html path") }
        let page = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        var conversation = Conversation(title: "Reasoning E2E", messages: [
            ChatMessage(role: .user, text: "请认真思考后回答：37 × 48 等于多少？只给最终答案。"),
            ChatMessage(role: .assistant, text: "", isStreaming: true)
        ])
        let initial = ChatTranscript(conversation: conversation, sending: true, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
        let bridge = initial.makeCoordinator()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "transcript")
        let frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let view = WKWebView(frame: frame, configuration: config)
        view.navigationDelegate = bridge
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = view
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        bridge.load(view, page: page)

        func wait(_ js: String) async throws {
            let until = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < until {
                if (try? await view.evaluateJavaScript("Boolean(\(js))")) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            let debug = (try? await view.evaluateJavaScript("JSON.stringify({rows:document.querySelectorAll('article').length, reasoning:document.querySelectorAll('.reasoning').length, visible:document.querySelector('.reasoning-body')?.textContent.trim().length || 0, busy:document.querySelector('.status')?.textContent || ''})")) as? String ?? "unavailable"
            throw NSError(domain: "Transcript timed out: \(js); state=\(debug)", code: 1)
        }
        try await wait("typeof window.updateTranscript === 'function'")

        guard let host = ProcessInfo.processInfo.environment["CHATX_TEST_API_HOST"],
              let key = ProcessInfo.processInfo.environment["CHATX_TEST_API_KEY"],
              let model = ProcessInfo.processInfo.environment["CHATX_TEST_MODEL"],
              !host.isEmpty, !key.isEmpty, !model.isEmpty else {
            throw NSError(domain: "ReasoningStreamCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Set CHATX_TEST_API_HOST, CHATX_TEST_API_KEY and CHATX_TEST_MODEL to run this live test"])
        }
        let provider = Provider(name: "test", type: ProcessInfo.processInfo.environment["CHATX_TEST_API_STYLE"] ?? "openai-response", apiHost: host)
        var streamedReasoning = false
        print("Sending short reasoning-stream prompt to configured model…")
        let result = try await AIClient.complete(
            provider: provider,
            key: key,
            model: model,
            history: [conversation.messages[0]],
            mode: .off,
            exaKey: "",
            reasoningEffort: "high"
        ) { update in
            streamedReasoning = streamedReasoning || !update.reasoning.isEmpty
            conversation.messages[1].text = update.text
            conversation.messages[1].reasoning = update.reasoning
            bridge.owner = ChatTranscript(conversation: conversation, sending: true, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
            bridge.sync(view)
            if !update.reasoning.isEmpty {
                print("Live reasoning delta received (\(update.reasoning.count) accumulated characters)")
            }
        }
        conversation.messages[1].text = result.text
        conversation.messages[1].reasoning = result.reasoning
        bridge.owner = ChatTranscript(conversation: conversation, sending: true, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
        bridge.sync(view)
        try await wait("document.querySelector('.reasoning[open] .reasoning-body')?.textContent.trim().length > 0")
        let liveShown = try await view.evaluateJavaScript("!!document.querySelector('.reasoning[open] .reasoning-body')?.textContent.trim().length && !!document.querySelector('.status')") as? Bool ?? false
        guard streamedReasoning, !result.reasoning.isEmpty, liveShown else {
            throw NSError(domain: "ReasoningStreamCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Provider reasoning did not appear in the expanded live transcript"])
        }
        conversation.messages[1].text = result.text
        conversation.messages[1].isStreaming = false
        bridge.owner = ChatTranscript(conversation: conversation, sending: false, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
        bridge.sync(view)
        try await wait("document.querySelector('.reasoning-preview') && document.querySelector('.assistant .prose').textContent.trim().length > 0")
        let shown = try await view.evaluateJavaScript("document.querySelector('.reasoning-preview').textContent.trim().length > 0 && document.querySelector('.assistant .prose').textContent.includes('1776')") as? Bool ?? false
        guard shown else { throw NSError(domain: "Final transcript content missing", code: 2) }
        print("Verified: provider streamed reasoning; expanded transcript showed it live; completed transcript retained a collapsed reasoning summary and the final answer.")
    }
}
