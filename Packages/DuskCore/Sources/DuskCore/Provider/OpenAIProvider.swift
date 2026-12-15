// Chat Completions over URLSession. The response reader is Response.swift.
import Foundation

/// Chat Completions client for any OpenAI-compatible endpoint.
public struct OpenAIProvider: ChatProvider {
    private let tokens: any TokenCounter
    private let planner: any ContextPlanner
    /// Tests only: allow plain http (a fixture server on the loopback interface).
    private let allowsHTTP: Bool

    /// `tokens` prices the working window of tool rounds; `planner` reads refused windows.
    public init(tokens: any TokenCounter = O200kTokenCounter(), planner: any ContextPlanner = DefaultContextPlanner()) {
        self.init(tokens: tokens, planner: planner, allowsHTTP: false)
    }

    init(tokens: any TokenCounter, planner: any ContextPlanner, allowsHTTP: Bool) {
        self.tokens = tokens
        self.planner = planner
        self.allowsHTTP = allowsHTTP
    }

    // MARK: Tool definition

    /// The `tools` array: one `terminal` function whose description names the shell.
    static func toolsValue(termux: Bool) -> [[String: Any]] {
        let environment = termux
            ? "a-Shell in the selected working directory"
            : "the built-in iOS shell in the selected working directory"
        return [[
            "type": "function",
            "function": [
                "name": "terminal",
                "description": "Run one noninteractive command in \(environment). Multiple calls execute in order, each in a fresh shell. The app handles permissions. Use relative paths and do not request secrets.",
                "parameters": [
                    "type": "object",
                    "properties": ["command": ["type": "string"]],
                    "required": ["command"],
                    "additionalProperties": false,
                ] as [String: Any],
            ] as [String: Any],
        ]]
    }

    /// `tools(termux:)` without an instance, for `DefaultContextPlanner`.
    public static func toolsJSON(termux: Bool) -> String {
        JSON.string(toolsValue(termux: termux))
    }

    public func tools(termux: Bool) -> String {
        Self.toolsJSON(termux: termux)
    }

    // MARK: Request body

    static func body(_ s: Settings, _ history: [Message]) -> [String: Any] {
        var messages: [[String: Any]] = []
        if !s.prompt.isEmpty {
            messages.append(["role": "system", "content": s.prompt])
        }
        for message in history {
            messages.append(["role": message.role, "content": message.content])
        }
        var request: [String: Any] = ["model": s.remoteModel, "messages": messages]
        if s.stream {
            request["stream"] = true
        }
        if s.terminalTool {
            request["tools"] = toolsValue(termux: s.termux)
        }
        if s.outputLimit > 0 {
            request["max_completion_tokens"] = s.outputLimit
        }
        if s.sendEffort {
            request["reasoning_effort"] = s.effort
        }
        return request
    }

    // MARK: Model catalog

    public func models(endpoint: String, key: String) async throws -> [ModelInfo] {
        var probe = Settings(endpoint: endpoint, remoteModel: "probe")
        if allowsHTTP, endpoint.lowercased().hasPrefix("http://") {
            probe.endpoint = "https://" + endpoint.dropFirst("http://".count)
        }
        try probe.validate(remote: true)
        let transport = Transport(timeout: 15)
        defer { transport.close() }
        let url = try transport.url(Self.trimSlashes(endpoint) + "/models", allowsHTTP: allowsHTTP)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let response = try await send(transport, request, key: key, handlers: nil)
        let data = try await Response.jsonBody(response.bytes)
        guard let list = (data as? [String: Any])?["data"] as? [Any] else { throw DuskError.catalog }
        var ids = list.compactMap(Self.modelEntry).sorted { $0.id < $1.id }
        var unique: [ModelInfo] = []
        for model in ids where unique.last?.id != model.id {
            unique.append(model)
        }
        ids = unique
        guard !ids.isEmpty else { throw DuskError.emptyCatalog }
        return ids
    }

    static func modelEntry(_ value: Any) -> ModelInfo? {
        guard let model = value as? [String: Any],
              let id = (model["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        let objects: [[String: Any]] = [
            model,
            model["top_provider"] as? [String: Any] ?? [:],
            model["meta"] as? [String: Any] ?? [:],
            model["capabilities"] as? [String: Any] ?? [:],
        ]
        let keys = ["max_input_tokens", "context_length", "context_window", "max_context_length",
                    "max_model_len", "context_size", "max_position_embeddings"]
        var limit: Int?
        search: for object in objects {
            for key in keys {
                let n: Double?
                if let number = JSON.number(object[key]) {
                    n = number
                } else if let text = object[key] as? String {
                    n = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    n = nil
                }
                if let n, n.isFinite, n.rounded(.towardZero) == n, n > 0, n <= Double(Int32.max) {
                    limit = Int(n)
                    break search
                }
            }
        }
        return ModelInfo(id: id, limit: limit)
    }

    // MARK: Completion

    public func complete(_ request: CompletionRequest, handlers: CompletionHandlers) async throws -> String {
        let transport = Transport(timeout: request.settings.timeout)
        defer { transport.close() }
        return try await converse(transport, request, handlers)
    }

    private func converse(_ transport: Transport, _ input: CompletionRequest,
                          _ handlers: CompletionHandlers) async throws -> String {
        let s = input.settings
        let url = try transport.url(Self.trimSlashes(s.endpoint) + "/chat/completions", allowsHTTP: allowsHTTP)
        var request = Self.body(s, input.history)
        var answer = ""
        var step: Int64 = 0
        var ids = Set<String>()
        var window = ToolWindow(request: request, tokens: tokens)
        while true {
            var http = URLRequest(url: url)
            http.httpMethod = "POST"
            http.setValue("application/json", forHTTPHeaderField: "Content-Type")
            http.httpBody = JSON.data(request)
            let response = try await send(transport, http, key: input.key, handlers: handlers)
            var result = try await Response.read(response.bytes, response.http, handlers)
            answer += result.text
            if result.calls.isEmpty {
                guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw DuskError.emptyResponse
                }
                return answer
            }
            guard s.terminalTool else { throw DuskError.unknownTool }
            // Validate the entire batch before starting any command. Providers sometimes
            // reuse call_0, even on consecutive rounds.
            let texts = try result.calls.map(Self.commandText)
            let batch = texts.count
            var calls: [[String: Any]] = result.calls.map { $0 ?? [:] }
            for i in calls.indices {
                let original = calls[i]["id"] as? String ?? ""
                if original.isEmpty || !ids.insert(original).inserted {
                    var id = "dusk_\(step + Int64(i) + 1)"
                    while !ids.insert(id).inserted { id += "_" }
                    calls[i]["id"] = id
                }
            }
            result.calls = calls
            var group: [[String: Any]] = [["role": "assistant", "content": result.text, "tool_calls": calls]]
            for (i, text) in texts.enumerated() {
                step += 1
                let command = Command(id: CommandIDs.next(), text: text, server: s.endpoint, termux: s.termux,
                                      timeout: s.commandTimeout, step: step, position: i + 1, batch: batch)
                let output = try await handlers.ask(command)
                try Task.checkCancellation()
                group.append(["role": "tool", "tool_call_id": calls[i]["id"] ?? "", "content": output])
            }
            if try window.push(&request, group, s, trimAt: input.trimAt) {
                await handlers.event(.toolWindow(window.cost))
            }
            if !result.text.isEmpty {
                answer += "\n\n"
                await handlers.event(.delta("\n\n"))
            }
        }
    }

    static func commandText(_ call: [String: Any]?) throws -> String {
        let function = call?["function"] as? [String: Any]
        guard function?["name"] as? String == "terminal" else { throw DuskError.unknownTool }
        let arguments = function?["arguments"] as? String ?? ""
        guard let args = try? JSONSerialization.jsonObject(with: Data(arguments.utf8), options: [.fragmentsAllowed]) else {
            throw DuskError.invalidCommand
        }
        guard let text = (args as? [String: Any])?["command"] as? String else { throw DuskError.missingCommand }
        let hidden: [ClosedRange<UInt32>] = [0x202A...0x202E, 0x2066...0x2069, 0x200B...0x200F]
        let valid = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.utf8.count <= 8192
            && !text.unicodeScalars.contains { c in
                (c.properties.generalCategory == .control && c != "\n") || hidden.contains { $0.contains(c.value) }
            }
        guard valid else { throw DuskError.invalidCommand }
        return text
    }

    // MARK: HTTP

    static func trimSlashes(_ endpoint: String) -> String {
        var text = Substring(endpoint)
        while text.hasSuffix("/") { text = text.dropLast() }
        return String(text)
    }

    private func send(_ transport: Transport, _ request: URLRequest, key: String,
                      handlers: CompletionHandlers?) async throws -> (bytes: URLSession.AsyncBytes, http: HTTPURLResponse) {
        var request = request
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await transport.session.bytes(for: request, delegate: NoRedirects())
        } catch {
            throw Transport.map(error)
        }
        guard let http = response as? HTTPURLResponse else { throw DuskError.connection }
        let status = http.statusCode
        if let handlers, [400, 413, 422].contains(status) {
            if let data = try? await Response.jsonBody(bytes),
               let error = (data as? [String: Any])?["error"] as? [String: Any] {
                let message = error["message"] as? String ?? ""
                if let n = planner.refusedWindow(message: message), n <= Int(Int32.max) {
                    await handlers.event(.window(n))
                    throw DuskError.window(n)
                }
            }
            try Task.checkCancellation()
            throw DuskError.http(status)
        }
        guard (200..<300).contains(status) else { throw DuskError.status(status) }
        return (bytes, http)
    }
}

/// Keep assistant/tool envelopes atomic when sliding the working window. Count each round
/// once instead of re-tokenizing every prior result.
struct ToolWindow {
    let start: Int
    let base: Int
    private(set) var cost = 0
    private var rounds: [(length: Int, tokens: Int)] = []
    private let tokens: any TokenCounter

    init(request: [String: Any], tokens: any TokenCounter) {
        start = (request["messages"] as? [Any])?.count ?? 0
        base = tokens.count(JSON.string(request))
        self.tokens = tokens
    }

    /// Appends one round, drops the oldest rounds past the soft limit and reports whether
    /// any were dropped. Throws `dusk.result_too_large` past the hard limit.
    mutating func push(_ request: inout [String: Any], _ group: [[String: Any]], _ s: Settings, trimAt: Int) throws -> Bool {
        let cost = tokens.count(JSON.string(group))
        var messages = request["messages"] as? [[String: Any]] ?? []
        rounds.append((group.count, cost))
        self.cost += cost
        messages.append(contentsOf: group)
        let hard = s.autoLimit == 0 ? Int.max : max(s.autoLimit - s.outputLimit, 0)
        let soft: Int
        if trimAt == 0 {
            soft = .max
        } else if s.autoLimit == 0 {
            soft = base + 64_000
        } else {
            soft = min(hard, s.autoLimit * trimAt / 100)
        }
        var removed = 0
        while rounds.count > 1, base + self.cost > soft {
            let round = rounds.removeFirst()
            self.cost -= round.tokens
            removed += round.length
        }
        if removed > 0 {
            messages.removeSubrange(start..<(start + removed))
        }
        request["messages"] = messages
        guard base + self.cost <= hard else { throw DuskError.resultTooLarge }
        return removed > 0
    }
}

/// Process-unique `Command.id`s.
enum CommandIDs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: Int64 = 0

    static func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        last += 1
        return last
    }
}

/// One URLSession per call: ephemeral, no cache or cookies, the call's timeout for the
/// whole exchange (reqwest's `timeout`), https only, redirects not followed.
final class Transport: Sendable {
    let session: URLSession

    init(timeout: Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = TimeInterval(timeout)
        configuration.timeoutIntervalForResource = TimeInterval(timeout)
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    func close() {
        session.invalidateAndCancel()
    }

    /// reqwest with `https_only` fails to send anything else; that surfaces as a connection error.
    func url(_ text: String, allowsHTTP: Bool) throws -> URL {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), url.host != nil,
              scheme == "https" || allowsHTTP && scheme == "http" else {
            throw DuskError.connection
        }
        return url
    }

    /// Transport errors as the dusk codes `send` used; cancellation stays cancellation.
    static func map(_ error: any Error) -> any Error {
        if error is DuskError || error is CancellationError { return error }
        if Task.isCancelled { return CancellationError() }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return CancellationError()
            case .timedOut: return DuskError.serverTimeout
            default: return DuskError.connection
            }
        }
        return DuskError.connection
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// JSONSerialization helpers. Strings for token counts use serde_json's compact form
/// (sorted keys, unescaped slashes).
enum JSON {
    static func data(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    static func string(_ value: Any) -> String {
        String(decoding: data(value), as: UTF8.self)
    }

    /// A JSON number (not a boolean) as a Double: serde's `as_f64`.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        return number.doubleValue
    }

    /// A non-negative JSON integer: serde's `as_u64`.
    static func unsigned(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        let type = String(cString: number.objCType)
        if ["f", "d"].contains(type) { return nil }
        if type == "Q" { return number.uint64Value }
        let signed = number.int64Value
        return signed >= 0 ? UInt64(signed) : nil
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
