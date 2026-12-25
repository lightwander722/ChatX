import SwiftUI
import WebKit

// Keep one selection and scroll surface per conversation. The page receives only
// presentation data; provider settings and extracted attachment text stay native.
struct ChatTranscript: NSViewRepresentable {
    let conversation: Conversation
    let sending: Bool
    let onRetry: (ChatMessage) -> Void
    let onEdit: (ChatMessage) -> Void
    let onPreview: (CodePreview) -> Void

    static var page: URL? {
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Transcript") { return url }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: "Transcript")
        #else
        return nil
        #endif
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "transcript")
        let view = WKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        context.coordinator.load(view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.owner = self
        context.coordinator.sync(view)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "transcript")
        view.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var owner: ChatTranscript
        private var ready = false
        private var updating = false
        private var sentID: UUID?
        private var sentMessages = [ChatMessage]()
        private var sentBusy = false
        private var pageURL: URL?

        init(_ owner: ChatTranscript) { self.owner = owner }

        func load(_ view: WKWebView, page: URL? = ChatTranscript.page) {
            ready = false
            updating = false
            sentID = nil
            sentMessages = []
            pageURL = page
            guard let page else { return }
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load(webView, page: pageURL) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            sync(webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url,
               ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(action.request.url == pageURL && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }

        private func payload(_ message: ChatMessage) -> [String: Any] {
            var item: [String: Any] = [
                "id": message.id.uuidString, "role": message.role.rawValue, "text": message.text,
                "reasoning": message.reasoning ?? "",
                "images": message.images, "files": message.files?.map(\.name) ?? [],
                "sources": message.sources.map { ["title": $0.title, "url": $0.url] },
                "streaming": message.isStreaming, "created": message.createdAt.timeIntervalSince1970 * 1000
            ]
            if let searches = message.searches {
                item["searches"] = searches.map { search in
                    ["id": search.id, "provider": search.isExa ? "exa" : "model", "status": search.status.rawValue,
                     "action": search.action.rawValue, "queries": search.queries, "urls": search.urls] as [String: Any]
                }
            }
            if let metrics = message.metrics {
                var parts = [String]()
                if let input = metrics.inputTokens { parts.append("输入 \(input)") }
                let output = metrics.outputTokens ?? max(1, message.text.count / 4)
                let estimate = metrics.outputTokens == nil ? "约 " : ""
                parts.append("输出 \(estimate)\(output) tokens")
                parts.append(estimate + String(format: "%.1f tok/s", Double(output) / max(metrics.duration, 0.1)))
                parts.append(String(format: "%.1f 秒", metrics.duration))
                item["metrics"] = parts.joined(separator: " · ")
            }
            return item
        }

        func sync(_ view: WKWebView) {
            guard ready, !updating else { return }
            let conversation = owner.conversation
            let messages = conversation.messages
            let reset = sentID != conversation.id
            var start = 0
            if !reset {
                while start < min(sentMessages.count, messages.count), sentMessages[start] == messages[start] { start += 1 }
                if start == messages.count, start == sentMessages.count, sentBusy == owner.sending { return }
            }
            let args: [String: Any] = ["reset": reset, "start": start, "rows": messages.dropFirst(start).map(payload), "busy": owner.sending]
            sentID = conversation.id
            sentMessages = messages
            sentBusy = owner.sending
            updating = true
            view.callAsyncJavaScript("window.updateTranscript(reset, start, rows, busy)", arguments: args, in: nil, in: .page) { [weak self, weak view] result in
                guard let self, let view else { return }
                self.updating = false
                if case .failure(let error) = result {
                    NSLog("ChatX transcript update failed: %@", error.localizedDescription)
                    self.sentID = nil
                    return
                }
                self.sync(view)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: String],
                  let id = body["id"], let row = owner.conversation.messages.first(where: { $0.id.uuidString == id }) else { return }
            switch body["action"] {
            case "edit" where row.role == .user && !owner.sending: owner.onEdit(row)
            case "retry" where row.role == .assistant && !owner.sending: owner.onRetry(row)
            case "copy":
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(body["code"] ?? row.text, forType: .string)
            case "copyImage":
                guard let source = body["src"], source.count < 28_000_000,
                      let comma = source.firstIndex(of: ","),
                      source[..<comma].hasPrefix("data:image/"),
                      let data = Data(base64Encoded: String(source[source.index(after: comma)...])),
                      data.count < 20_000_000,
                      let image = NSImage(data: data) else { return }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.writeObjects([image])
            case "preview":
                guard let code = body["code"], let language = body["language"], ["html", "svg"].contains(language) else { return }
                owner.onPreview(CodePreview(source: code, isSVG: language == "svg"))
            default: break
            }
        }
    }
}

// Previews have a separate, ephemeral WebKit context with no native message bridge.
struct CodePreview: Identifiable, NSViewRepresentable {
    let id = UUID()
    let source: String
    let isSVG: Bool

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        let raw = isSVG && !source.lowercased().contains("<svg")
            ? "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 800 500'>\(source)</svg>" : source
        let content = raw.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        view.loadHTMLString("""
            <!doctype html><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src 'self' about:; img-src data: blob:; font-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
            <style>iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
            <iframe sandbox="allow-scripts" srcdoc="\(content)"></iframe>
            """, baseURL: nil)
        return view
    }
    func makeCoordinator() -> Navigation { Navigation() }
    final class Navigation: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
