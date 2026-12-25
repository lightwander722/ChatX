import Foundation
import AppKit

enum AIClientError: LocalizedError {
    case badURL, http(Int, String), empty, unsupported(String)
    var errorDescription: String? {
        switch self { case .badURL: "API 地址无效"; case .http(let code, let body): "HTTP \(code)：\(body)"; case .empty: "接口返回为空"; case .unsupported(let text): text }
    }
}

struct CompletionResult { var text: String; var reasoning: String = ""; var sources: [Source]; var searches: [WebSearchCall]?; var inputTokens: Int?; var outputTokens: Int? }
private struct StreamResult { var text: String; var reasoning: String; var sources: [Source]; var searches: [WebSearchCall]; var inputTokens: Int?; var outputTokens: Int?; var requestedQuery: String? = nil }
struct StreamUpdate { var text: String; var reasoning: String; var searches: [WebSearchCall]? = nil }

enum AIClient {
    static func models(provider: Provider, key: String) async throws -> [ModelInfo] {
        guard provider.enabled else { throw AIClientError.unsupported("渠道已停用") }
        guard let base = provider.baseURL else { throw AIClientError.badURL }
        let suffix = "v1/models"
        var req = URLRequest(url: base.appendingAPIPath(suffix)); req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); req.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: req)
        try check(response, data)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let entries = json?["data"] as? [[String: Any]] ?? json?["models"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let id = entry["id"] as? String ?? entry["name"] as? String else { return nil }
            return ModelInfo(id: id, name: entry["name"] as? String,
                             vision: entry["vision"] as? Bool,
                             reasoning: entry["reasoning"] as? Bool,
                             image: entry["image"] as? Bool,
                             webSearch: entry["webSearch"] as? Bool)
        }.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    static func probe(provider: Provider, key: String, model: String) async throws -> TimeInterval {
        let start = Date()
        let result = try await complete(provider: provider, key: key, model: model, history: [ChatMessage(role: .user, text: "Reply with OK")], mode: .off, exaKey: "", reasoningEffort: "off") { _ in }
        guard !result.text.isEmpty else { throw AIClientError.empty }
        return Date().timeIntervalSince(start)
    }

    static func complete(provider: Provider, key: String, model: String, history: [ChatMessage], mode: SearchMode, exaKey: String, reasoningEffort: String = "medium", systemPrompt: String = "", onDelta: @escaping @MainActor (StreamUpdate) -> Void) async throws -> CompletionResult {
        if mode == .exa {
            guard !exaKey.isEmpty else { throw AIClientError.unsupported("请先配置 Exa API Key，再启用 Exa 搜索。") }
            let decision = try await requestExaToolDecision(provider: provider, key: key, model: model, history: history, systemPrompt: systemPrompt)
            guard let query = decision.requestedQuery else {
                await onDelta(StreamUpdate(text: decision.text, reasoning: decision.reasoning))
                return CompletionResult(text: decision.text, reasoning: decision.reasoning, sources: [], searches: [], inputTokens: decision.inputTokens, outputTokens: decision.outputTokens)
            }
            var call = WebSearchCall(id: "exa-" + UUID().uuidString, isExa: true, queries: [query])
            await onDelta(StreamUpdate(text: "", reasoning: "", searches: [call]))
            let search: ([Source], String)
            do { search = try await searchExa(query, key: exaKey) }
            catch {
                call.status = .failed
                await onDelta(StreamUpdate(text: "", reasoning: "", searches: [call]))
                throw error
            }
            let sources = search.0
            call.status = .completed
            call.urls = sources.map(\.url)
            await onDelta(StreamUpdate(text: "", reasoning: "", searches: [call]))
            let augmented = search.1.isEmpty ? "" : "Use these Exa search results to answer the user's question. Cite relevant source URLs in your answer.\n\n" + search.1
            let output = try await stream(provider: provider, key: key, model: model, history: history, mode: .off, extraContext: augmented, reasoningEffort: reasoningEffort, systemPrompt: systemPrompt, onDelta: onDelta)
        return CompletionResult(text: output.text, reasoning: output.reasoning, sources: sources, searches: [call], inputTokens: output.inputTokens, outputTokens: output.outputTokens)
        }
        let output = try await stream(provider: provider, key: key, model: model, history: history, mode: mode, extraContext: "", reasoningEffort: reasoningEffort, systemPrompt: systemPrompt, onDelta: onDelta)
        return CompletionResult(text: output.text, reasoning: output.reasoning, sources: output.sources, searches: mode == .model ? output.searches : nil, inputTokens: output.inputTokens, outputTokens: output.outputTokens)
    }

    private static func requestExaToolDecision(provider: Provider, key: String, model: String, history: [ChatMessage], systemPrompt: String) async throws -> StreamResult {
        guard provider.enabled else { throw AIClientError.unsupported("渠道已停用") }
        guard let base = provider.baseURL else { throw AIClientError.badURL }
        let isResponses = provider.style == .responses
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["query": ["type": "string", "description": "A concise web search query"]],
            "required": ["query"],
            "additionalProperties": false
        ]
        let description = "Search the web when current facts, verification, or external sources are needed. Do not call this for questions answerable from the conversation or attached image alone."
        var body: [String: Any] = ["model": model, "stream": isResponses]
        let systemMessages = history.filter { $0.role == .system }.map(\.text)
        let instructions = ([systemPrompt] + systemMessages).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
        if isResponses {
            if !instructions.isEmpty { body["instructions"] = instructions }
            body["input"] = history.filter { $0.role != .system }.map { message in
                var content: [[String: Any]] = []
                if !message.text.isEmpty { content.append(["type": message.role == .user ? "input_text" : "output_text", "text": message.text]) }
                if message.role == .user { content += message.images.map { ["type": "input_image", "image_url": $0] } }
                return ["role": message.role.rawValue, "content": content] as [String: Any]
            }
            body["tools"] = [["type": "function", "name": "web_search", "description": description, "parameters": schema]]
        } else {
            var messages = history.filter { $0.role != .system }.map { message -> [String: Any] in
                if message.images.isEmpty { return ["role": message.role.rawValue, "content": message.text] }
                var content: [[String: Any]] = []
                if !message.text.isEmpty { content.append(["type": "text", "text": message.text]) }
                content += message.images.map { ["type": "image_url", "image_url": ["url": $0] as [String: String]] }
                return ["role": message.role.rawValue, "content": content]
            }
            if !instructions.isEmpty { messages.insert(["role": "system", "content": instructions], at: 0) }
            body["messages"] = messages
            body["tools"] = [["type": "function", "function": ["name": "web_search", "description": description, "parameters": schema]]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { throw AIClientError.empty }
        let endpoint = isResponses ? "v1/responses" : "v1/chat/completions"
        var request = URLRequest(url: base.appendingAPIPath(endpoint))
        request.httpMethod = "POST"
        request.httpBody = data
        request.timeoutInterval = 180
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if isResponses {
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw AIClientError.empty }
            if !(200..<300).contains(http.statusCode) {
                var content = ""
                for try await line in bytes.lines { content += line; if content.count > 1800 { break } }
                throw AIClientError.http(http.statusCode, content)
            }
            var state = StreamState()
            var text = "", reasoning = "", query: String?
            var inputTokens: Int?, outputTokens: Int?
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let event = try state.read(line) else {
                    if state.done { break }
                    continue
                }
                let usage = usageInEvent(event)
                inputTokens = usage.input ?? inputTokens
                outputTokens = usage.output ?? outputTokens
                if event["type"] as? String == "response.output_text.delta", let delta = event["delta"] as? String { text += delta }
                if event["type"] as? String == "response.reasoning_summary_text.delta", let delta = event["delta"] as? String { reasoning += delta }
                let output: [[String: Any]]
                if event["type"] as? String == "response.output_item.done", let item = event["item"] as? [String: Any] {
                    output = [item]
                } else if event["type"] as? String == "response.completed",
                          let responseBody = event["response"] as? [String: Any] {
                    output = responseBody["output"] as? [[String: Any]] ?? []
                } else {
                    continue
                }
                if let call = output.first(where: { $0["type"] as? String == "function_call" && $0["name"] as? String == "web_search" }),
                   let arguments = call["arguments"] as? String,
                   let argumentData = arguments.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: argumentData) as? [String: Any],
                   let requested = parsed["query"] as? String, !requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    query = requested.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if event["type"] as? String == "response.completed", let responseBody = event["response"] as? [String: Any] {
                    let parts = (responseBody["output"] as? [[String: Any]] ?? []).flatMap { $0["content"] as? [[String: Any]] ?? [] }
                    if text.isEmpty { text = parts.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined() }
                    if reasoning.isEmpty { reasoning = parts.filter { $0["type"] as? String == "reasoning_text" || $0["type"] as? String == "summary_text" }.compactMap { $0["text"] as? String }.joined() }
                }
            }
            try Task.checkCancellation()
            try state.validate(text: text, query: query)
            return StreamResult(text: text, reasoning: reasoning, sources: [], searches: [], inputTokens: inputTokens, outputTokens: outputTokens, requestedQuery: query)
        }
        let (responseData, response) = try await URLSession.shared.data(for: request)
        try check(response, responseData)
        guard let root = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else { throw AIClientError.empty }
        try StreamState.check(root)
        let usage = usageInEvent(root)
        let message = ((root["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) ?? [:]
        if let calls = message["tool_calls"] as? [[String: Any]],
           let call = calls.first(where: { ($0["function"] as? [String: Any])?["name"] as? String == "web_search" }),
           let arguments = (call["function"] as? [String: Any])?["arguments"] as? String,
           let argumentData = arguments.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: argumentData) as? [String: Any],
           let query = parsed["query"] as? String, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return StreamResult(text: "", reasoning: "", sources: [], searches: [], inputTokens: usage.input, outputTokens: usage.output, requestedQuery: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let text = message["content"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIClientError.empty }
        return StreamResult(text: text, reasoning: "", sources: [], searches: [], inputTokens: usage.input, outputTokens: usage.output)
    }

    static func generateTitle(provider: Provider, key: String, model: String, userText: String) async throws -> String {
        let prompt = "为下面的对话生成一个简洁、准确的中文标题。只输出标题，不加引号，不超过 18 个汉字。\n\n用户消息：\n\(userText)"
        let result = try await complete(provider: provider, key: key, model: model, history: [ChatMessage(role: .user, text: prompt)], mode: .off, exaKey: "", reasoningEffort: "low") { _ in }
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’`"))
    }

    private static func stream(provider: Provider, key: String, model: String, history: [ChatMessage], mode: SearchMode, extraContext: String, reasoningEffort: String, systemPrompt: String, onDelta: @escaping @MainActor (StreamUpdate) -> Void) async throws -> StreamResult {
        guard provider.enabled else { throw AIClientError.unsupported("渠道已停用") }
        guard let base = provider.baseURL else { throw AIClientError.badURL }
        let isResponses = provider.style == .responses
        var body: [String: Any] = ["model": model, "stream": true]
        var endpoint: String
        let systemMessages = history.filter { $0.role == .system }.map(\.text)
        let instructions = ([systemPrompt] + systemMessages).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
        if isResponses {
            endpoint = "v1/responses"
            if !instructions.isEmpty { body["instructions"] = instructions }
            body["input"] = history.filter { $0.role != .system }.map { message in
                var content: [[String: Any]] = []
                if !message.text.isEmpty {
                    content.append(["type": message.role == .user ? "input_text" : "output_text", "text": message.text])
                }
                if message.role == .user { content += message.images.map { ["type": "input_image", "image_url": $0] } }
                return ["role": message.role.rawValue, "content": content] as [String: Any]
            }
            if mode == .model { body["tools"] = [["type": "web_search"]] }
        } else {
            endpoint = "v1/chat/completions"
            body["stream_options"] = ["include_usage": true]
            var messages = history.filter { $0.role != .system }.map { message in
                if message.images.isEmpty { return ["role": message.role.rawValue, "content": message.text] as [String: Any] }
                var content: [[String: Any]] = []
                if !message.text.isEmpty { content.append(["type": "text", "text": message.text]) }
                content += message.images.map { ["type": "image_url", "image_url": ["url": $0] as [String: String]] }
                return ["role": message.role.rawValue, "content": content] as [String: Any]
            }
            if !instructions.isEmpty { messages.insert(["role": "system", "content": instructions], at: 0) }
            body["messages"] = messages
            if mode == .model { body["enable_search"] = true; body["web_search"] = true }
        }
        if !extraContext.isEmpty {
            if var messages = body["messages"] as? [[String: Any]], let last = messages.popLast() {
                messages.append(["role": "system", "content": extraContext]); messages.append(last); body["messages"] = messages
            } else if var input = body["input"] as? [[String: Any]], let last = input.popLast() {
                input.append(["role": "system", "content": [["type": "input_text", "text": extraContext]]]); input.append(last); body["input"] = input
            }
        }
        if isResponses && reasoningEffort != "off" {
            var reasoning: [String: String] = ["summary": "auto"]
            if reasoningEffort != "default" { reasoning["effort"] = reasoningEffort }
            body["reasoning"] = reasoning
        } else if !isResponses && reasoningEffort != "off" && reasoningEffort != "default" {
            body["reasoning_effort"] = reasoningEffort
        }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { throw AIClientError.empty }
        var request = URLRequest(url: base.appendingAPIPath(endpoint)); request.httpMethod = "POST"; request.httpBody = bodyData; request.timeoutInterval = 180
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIClientError.empty }
        if !(200..<300).contains(http.statusCode) {
            var content = ""; for try await line in bytes.lines { content += line; if content.count > 1800 { break } }
            throw AIClientError.http(http.statusCode, content)
        }
        var result = "", reasoning = "", sources: [Source] = [], searches: [WebSearchCall] = []
        var nextUpdate = ContinuousClock.now
        var inputTokens: Int?, outputTokens: Int?
        var state = StreamState()
        var partialToolQueries: [String: String] = [:]
        func updateSearch(_ incoming: WebSearchCall) {
            if let index = searches.firstIndex(where: { $0.id == incoming.id }) {
                var existing = searches[index]
                if incoming.status != .searching || existing.status == .searching { existing.status = incoming.status }
                if !incoming.queries.isEmpty { existing.queries = incoming.queries }
                if !incoming.urls.isEmpty { existing.urls = incoming.urls }
                existing.action = incoming.action
                searches[index] = existing
            } else { searches.append(incoming) }
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let event = try state.read(line) else {
                if state.done { break }
                continue
            }
            sources += sourcesInEvent(event)
            let usage = usageInEvent(event)
            inputTokens = usage.input ?? inputTokens
            outputTokens = usage.output ?? outputTokens
            if isResponses, let type = event["type"] as? String, type.hasPrefix("response.web_search_call.") {
                let id = event["item_id"] as? String ?? "web-search-\(event["output_index"] as? Int ?? searches.count)"
                let status: WebSearchCall.Status = type.hasSuffix("completed") ? .completed : type.hasSuffix("failed") ? .failed : .searching
                updateSearch(WebSearchCall(id: id, status: status))
                await onDelta(StreamUpdate(text: result, reasoning: reasoning, searches: searches))
            }
            if isResponses, event["type"] as? String == "response.output_item.added",
               let item = event["item"] as? [String: Any], item["type"] as? String == "web_search_call" {
                updateSearch(WebSearchCall(id: item["id"] as? String ?? "web-search-\(searches.count)"))
                await onDelta(StreamUpdate(text: result, reasoning: reasoning, searches: searches))
            }
            if !isResponses, let choices = event["choices"] as? [[String: Any]],
               let delta = choices.first?["delta"] as? [String: Any],
               let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                for tool in toolCalls {
                    let function = tool["function"] as? [String: Any] ?? [:]
                    let id = tool["id"] as? String ?? "chat-search-\(tool["index"] as? Int ?? searches.count)"
                    guard (function["name"] as? String)?.localizedCaseInsensitiveContains("search") == true || partialToolQueries[id] != nil else { continue }
                    partialToolQueries[id, default: ""] += function["arguments"] as? String ?? ""
                    let query = (try? JSONSerialization.jsonObject(with: Data(partialToolQueries[id, default: ""].utf8)) as? [String: Any])?["query"] as? String
                    updateSearch(WebSearchCall(id: id, queries: query.map { [$0] } ?? []))
                    await onDelta(StreamUpdate(text: result, reasoning: reasoning, searches: searches))
                }
            }
            if event["type"] as? String == "response.output_item.done", let item = event["item"] as? [String: Any], item["type"] as? String == "web_search_call", let action = item["action"] as? [String: Any] {
                let entries = action["sources"] as? [[String: Any]] ?? []
                let found = entries.compactMap { entry -> Source? in guard let url = entry["url"] as? String else { return nil }; return Source(title: entry["title"] as? String ?? url, url: url) }
                sources += found
                let id = item["id"] as? String ?? "web-search-\(event["output_index"] as? Int ?? searches.count)"
                let actionName = action["type"] as? String ?? "search"
                let queries = (action["queries"] as? [String]) ?? (action["query"] as? String).map { [$0] } ?? []
                let searchAction = WebSearchCall.Action(rawValue: actionName) ?? .search
                updateSearch(WebSearchCall(id: id, status: .completed, action: searchAction, queries: queries, urls: found.map(\.url)))
                await onDelta(StreamUpdate(text: result, reasoning: reasoning, searches: searches))
            }
            var update = extractUpdate(event)
            if event["type"] as? String == "response.completed", let body = event["response"] as? [String: Any] {
                let final = extractUpdate(body)
                if result.isEmpty { update.text = final.text }
                if reasoning.isEmpty { update.reasoning = final.reasoning }
            }
            if !update.text.isEmpty || !update.reasoning.isEmpty {
                result += update.text
                reasoning += update.reasoning
                if ContinuousClock.now >= nextUpdate {
                    await onDelta(StreamUpdate(text: result, reasoning: reasoning, searches: searches.isEmpty ? nil : searches))
                    nextUpdate = .now + .milliseconds(60)
                }
            }
        }
        try Task.checkCancellation()
        try state.validate(text: result)
        for index in searches.indices where searches[index].status == .searching { searches[index].status = .incomplete }
        var seen = Set<String>()
        sources = sources.filter { seen.insert($0.url).inserted }
        return StreamResult(text: result, reasoning: reasoning, sources: sources, searches: searches, inputTokens: inputTokens, outputTokens: outputTokens)
    }

    // Both Responses streams (including the Exa decision) share terminal and error handling.
    private struct StreamState {
        var done = false
        var completed = false
        var eventName = ""

        static func check(_ event: [String: Any]) throws {
            let response = event["response"] as? [String: Any] ?? [:]
            let type = event["type"] as? String ?? ""
            let status = response["status"] as? String ?? ""
            let failure = [event["error"], response["error"]].compactMap { $0 }.first { !($0 is NSNull) }
            if failure != nil || ["error", "response.error", "response.failed", "response.cancelled", "response.incomplete"].contains(type)
                || ["failed", "cancelled", "incomplete"].contains(status) {
                let detail = (failure as? [String: Any])?["message"] as? String ?? failure as? String ?? event["message"] as? String
                let reason = (response["incomplete_details"] as? [String: Any])?["reason"] as? String
                throw AIClientError.unsupported(String((detail ?? reason ?? "服务端未能完成响应（\(type)）").prefix(500)))
            }
            let finish = (event["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String
            if let finish, ["length", "content_filter", "error"].contains(finish) {
                throw AIClientError.unsupported("回复未完成：\(finish)")
            }
        }

        mutating func read(_ line: String) throws -> [String: Any]? {
            if line.hasPrefix("event:") { eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces); return nil }
            guard line.hasPrefix("data:") else { return nil }
            defer { eventName = "" }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { done = true; return nil }
            if data.isEmpty { return nil }
            guard var event = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
                throw AIClientError.unsupported("流式数据格式错误")
            }
            if event["type"] == nil && !eventName.isEmpty { event["type"] = eventName }
            try Self.check(event)
            if event["type"] as? String == "response.completed" || (event["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String != nil {
                completed = true
            }
            return event
        }

        func validate(text: String, query: String? = nil) throws {
            guard query != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIClientError.empty }
            guard done || completed else { throw AIClientError.unsupported("连接已中断，未收到完整回复。") }
        }
    }

    private static func usageInEvent(_ event: [String: Any]) -> (input: Int?, output: Int?) {
        let usage = (event["usage"] as? [String: Any]) ?? ((event["response"] as? [String: Any])?["usage"] as? [String: Any])
        return (usage?["input_tokens"] as? Int ?? usage?["prompt_tokens"] as? Int,
                usage?["output_tokens"] as? Int ?? usage?["completion_tokens"] as? Int)
    }

    private static func sourcesInEvent(_ event: [String: Any]) -> [Source] {
        var annotations = [event["annotation"] as? [String: Any]].compactMap { $0 }
        if let response = event["response"] as? [String: Any], let output = response["output"] as? [[String: Any]] {
            annotations += output.flatMap { $0["content"] as? [[String: Any]] ?? [] }.flatMap { $0["annotations"] as? [[String: Any]] ?? [] }
        }
        return annotations.compactMap { item in
            guard let url = item["url"] as? String, item["type"] as? String == "url_citation" || item["title"] != nil else { return nil }
            return Source(title: item["title"] as? String ?? url, url: url)
        }
    }

    private static func extractUpdate(_ event: [String: Any]) -> StreamUpdate {
        let type = event["type"] as? String ?? ""
        if type == "response.output_text.delta", let delta = event["delta"] as? String { return StreamUpdate(text: delta, reasoning: "") }
        if type == "response.reasoning_summary_text.delta", let delta = event["delta"] as? String { return StreamUpdate(text: "", reasoning: delta) }
        if type == "response.output_text.done" || type == "response.reasoning_summary_text.done" { return StreamUpdate(text: "", reasoning: "") }
        if let choices = event["choices"] as? [[String: Any]], let first = choices.first {
            let delta = first["delta"] as? [String: Any]
            let text = delta?["content"] as? String ?? (delta?["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
            let thought = delta?["reasoning_content"] as? String ?? delta?["reasoning"] as? String ?? ""
            return StreamUpdate(text: text, reasoning: thought)
        }
        if let output = event["output"] as? [[String: Any]] {
            let parts = output.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }
            let text = parts.filter { ($0["type"] as? String) == "output_text" }.compactMap { $0["text"] as? String }.joined()
            let thought = parts.filter { ($0["type"] as? String) == "reasoning_text" || ($0["type"] as? String) == "summary_text" }.compactMap { $0["text"] as? String }.joined()
            return StreamUpdate(text: text, reasoning: thought)
        }
        return StreamUpdate(text: "", reasoning: "")
    }

    static func searchExa(_ query: String, key: String) async throws -> ([Source], String) {
        guard let url = URL(string: "https://api.exa.ai/search") else { throw AIClientError.badURL }
        var req = URLRequest(url: url); req.httpMethod = "POST"; req.timeoutInterval = 25
        req.setValue(key, forHTTPHeaderField: "x-api-key"); req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "type": "auto", "numResults": 5, "contents": ["text": ["maxCharacters": 2400]]])
        let (data, response) = try await URLSession.shared.data(for: req); try check(response, data)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let results = root?["results"] as? [[String: Any]] ?? []
        let sources = results.compactMap { item -> Source? in
            guard let url = item["url"] as? String else { return nil }
            return Source(title: item["title"] as? String ?? url, url: url)
        }
        let context = results.compactMap { item -> String? in
            guard let url = item["url"] as? String else { return nil }
            return "Title: \(item["title"] as? String ?? url)\nURL: \(url)\n\(item["text"] as? String ?? "")"
        }.joined(separator: "\n\n")
        return (sources, context)
    }

    static func generateImage(provider: Provider, key: String, model: String, prompt: String, size: String) async throws -> Data {
        guard provider.enabled else { throw AIClientError.unsupported("渠道已停用") }
        guard let base = provider.baseURL else { throw AIClientError.badURL }
        let endpoint = "v1/images/generations"
        var req = URLRequest(url: base.appendingAPIPath(endpoint)); req.httpMethod = "POST"; req.timeoutInterval = 240
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "prompt": prompt, "size": size, "n": 1])
        let (data, response) = try await URLSession.shared.data(for: req); try check(response, data)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let item = (root?["data"] as? [[String: Any]])?.first else { throw AIClientError.empty }
        if let encoded = item["b64_json"] as? String, let imageData = Data(base64Encoded: encoded) { return imageData }
        if let urlString = item["url"] as? String, let url = URL(string: urlString) {
            let (imageData, imageResponse) = try await URLSession.shared.data(from: url); try check(imageResponse, imageData)
            if NSImage(data: imageData) != nil { return imageData }
        }
        throw AIClientError.empty
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw AIClientError.empty }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data.prefix(1800), encoding: .utf8) ?? "接口返回错误"
            throw AIClientError.http(http.statusCode, text)
        }
    }
}
