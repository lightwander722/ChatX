import SwiftUI
import WebKit

// Standalone, with synthetic messages and no LocalStore or network client.
@main struct TranscriptSmoke {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); print("Transcript checks passed"); exit(0) }
            catch { print("Transcript check failed:", error as NSError, (error as NSError).userInfo); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let page = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        let question = ChatMessage(role: .user, text: #"用 $x_i$ 解释一下均值和方差，给个例子。"#, files: [MessageFile(name: "样本.csv", contents: "attachment-only-text")])
        let sample = #"""
        ## 均值与方差
        把每次观测记作 $x_i$，先算**“中心”**位置，再看各点离中心有多远。
        \[
        \bar{x}=\frac{1}{n}\sum_{i=1}^{n} x_i,\qquad
        \sigma^2=\frac{1}{n}\sum_{i=1}^{n}(x_i-\bar{x})^2
        \]
        例如，取三个数 \(2,4,6\)：

        | 指标 | 计算 | 结果 |
        |:---|:---|---:|
        | 均值 | $(2+4+6)/3$ | 4 |
        | 方差 | $(4+0+4)/3$ | $8/3$ |

        ```swift
        let mean = values.reduce(0, +) / Double(values.count)
        ```

        > 方差越小，数据越集中。
        """#
        var answer = ChatMessage(role: .assistant, text: sample, sources: [Source(title: "参考", url: "https://example.org"), Source(title: "重复", url: "https://example.org")], metrics: ResponseMetrics(duration: 1.2, inputTokens: 29, outputTokens: 115))
        var conversation = Conversation(title: "测试", messages: [question, answer])
        var edited = false, retried = false, preview = false
        let owner = ChatTranscript(conversation: conversation, sending: false, onRetry: { _ in retried = true }, onEdit: { _ in edited = true }, onPreview: { _ in preview = true })
        let bridge = owner.makeCoordinator()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "transcript")
        let frame = NSRect(x: 0, y: 0, width: 800, height: 770)
        let view = WKWebView(frame: frame, configuration: config)
        view.navigationDelegate = bridge
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = view
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        bridge.load(view, page: page)
        func wait(_ condition: String) async throws {
            let until = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < until {
                if (try? await view.evaluateJavaScript("Boolean(\(condition))")) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(80))
            }
            let debug = try? await view.evaluateJavaScript("String(typeof updateTranscript) + document.body.innerText.slice(0, 500)")
            throw NSError(domain: "Timeout: \(condition). Page: \(debug ?? "unavailable")", code: 1)
        }
        func check(_ condition: String) async throws {
            guard try await view.evaluateJavaScript("Boolean((\(condition)))") as? Bool == true else {
                throw NSError(domain: "Failed: " + condition, code: 2)
            }
        }
        func snapshot(_ file: String) async throws {
            let image = try await view.takeSnapshot(configuration: nil)
            let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            try data.write(to: URL(fileURLWithPath: file))
        }
        func update(_ messages: [ChatMessage]) {
            conversation.messages = messages
            bridge.owner = ChatTranscript(conversation: conversation, sending: messages.last?.isStreaming == true, onRetry: owner.onRetry, onEdit: owner.onEdit, onPreview: owner.onPreview)
            bridge.sync(view)
        }
        try await wait("document.querySelector('footer .metrics') && document.fonts.status === 'loaded'")
        try await check("document.querySelectorAll('.katex').length === 7 && document.querySelectorAll('.katex-display').length === 1")
        try await check("Array.from(document.fonts).some(f => f.family.includes('KaTeX') && f.status === 'loaded')")
        try await check("document.querySelector('strong') && document.querySelector('pre .hljs-keyword') && document.querySelectorAll('td').length === 6")
        try await check("document.querySelectorAll('.sources a').length === 1 && !document.body.textContent.includes('attachment-only-text')")
        try await check("document.documentElement.scrollWidth <= innerWidth")
        try await snapshot(CommandLine.arguments[2])
        _ = try await view.evaluateJavaScript("document.querySelectorAll('.mutate').forEach(b=>b.click()); true")
        try await check("document.querySelector('.user footer button:nth-last-child(2)').click(), document.querySelector('.user .plain').textContent.includes('$x_i$')")
        guard edited && retried else { throw NSError(domain: "Native message actions", code: 3) }
        answer.isStreaming = true
        answer.text = "段落 **A**\n\n\\[\nx_"
        update([question, answer])
        try await wait("document.querySelector('.status')")
        try await check("document.querySelector('.pending-math') && !document.querySelector('.assistant').textContent.includes('x_')")
        _ = try await view.evaluateJavaScript("window.firstBlock = document.querySelector('.assistant .block'); true")
        answer.text += "i^2\n\\]\n\n```js\nconst x = '$abc$'"
        update([question, answer])
        try await wait("document.querySelector('.assistant .katex-display') && document.querySelector('pre')")
        try await check("firstBlock === document.querySelector('.assistant .block') && document.querySelector('pre').textContent.includes('$abc$')")
        answer.isStreaming = false
        answer.text += #"""

        ```
        $$E=mc^2$$

        - 外层
          - 子项

        $5 到 $10 | 原文 | `$x$` \$19
        <img src="https://example.org/unwanted.png">

        ```html
        <b>示例</b>
        ```

        ```mermaid
        flowchart LR
          A[输入] --> B[分支一]
          A --> C[分支二]
        ```
        """#
        update([question, answer])
        try await wait("document.querySelector('.diagram')?.naturalWidth > 0")
        try await check("document.querySelector('li li') && document.querySelectorAll('.assistant .katex').length === 2 && !document.querySelector('table')")
        try await check("!document.querySelector('img[src^=http]') && document.body.textContent.includes('$5 到 $10') && document.querySelector('.user .plain')")
        _ = try await view.evaluateJavaScript("Array.from(document.querySelectorAll('header button')).find(b=>b.textContent==='预览').click(); true")
        guard preview else { throw NSError(domain: "Preview action", code: 4) }
        conversation = Conversation(title: "另一对话")
        update((1...45).map { ChatMessage(role: .user, text: "测试 \($0)") })
        try await wait("document.querySelectorAll('article').length === 40")
        _ = try await view.evaluateJavaScript("document.querySelector('#earlier').click(); true")
        try await check("document.querySelectorAll('article').length === 45 && !document.querySelector('.assistant')")
        let long = ChatMessage(role: .user, text: String(repeating: "这是需要折叠的内容。\n", count: 18))
        var stream = ChatMessage(role: .assistant, text: String(repeating: "这是正文。\n\n", count: 50), isStreaming: true)
        conversation = Conversation(title: "长对话")
        update([long, stream])
        try await wait("document.querySelector('.user.long') && scrollY > 0 && !document.querySelector('#follow').hidden")
        _ = try await view.evaluateJavaScript("document.querySelector('#follow').click(); window.previousY = scrollY; true")
        stream.text += String(repeating: "追加段落。\n\n", count: 15)
        update([long, stream])
        try await wait("document.body.textContent.includes('追加段落')")
        try await check("scrollY === previousY && !atBottom()")
        _ = try await view.evaluateJavaScript("document.querySelector('#follow').click(); true")
        try await wait("atBottom()")
        _ = try await view.evaluateJavaScript("document.querySelector('.expand').click(); true")
        try await check("document.querySelector('.expanded .prose').clientHeight > 300")
        stream.isStreaming = false
        stream.text = #"$\notAFormula{bad}$ 继续。"#
        update([long, stream])
        try await wait("document.querySelector('.formula-error') && !document.querySelector('.status')")
        try await check("document.querySelector('.assistant').textContent.includes('继续。')")
        let encoded = try JSONEncoder().encode(question)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: encoded)
        guard decoded.requestText.contains("attachment-only-text"), !decoded.text.contains("attachment-only-text") else {
            throw NSError(domain: "Attachment round trip", code: 5)
        }
    }
}
