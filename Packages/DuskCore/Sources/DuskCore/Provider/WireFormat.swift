// How a provider kind spells a chat request and reads its answer. The tool loop, the
// transport and the window handling stay in the provider; a wire only knows the format.
import Foundation

/// One request format. `OpenAIChatWire` is Chat Completions; native Anthropic and Gemini
/// wires come later (PROV-3) behind the same protocol.
protocol WireFormat: Sendable {
    /// Appended to the endpoint for a completion, e.g. "/chat/completions".
    var path: String { get }
    /// The JSON body of the first round; `enclosures` are the attachments by message id,
    /// `tools` what is offered.
    func body(_ settings: Settings, _ history: [Message], _ enclosures: [Int64: [Enclosure]], tools: [ToolSpec]) -> [String: Any]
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

    func body(_ s: Settings, _ history: [Message], _ enclosures: [Int64: [Enclosure]], tools: [ToolSpec]) -> [String: Any] {
        var messages: [[String: Any]] = []
        if !s.prompt.isEmpty {
            messages.append(["role": "system", "content": s.prompt])
        }
        for message in history {
            // A job's message is the app speaking for the user (the original's job mail).
            let role = message.role == Message.job ? "user" : message.role
            messages.append(["role": role, "content": Self.content(message, enclosures[message.id] ?? [])])
        }
        var request: [String: Any] = ["model": s.remoteModel, "messages": messages]
        if s.stream {
            request["stream"] = true
        }
        if !tools.isEmpty {
            request["tools"] = tools.map(\.value)
        }
        if s.outputLimit > 0 {
            request["max_completion_tokens"] = s.outputLimit
        }
        if let effort = Self.effort(s) {
            request["reasoning_effort"] = effort
        }
        return request
    }

    /// A message's `content`: its text, or with attachments an array of parts: one text part
    /// (the text, then text files and notes) and an `image_url` part per picture.
    static func content(_ message: Message, _ enclosures: [Enclosure]) -> Any {
        guard !enclosures.isEmpty else { return message.content }
        var text = message.content.isEmpty ? [] : [message.content]
        var pictures: [[String: Any]] = []
        for enclosure in enclosures {
            switch enclosure {
            case let .image(_, jpeg):
                pictures.append(["type": "image_url",
                                 "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]])
            case let .text(name, path, body):
                text.append(Sources.inline(name: name, path: path, text: body))
            case let .note(line):
                text.append(line)
            }
        }
        guard !pictures.isEmpty else { return text.joined(separator: "\n\n") }
        return [["type": "text", "text": text.joined(separator: "\n\n")]] + pictures
    }

    /// The body carries at least one picture.
    static func hasPictures(_ body: [String: Any]) -> Bool {
        (body["messages"] as? [[String: Any]] ?? []).contains { message in
            (message["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "image_url" } == true
        }
    }

    /// The body with every picture's data left out, for counting its text; and the
    /// pictures' estimated tokens.
    static func withoutPictures(_ body: [String: Any]) -> (body: [String: Any], pictureTokens: Int) {
        var body = body
        var tokens = 0
        body["messages"] = (body["messages"] as? [[String: Any]])?.map { message -> [String: Any] in
            guard let parts = message["content"] as? [[String: Any]] else { return message }
            var message = message
            message["content"] = parts.map { part -> [String: Any] in
                guard part["type"] as? String == "image_url" else { return part }
                // The prepared JPEG is at most 1568 px a side: count it as the largest.
                tokens += ImagePreparer.tokens(width: ImagePreparer.maxEdge, height: ImagePreparer.maxEdge)
                return ["type": "image_url", "image_url": ["url": ""]]
            }
            return message
        }
        return (body, tokens)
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
