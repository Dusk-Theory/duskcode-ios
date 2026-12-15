// How a provider kind spells a chat request and reads its answer. The tool loop, the
// transport and the window handling stay in the provider; a wire only knows the format.
import Foundation

/// One request format. `OpenAIChatWire` is Chat Completions; native Anthropic and Gemini
/// wires come later (PROV-3) behind the same protocol.
protocol WireFormat: Sendable {
    /// Appended to the endpoint for a completion, e.g. "/chat/completions".
    var path: String { get }
    /// The JSON body of the first round.
    func body(_ settings: Settings, _ history: [Message]) -> [String: Any]
    /// One round's answer from the response bytes, reporting deltas through `handlers`.
    func read(_ bytes: URLSession.AsyncBytes, _ response: HTTPURLResponse,
              _ handlers: CompletionHandlers) async throws -> Response.Completion
    /// The same body without the reasoning effort; nil when it carries none.
    func withoutEffort(_ body: [String: Any]) -> [String: Any]?
    /// The server refused the request because of the effort parameter (`status` 400/422
    /// with this error `message`).
    func refusesEffort(status: Int, message: String) -> Bool
}

/// Chat Completions: the format every OpenAI-compatible server speaks.
struct OpenAIChatWire: WireFormat {
    var path: String { "/chat/completions" }

    func body(_ s: Settings, _ history: [Message]) -> [String: Any] {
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
            request["tools"] = OpenAIProvider.toolsValue(termux: s.termux)
        }
        if s.outputLimit > 0 {
            request["max_completion_tokens"] = s.outputLimit
        }
        if let effort = Self.effort(s) {
            request["reasoning_effort"] = effort
        }
        return request
    }

    /// The `reasoning_effort` value: none for the Default stop or with effort off in the
    /// settings, "none" for the Off stop, else the level as it is.
    static func effort(_ s: Settings) -> String? {
        guard s.sendEffort, s.effort != Settings.defaultEffort else { return nil }
        return s.effort == "off" ? "none" : s.effort
    }

    func read(_ bytes: URLSession.AsyncBytes, _ response: HTTPURLResponse,
              _ handlers: CompletionHandlers) async throws -> Response.Completion {
        try await Response.read(bytes, response, handlers)
    }

    func withoutEffort(_ body: [String: Any]) -> [String: Any]? {
        guard body["reasoning_effort"] != nil else { return nil }
        var body = body
        body["reasoning_effort"] = nil
        return body
    }

    func refusesEffort(status: Int, message: String) -> Bool {
        guard status == 400 || status == 422 else { return false }
        let text = message.lowercased()
        return text.contains("reasoning_effort") || text.contains("reasoning effort") || text.contains("reasoning.effort")
    }
}
