// Chat Completions over URLSession. The session is Transport.swift, the response reader Response.swift.
import Foundation

/// Chat Completions client for any OpenAI-compatible endpoint.
public struct OpenAIProvider: ChatProvider {
    private let tokens: any TokenCounter
    private let planner: any ContextPlanner
    /// Tests only: allow plain http (a fixture server on the loopback interface).
    private let allowsHTTP: Bool
    private let wire: any WireFormat = OpenAIChatWire()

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

    /// The `tools` array of the terminal alone: one function.
    static func toolsValue() -> [[String: Any]] {
        [ToolSpec.terminal().value]
    }

    /// `tools()` without an instance.
    public static func toolsJSON() -> String {
        JSON.string(toolsValue())
    }

    public func tools() -> String {
        Self.toolsJSON()
    }

    // MARK: Request body

    /// The first round's body (`OpenAIChatWire.body`) with the tools a request without a
    /// catalog offers.
    static func body(_ s: Settings, _ history: [Message], _ enclosures: [Int64: [Enclosure]] = [:]) -> [String: Any] {
        OpenAIChatWire().body(s, history, enclosures, tools: CompletionRequest(settings: s, key: "", history: history).tools)
    }

    // MARK: Model catalog

    public func models(endpoint: String, key: String) async throws -> [ModelInfo] {
        try await models(endpoint: endpoint, key: key, proxies: [])
    }

    public func models(endpoint: String, key: String, proxies: [String]) async throws -> [ModelInfo] {
        // The Check step before a local profile is saved lists its models too (D4).
        try Settings.checkEndpoint(endpoint, local: true)
        let local = try await Self.localHTTP(endpoint, allowed: true)
        let transport = try Transport(timeout: 15, proxies: proxies)
        defer { transport.close() }
        let url = try transport.url(Self.trimSlashes(endpoint) + "/models", allowsHTTP: allowsHTTP || local)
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
        let transport = try Transport(timeout: request.settings.timeout, proxies: request.settings.proxyPool(for: request.settings.endpoint))
        defer { transport.close() }
        return try await converse(transport, request, handlers)
    }

    private func converse(_ transport: Transport, _ input: CompletionRequest,
                          _ handlers: CompletionHandlers) async throws -> String {
        let s = input.settings
        let local = try await Self.localHTTP(s.endpoint, allowed: s.profiles.contains { $0.endpoint == s.endpoint && $0.local })
        let url = try transport.url(Self.trimSlashes(s.endpoint) + wire.path, allowsHTTP: allowsHTTP || local)
        var request = wire.body(s, input.history, input.enclosures, tools: input.tools)
        let pictures = OpenAIChatWire.hasPictures(request)
        let offered = Set(input.tools.map(\.name))
        let described = Set(input.tools.filter { CallDescription.takes($0.schema) }.map(\.name))
        // A server that refuses the effort level gets the same request once more without it.
        var effortRetry = true
        // The answer is the text of the last reply, the one without tool calls; the text of
        // a reply with calls goes with its first call as a note.
        var lastNote: String?
        var step: Int64 = 0
        var ids = Set<String>()
        var window = ToolWindow(request: request, tokens: tokens)
        while true {
            var http = URLRequest(url: url)
            http.httpMethod = "POST"
            http.setValue("application/json", forHTTPHeaderField: "Content-Type")
            http.httpBody = JSON.data(request)
            let response: (bytes: URLSession.AsyncBytes, http: HTTPURLResponse)
            do {
                response = try await send(transport, http, key: input.key, handlers: handlers,
                                      effort: effortRetry && wire.withoutEffort(request) != nil, pictures: pictures)
            } catch is EffortRefused {
                guard let plain = wire.withoutEffort(request) else { throw DuskError.http(400) }
                request = plain
                effortRetry = false
                continue
            }
            effortRetry = false
            var result = try await wire.read(response.bytes, response.http, handlers)
            if result.calls.isEmpty {
                // A last reply with no text leaves the last note as the answer.
                let answer = result.text.isBlank ? lastNote ?? "" : result.text
                guard !answer.isBlank else {
                    throw DuskError.emptyResponse
                }
                return answer
            }
            // Validate the entire batch before starting any call. Providers sometimes
            // reuse call_0, even on consecutive rounds.
            let asked = try result.calls.map { try Self.toolCall($0, offered: offered, described: described) }
            let note = result.text.isBlank ? nil : result.text
            if let note { lastNote = note }
            let batch = asked.count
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
            for (i, call) in asked.enumerated() {
                try Task.checkCancellation()
                step += 1
                let command = Command(id: CommandIDs.next(), text: call.text, server: s.endpoint,
                                      timeout: s.commandTimeout, step: step, position: i + 1, batch: batch,
                                      tool: call.tool, arguments: call.arguments, description: call.description,
                                      note: i == 0 ? note : nil, background: call.background, name: call.name)
                let output = try await handlers.ask(command)
                try Task.checkCancellation()
                group.append(["role": "tool", "tool_call_id": calls[i]["id"] ?? "", "content": output])
            }
            // A safe boundary: what finished in the background meanwhile joins here.
            for text in await handlers.inbox() { group.append(["role": "user", "content": text]) }
            if try window.push(&request, group, s, trimAt: input.trimAt) {
                await handlers.event(.toolWindow(window.cost))
            }
        }
    }

    /// One call of a batch: the terminal's command text, or a native tool's name and raw
    /// arguments (checked against its schema by the engine), with the call's description
    /// when its tool is one of `described`, and for the terminal whether it asks for the
    /// background and the job's name as given. `dusk.unknown_tool` for a name the request did
    /// not offer.
    static func toolCall(_ call: [String: Any]?, offered: Set<String>, described: Set<String> = [])
        throws -> (text: String, tool: String?, arguments: String?, description: String?, background: Bool, name: String?) {
        if let type = call?["type"] as? String, type != "function" { throw DuskError.unknownTool }
        let function = call?["function"] as? [String: Any]
        let name = function?["name"] as? String ?? ""
        guard offered.contains(name) else { throw DuskError.unknownTool }
        guard let arguments = function?["arguments"] as? String,
              arguments.utf8.count <= ToolCall.maxArgumentBytes,
              (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) is [String: Any] else {
            throw DuskError.invalidCommand
        }
        let description = described.contains(name) ? CallDescription.of(arguments: arguments) : nil
        if name == TerminalTool.name {
            let job = TerminalTool.background(arguments)
            return (try commandText(call), nil, nil, description, job.background, job.name)
        }
        return (name, name, arguments, description, false, nil)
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
        let valid = !text.isBlank
            && text.utf8.count <= Limits.command
            && !text.unicodeScalars.contains { c in
                (c.properties.generalCategory == .control && c != "\n") || hidden.contains { $0.contains(c.value) }
            }
        guard valid else { throw DuskError.invalidCommand }
        return text
    }

    // MARK: HTTP

    /// Plain http may be used: the endpoint is http, `allowed` (a local profile), its host
    /// is local and resolves only to local addresses. false for https.
    static func localHTTP(_ endpoint: String, allowed: Bool) async throws -> Bool {
        guard let url = URLComponents(string: endpoint), url.scheme?.lowercased() == "http", let host = url.host else {
            return false
        }
        guard allowed, LocalNetwork.isLocal(host: host) else { return false }
        try await LocalNetwork.verify(host: host)
        return true
    }

    static func trimSlashes(_ endpoint: String) -> String {
        var text = Substring(endpoint)
        while text.hasSuffix("/") { text = text.dropLast() }
        return String(text)
    }

    /// The server refused the effort parameter; the caller may retry without it.
    private struct EffortRefused: Error {}

    private func send(_ transport: Transport, _ request: URLRequest, key: String, handlers: CompletionHandlers?,
                      effort: Bool = false, pictures: Bool = false) async throws -> (bytes: URLSession.AsyncBytes, http: HTTPURLResponse) {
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
                if effort, wire.refusesEffort(status: status, message: message) { throw EffortRefused() }
            }
            try Task.checkCancellation()
            // Servers rarely say why; the user can send the same message without them.
            if pictures { throw DuskError.unsupportedPictures }
            throw DuskError.http(status)
        }
        guard (200..<300).contains(status) else { throw DuskError.status(status) }
        return (bytes, http)
    }
}
