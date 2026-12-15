import Foundation
import Network
import Testing
@testable import DuskCore

// MARK: - Fixture HTTP server

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    var get: Value { with { $0 } }
}

struct FixtureRequest: @unchecked Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:] }
    var messages: [[String: Any]] { json["messages"] as? [[String: Any]] ?? [] }
}

struct FixtureReply: Sendable {
    var status = 200
    var mime = "application/json"
    /// Written one after another, `pause` apart.
    var chunks: [String]
    var pause: TimeInterval = 0
    /// Wait before the head of the reply.
    var delay: TimeInterval = 0
    var headers: [String: String] = [:]

    static func json(_ value: Any, status: Int = 200) -> FixtureReply {
        let data = try! JSONSerialization.data(withJSONObject: value)
        return FixtureReply(status: status, chunks: [String(decoding: data, as: UTF8.self)])
    }

    static func sse(_ events: [Any], done: Bool = true) -> FixtureReply {
        var lines = events.map { event -> String in
            let data = try! JSONSerialization.data(withJSONObject: event)
            return "data: \(String(decoding: data, as: UTF8.self))\n\n"
        }
        if done { lines.append("data: [DONE]\n\n") }
        return FixtureReply(mime: "text/event-stream", chunks: lines)
    }
}

/// A one-request-per-connection HTTP/1.1 server on 127.0.0.1, answering in arrival order.
final class FixtureServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "fixture.server")
    private let handler: @Sendable (_ round: Int, _ request: FixtureRequest) -> FixtureReply
    private var round = 0
    let requests = Locked<[FixtureRequest]>([])
    private(set) var port: UInt16 = 0

    var endpoint: String { "http://127.0.0.1:\(port)/v1/" }

    init(_ handler: @escaping @Sendable (_ round: Int, _ request: FixtureRequest) -> FixtureReply) async throws {
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let resumed = Locked(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled:
                    if resumed.with({ let was = $0; $0 = true; return !was }) { done.resume() }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        port = listener.port?.rawValue ?? 0
    }

    deinit { listener.cancel() }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] chunk, _, complete, error in
            var data = data
            if let chunk { data.append(chunk) }
            if let request = Self.parse(data) {
                respond(connection, request)
            } else if complete || error != nil {
                connection.cancel()
            } else {
                receive(connection, data)
            }
        }
    }

    private static func parse(_ data: Data) -> FixtureRequest? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = head.first?.split(separator: " ") ?? []
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        return FixtureRequest(method: start.first.map(String.init) ?? "", path: start.count > 1 ? String(start[1]) : "",
                              headers: headers, body: Data(body.prefix(length)))
    }

    private func respond(_ connection: NWConnection, _ request: FixtureRequest) {
        let round = self.round
        self.round += 1
        requests.with { $0.append(request) }
        let reply = handler(round, request)
        let payload = reply.chunks.joined()
        var head = "HTTP/1.1 \(reply.status) Fixture\r\nContent-Type: \(reply.mime)\r\n"
        head += "Content-Length: \(payload.utf8.count)\r\nConnection: close\r\n"
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        let parts = [head] + reply.chunks
        queue.asyncAfter(deadline: .now() + reply.delay) {
            self.write(connection, parts[...], pause: reply.pause)
        }
    }

    private func write(_ connection: NWConnection, _ parts: ArraySlice<String>, pause: TimeInterval) {
        guard let first = parts.first else {
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }
        connection.send(content: Data(first.utf8), completion: .contentProcessed { [self] error in
            guard error == nil else { return connection.cancel() }
            queue.asyncAfter(deadline: .now() + (parts.count > 1 ? pause : 0)) {
                self.write(connection, parts.dropFirst(), pause: pause)
            }
        })
    }
}

private func provider() -> OpenAIProvider {
    OpenAIProvider(tokens: O200kTokenCounter(), planner: DefaultContextPlanner(), allowsHTTP: true)
}

private func settings(_ server: FixtureServer, tool: Bool = true) -> Settings {
    Settings(endpoint: server.endpoint, remoteModel: "fixture", timeout: 10, terminalTool: tool)
}

private func expectError(_ code: String, _ body: () async throws -> Void) async {
    do {
        try await body()
        Issue.record("expected \(code)")
    } catch {
        #expect((error as? DuskError)?.code == code, "got \(error)")
    }
}

/// Events in order plus a scripted `ask`.
private final class Recorder: Sendable {
    let events = Locked<[CompletionEvent]>([])
    let commands = Locked<[Command]>([])
    let answer: @Sendable (Command) -> String

    init(answer: @escaping @Sendable (Command) -> String = { _ in "ok" }) { self.answer = answer }

    var handlers: CompletionHandlers {
        CompletionHandlers(event: { event in self.events.with { $0.append(event) } },
                           ask: { command in
                               self.commands.with { $0.append(command) }
                               return self.answer(command)
                           })
    }
}

// MARK: - Request body

@Test func requestOmitsLocalMetadataAndOptionalEffort() throws {
    var s = Settings(remoteModel: "my-model")
    let history = [Message(role: "user", content: "hi", detail: "local", id: 1, pinned: true, actions: [
        ActivityStep(command: "local command", termux: true, path: "private root", output: "local preview", stopped: false),
    ])]
    let payload = OpenAIProvider.body(s, history)
    let messages = try #require(payload["messages"] as? [[String: Any]])
    #expect(messages[0]["content"] as? String == s.prompt)
    #expect(messages[1] as NSDictionary == ["role": "user", "content": "hi"] as NSDictionary)
    #expect(payload["reasoning_effort"] == nil)
    #expect(payload["max_completion_tokens"] == nil)
    #expect(payload["tools"] == nil)
    #expect(payload["stream"] as? Bool == true)
    s.sendEffort = true
    s.outputLimit = 512
    s.terminalTool = true
    s.stream = false
    s.prompt = ""
    let full = OpenAIProvider.body(s, history)
    #expect(full["reasoning_effort"] as? String == "medium")
    #expect(full["max_completion_tokens"] as? Int == 512)
    #expect(full["stream"] == nil)
    #expect((full["messages"] as? [Any])?.count == 1)
    #expect(((full["tools"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["name"] as? String == "terminal")
}

@Test func toolDefinitionNamesTheShell() throws {
    let p = OpenAIProvider()
    let builtIn = p.tools(termux: false)
    let external = p.tools(termux: true)
    #expect(builtIn.contains("built-in iOS shell") && external.contains("a-Shell"))
    let value = try #require(JSONSerialization.jsonObject(with: Data(builtIn.utf8)) as? [[String: Any]])
    let parameters = (value[0]["function"] as? [String: Any])?["parameters"] as? [String: Any]
    #expect(parameters?["required"] as? [String] == ["command"])
    #expect(parameters?["additionalProperties"] as? Bool == false)
    // serde_json's compact form: sorted keys, no spaces.
    #expect(builtIn.hasPrefix(#"[{"function":{"description":"Run one noninteractive command in "#))
}

// MARK: - Response reading

@Test func mergesStreamFragments() async throws {
    let recorder = Recorder()
    var c = Response.Completion()
    for delta: [String: Any] in [
        ["content": "Тест"],
        ["tool_calls": [["index": 0, "id": "a", "function": ["name": "terminal", "arguments": "{"]]]],
        ["tool_calls": [["index": 0, "function": ["arguments": "}"]]]],
    ] {
        let line = "data: " + JSON.string(["choices": [["delta": delta]]])
        #expect(try await !c.line(Array(line.utf8), recorder.handlers))
    }
    #expect((c.calls[0]?["function"] as? [String: Any])?["arguments"] as? String == "{}")
    #expect(c.calls[0]?["id"] as? String == "a")
    #expect(recorder.events.get == [.delta("Тест")])
    #expect(try await c.line(Array("data: [DONE]".utf8), recorder.handlers))
    #expect(try await !c.line(Array(": keep-alive".utf8), recorder.handlers))
    await #expect(throws: DuskError.generation) {
        try await c.line(Array(#"data: {"error":{"message":"boom"}}"#.utf8), recorder.handlers)
    }
    await #expect(throws: DuskError.invalidCommand) {
        try await c.line(Array(#"data: {"choices":[{"delta":{"tool_calls":[{"index":70000}]}}]}"#.utf8), recorder.handlers)
    }
}

@Test func commandTextValidation() throws {
    func call(_ arguments: String, name: String = "terminal") -> [String: Any] {
        ["function": ["name": name, "arguments": arguments]]
    }
    #expect(try OpenAIProvider.commandText(call(#"{"command":"ls -la\npwd"}"#)) == "ls -la\npwd")
    #expect(throws: DuskError.unknownTool) { try OpenAIProvider.commandText(call(#"{"command":"ls"}"#, name: "shell")) }
    #expect(throws: DuskError.unknownTool) { try OpenAIProvider.commandText(nil) }
    #expect(throws: DuskError.missingCommand) { try OpenAIProvider.commandText(call(#"{"cmd":"ls"}"#)) }
    #expect(throws: DuskError.invalidCommand) { try OpenAIProvider.commandText(call("{")) }
    for bad in ["   ", "ls\u{7}", "ls\r", "echo \u{202E}x", "a\u{200B}b", String(repeating: "x", count: 8193)] {
        #expect(throws: DuskError.invalidCommand) { try OpenAIProvider.commandText(call(JSON.string(["command": bad]))) }
    }
}

// MARK: - Catalog

@Test func catalogAcceptsProviderShapesAndIgnoresOutputCap() {
    for field in ["context_window", "max_model_len", "max_input_tokens", "max_context_length", "context_length"] {
        #expect(OpenAIProvider.modelEntry(["id": "x", field: 16384.0])?.limit == 16384)
    }
    #expect(OpenAIProvider.modelEntry(["id": "x", "context_window": 32000, "max_input_tokens": "16000"])?.limit == 16000)
    #expect(OpenAIProvider.modelEntry(["id": "x", "top_provider": ["context_length": "1000000"]])?.limit == 1_000_000)
    #expect(OpenAIProvider.modelEntry(["id": "x", "max_output_tokens": 2048])?.limit == nil)
    #expect(OpenAIProvider.modelEntry(["id": "x", "context_window": 1.5])?.limit == nil)
    #expect(OpenAIProvider.modelEntry(["id": "x", "context_window": true])?.limit == nil)
    #expect(OpenAIProvider.modelEntry(["id": "  "]) == nil)
    #expect(DefaultContextPlanner().refusedWindow(message: "This model's maximum context length is 8192 tokens") == 8192)
}

@Test func modelsAreSortedUniqueAndValidated() async throws {
    let server = try await FixtureServer { round, request in
        switch round {
        case 0:
            return .json(["data": [["id": "b", "context_length": 8192], ["id": " a "], ["id": "b"], ["id": ""], "junk"]])
        case 1: return .json(["object": "list"])
        default: return .json(["data": []])
        }
    }
    let p = provider()
    let models = try await p.models(endpoint: server.endpoint, key: "secret")
    #expect(models == [ModelInfo(id: "a"), ModelInfo(id: "b", limit: 8192)])
    let first = try #require(server.requests.get.first)
    #expect(first.method == "GET" && first.path == "/v1/models")
    #expect(first.headers["authorization"] == "Bearer secret")
    await expectError("dusk.catalog") { _ = try await p.models(endpoint: server.endpoint, key: "") }
    await expectError("dusk.empty_catalog") { _ = try await p.models(endpoint: server.endpoint, key: "") }
    #expect(server.requests.get[1].headers["authorization"] == nil)
    // Without the test switch plain http is refused before anything is sent.
    await expectError("dusk.invalid_url") { _ = try await OpenAIProvider().models(endpoint: "https://x.org/v1?q=1", key: "") }
    await expectError("dusk.https_required") { _ = try await OpenAIProvider().models(endpoint: "nonsense", key: "") }
}

// MARK: - Conversation

@Test func providerWaitsForReviewAndResumesWithToolResult() async throws {
    let server = try await FixtureServer { round, _ in
        if round == 0 {
            let call: [String: Any] = ["type": "function", "id": "abc",
                                       "function": ["name": "terminal", "arguments": #"{"command":"pwd"}"#]]
            return .json(["choices": [["message": ["tool_calls": [call]]]]])
        }
        return .sse([["choices": [["delta": ["content": "Готово"]]]]])
    }
    let recorder = Recorder { command in
        command.text == "pwd" ? "reviewed" : "unexpected"
    }
    var s = settings(server)
    s.sendEffort = true
    s.outputLimit = 100
    let answer = try await provider().complete(CompletionRequest(settings: s, key: "", history: []), handlers: recorder.handlers)
    #expect(answer == "Готово")
    let requests = server.requests.get
    #expect(requests.count == 2)
    #expect(requests[0].path == "/v1/chat/completions" && requests[0].method == "POST")
    let tools = requests[0].json["tools"] as? [[String: Any]]
    #expect((tools?.first?["function"] as? [String: Any])?["name"] as? String == "terminal")
    #expect(requests[0].json["reasoning_effort"] as? String == "medium")
    #expect(requests[0].json["max_completion_tokens"] as? Int == 100)
    #expect(requests[1].messages.last as NSDictionary? == ["role": "tool", "tool_call_id": "abc", "content": "reviewed"] as NSDictionary)
    let commands = recorder.commands.get
    #expect(commands.count == 1)
    #expect(commands[0].server == s.endpoint && commands[0].timeout == s.commandTimeout && commands[0].step == 1)
    #expect(recorder.events.get == [.delta("Готово")])
}

@Test func twoHundredRoundsOfOrderedBatchesAndStreamFragments() async throws {
    let rounds = 200
    let server = try await FixtureServer { round, _ in
        if round == rounds {
            return .json(["choices": [["message": ["content": "finished"]]]])
        }
        if round % 2 == 0 {
            let first: [String: Any] = ["choices": [["delta": ["tool_calls": [
                ["index": 1, "id": "b", "function": ["name": "terminal", "arguments": #"{"command":""#]],
                ["index": 0, "id": "a", "function": ["name": "terminal", "arguments": #"{"command":""#]],
            ]]]]]
            let last: [String: Any] = ["choices": [["delta": ["tool_calls": [
                ["index": 0, "function": ["arguments": "cmd-\(round * 2 + 1)\"}"]],
                ["index": 1, "function": ["arguments": "cmd-\(round * 2 + 2)\"}"]],
            ]]]]]
            var reply = FixtureReply.sse([first, last])
            reply.pause = 0.001
            return reply
        }
        let calls = (1...2).map { i -> [String: Any] in
            ["type": "function", "id": "a",
             "function": ["name": "terminal", "arguments": JSON.string(["command": "cmd-\(round * 2 + i)"])]]
        }
        return .json(["choices": [["message": ["tool_calls": calls]]]])
    }
    let count = Locked(0)
    let recorder = Recorder { command in
        let n = count.with { $0 += 1; return $0 }
        return command.text == "cmd-\(n)" ? "done-\(n)" : "out of order"
    }
    var s = settings(server)
    s.autoLimit = 2600
    let result = try await provider().complete(CompletionRequest(settings: s, key: "", history: []), handlers: recorder.handlers)
    #expect(result == "finished")
    let commands = recorder.commands.get
    #expect(commands.count == 2 * rounds)
    for (i, command) in commands.enumerated() {
        #expect(command.text == "cmd-\(i + 1)")
        #expect(command.step == Int64(i + 1))
        #expect(command.position == 1 + i % 2)
        #expect(command.batch == 2)
    }
    #expect(Set(commands.map(\.id)).count == commands.count)
    let trims = recorder.events.get.filter { if case .toolWindow = $0 { true } else { false } }
    #expect(!trims.isEmpty)
    let requests = server.requests.get
    #expect(requests.count == rounds + 1)
    for round in 1...rounds {
        let messages = requests[round].messages
        let tail = Array(messages.suffix(3))
        let calls = tail[0]["tool_calls"] as? [[String: Any]] ?? []
        #expect(calls.count == 2)
        for i in 0..<2 {
            #expect(tail[i + 1]["tool_call_id"] as? String == calls[i]["id"] as? String)
            #expect(tail[i + 1]["content"] as? String == "done-\(2 * (round - 1) + i + 1)")
        }
        let ids = messages.filter { $0["role"] as? String == "tool" }.compactMap { $0["tool_call_id"] as? String }
        #expect(Set(ids).count == ids.count)
        #expect(messages.count < 150)
    }
}

@Test func usageMeterAndToolWindowRoundSeparator() async throws {
    let server = try await FixtureServer { round, _ in
        if round == 0 {
            let call: [String: Any] = ["id": "", "function": ["name": "terminal", "arguments": #"{"command":"ls"}"#]]
            return .json(["choices": [["message": ["content": "Looking.", "tool_calls": [call]]]],
                          "usage": ["prompt_tokens": 10, "completion_tokens": 3]])
        }
        return .sse([["choices": [["delta": ["content": "Done"]]]],
                     ["choices": [], "usage": ["prompt_tokens": 20, "completion_tokens": 1]]])
    }
    let recorder = Recorder()
    let answer = try await provider().complete(CompletionRequest(settings: settings(server), key: "k", history: [
        Message(role: "user", content: "list"),
    ]), handlers: recorder.handlers)
    #expect(answer == "Looking.\n\nDone")
    #expect(recorder.events.get == [.meter(input: 10, output: 3), .delta("\n\n"), .delta("Done"), .meter(input: 20, output: 1)])
    // A missing id is repaired before the round is sent back.
    let second = server.requests.get[1].messages
    #expect(second.last?["tool_call_id"] as? String == "dusk_1")
    #expect(server.requests.get[0].headers["authorization"] == "Bearer k")
}

@Test func toolCallsNeedTheTerminalTool() async throws {
    let server = try await FixtureServer { _, _ in
        let call: [String: Any] = ["id": "x", "function": ["name": "terminal", "arguments": #"{"command":"ls"}"#]]
        return .json(["choices": [["message": ["tool_calls": [call]]]]])
    }
    await expectError("dusk.unknown_tool") {
        _ = try await provider().complete(CompletionRequest(settings: settings(server, tool: false), key: "", history: []),
                                          handlers: Recorder().handlers)
    }
}

@Test func errorsMapToDuskCodes() async throws {
    let server = try await FixtureServer { round, _ in
        switch round {
        case 0: return .json(["error": ["message": "This model's maximum context length is 8192 tokens."]], status: 400)
        case 1: return .json(["error": ["message": "bad request"]], status: 422)
        case 2: return .json(["error": "nope"], status: 401)
        case 3: return .json(["choices": [["message": ["content": "  \n"]]]])
        case 4: return FixtureReply(status: 302, chunks: [""], headers: ["Location": "https://example.org/"])
        case 5: return .sse([["choices": [["delta": ["content": "partial"]]]]], done: false)
        case 6: return .sse([["error": ["message": "overloaded"]]])
        default: return .json([:])
        }
    }
    let p = provider()
    let recorder = Recorder()
    let request = CompletionRequest(settings: settings(server), key: "", history: [Message(role: "user", content: "hi")])
    await expectError("dusk.window:8192") { _ = try await p.complete(request, handlers: recorder.handlers) }
    #expect(recorder.events.get == [.window(8192)])
    await expectError("dusk.http:422") { _ = try await p.complete(request, handlers: recorder.handlers) }
    await expectError("dusk.status:401") { _ = try await p.complete(request, handlers: recorder.handlers) }
    await expectError("dusk.empty_response") { _ = try await p.complete(request, handlers: recorder.handlers) }
    await expectError("dusk.status:302") { _ = try await p.complete(request, handlers: recorder.handlers) }
    await expectError("dusk.stream_failed") { _ = try await p.complete(request, handlers: recorder.handlers) }
    await expectError("dusk.generation") { _ = try await p.complete(request, handlers: recorder.handlers) }
    #expect(server.requests.get.count == 7)
    // Plain http without the test switch never leaves the device.
    var plain = request
    plain.settings.endpoint = server.endpoint
    await expectError("dusk.connection") { _ = try await OpenAIProvider().complete(plain, handlers: recorder.handlers) }
    #expect(server.requests.get.count == 7)
    // Nothing listens on a stopped server's port.
    server.stop()
    try await Task.sleep(for: .milliseconds(100))
    await expectError("dusk.connection") { _ = try await p.complete(request, handlers: recorder.handlers) }
}

@Test func slowServerTimesOut() async throws {
    let server = try await FixtureServer { _, _ in
        var reply = FixtureReply.json(["choices": [["message": ["content": "late"]]]])
        reply.delay = 3
        return reply
    }
    var s = settings(server)
    s.timeout = 1
    await expectError("dusk.server_timeout") {
        _ = try await provider().complete(CompletionRequest(settings: s, key: "", history: []), handlers: Recorder().handlers)
    }
}

@Test func cancellingTheTaskStopsAStream() async throws {
    let server = try await FixtureServer { _, _ in
        var reply = FixtureReply.sse((0..<50).map { i in ["choices": [["delta": ["content": "\(i) "]]]] })
        reply.pause = 0.1
        return reply
    }
    let recorder = Recorder()
    let p = provider()
    let s = settings(server)
    let task = Task { try await p.complete(CompletionRequest(settings: s, key: "", history: []), handlers: recorder.handlers) }
    while recorder.events.get.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    task.cancel()
    let started = Date()
    let result = await task.result
    #expect(Date().timeIntervalSince(started) < 2)
    #expect(throws: CancellationError.self) { try result.get() }
    #expect(recorder.events.get.count < 50)
}

@Test func summarizeIsAPlainCall() async throws {
    let server = try await FixtureServer { _, _ in .json(["choices": [["message": ["content": "notes"]]]]) }
    var s = settings(server)
    s.stream = false
    s.terminalTool = false
    let notes = try await provider().summarize(CompletionRequest(settings: s, key: "", history: [Message(role: "user", content: "q")]))
    #expect(notes == "notes")
    let body = try #require(server.requests.get.first).json
    #expect(body["tools"] == nil && body["stream"] == nil)
}

// MARK: - Tool window

@Test func toolWindowDropsOldRoundsAndStopsPastHardLimit() throws {
    let tokens = O200kTokenCounter()
    var request: [String: Any] = ["model": "m", "messages": [["role": "user", "content": "go"]]]
    var window = ToolWindow(request: request, tokens: tokens)
    let s = Settings(autoLimit: 400, outputLimit: 50)
    func round(_ n: Int, words: Int = 40) -> [[String: Any]] {
        [["role": "assistant", "content": "", "tool_calls": [["id": "c\(n)"]]],
         ["role": "tool", "tool_call_id": "c\(n)", "content": String(repeating: "word ", count: words)]]
    }
    var dropped = false
    for n in 0..<6 {
        dropped = try window.push(&request, round(n), s, trimAt: 85) || dropped
    }
    #expect(dropped)
    let messages = request["messages"] as? [[String: Any]] ?? []
    #expect(messages.first?["content"] as? String == "go")
    #expect(messages.count < 13 && (messages.count - 1) % 2 == 0)
    #expect(window.base + window.cost <= 340)
    // With trimming off a large round fails instead.
    var off = window
    #expect(throws: DuskError.resultTooLarge) { try off.push(&request, round(9, words: 400), s, trimAt: 0) || true }
}
