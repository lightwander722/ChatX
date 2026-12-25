import AppKit
import Foundation
import WebKit

@main struct WebSearchTranscriptCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); print("PASS: web search activity rendered") ; exit(0) }
            catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        guard CommandLine.arguments.count > 1 else { fatalError("Pass the built Transcript/index.html path") }
        let page = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        var answer = ChatMessage(role: .assistant, text: "正在查找",
            searches: [
                WebSearchCall(id: "model-1", status: .searching, queries: ["Swift 6.0 发布日期"]),
                WebSearchCall(id: "exa-1", isExa: true, status: .completed, queries: ["Swift 6.0 发布日期"], urls: ["https://swift.org/blog/swift-6-released/"])
            ], isStreaming: true)
        var conversation = Conversation(title: "搜索测试", messages: [
            ChatMessage(role: .user, text: "Swift 6.0 什么时候发布？"), answer
        ])
        let owner = ChatTranscript(conversation: conversation, sending: true, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
        let bridge = owner.makeCoordinator()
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
            let deadline = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < deadline {
                if (try? await view.evaluateJavaScript("Boolean(\(js))")) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw NSError(domain: "Transcript timed out: \(js)", code: 1)
        }

        try await wait("typeof window.updateTranscript === 'function'")
        bridge.sync(view)
        try await wait("document.querySelector('.search-activity')")
        let initial = try await view.evaluateJavaScript("({text:document.querySelector('.search-activity').textContent, links:document.querySelectorAll('.search-result').length})") as? [String: Any]
        guard (initial?["text"] as? String)?.contains("正在联网检索") == true,
              initial?["links"] as? Int == 1 else {
            throw NSError(domain: "Search activity initial state missing", code: 2)
        }

        answer.text = "Swift 6.0 于 2024 年 9 月 17 日发布。"
        answer.isStreaming = false
        answer.searches = [WebSearchCall(id: "model-1", status: .completed, queries: ["Swift 6.0 发布日期"], urls: ["https://www.swift.org/blog/swift-6-released/"]),
                           WebSearchCall(id: "exa-1", isExa: true, status: .completed, queries: ["Swift 6.0 发布日期"], urls: ["https://swift.org/blog/swift-6-released/"])]
        conversation.messages[1] = answer
        bridge.owner = ChatTranscript(conversation: conversation, sending: false, onRetry: { _ in }, onEdit: { _ in }, onPreview: { _ in })
        bridge.sync(view)
        try await wait("document.querySelector('.search-activity').textContent.includes('已联网检索 2 次')")
        let final = try await view.evaluateJavaScript("({text:document.querySelector('.search-activity').textContent, links:document.querySelectorAll('.search-result').length, query:document.querySelector('.search-query').textContent})") as? [String: Any]
        guard (final?["text"] as? String)?.contains("已联网检索 2 次") == true,
              final?["links"] as? Int == 2,
              (final?["query"] as? String)?.contains("Swift 6.0 发布日期") == true else {
            throw NSError(domain: "Search activity completed state missing", code: 3)
        }
    }
}
