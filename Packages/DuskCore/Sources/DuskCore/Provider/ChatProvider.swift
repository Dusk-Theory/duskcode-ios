import Foundation

/// One completion call: everything `provider::complete` took, with no hidden state.
public struct CompletionRequest: Sendable, Equatable {
    /// Endpoint, model, stream, effort, limits, timeout, tool switch and command timeout. `prompt` is the full system text (prompt + project and chat notes).
    public var settings: Settings
    /// Bearer key; empty sends no Authorization header.
    public var key: String
    /// Messages to send, oldest first, the new user message last. Only `role` and `content`
    /// leave the device.
    public var history: [Message]
    /// Percent of the window at which old tool rounds are dropped during the turn, 0 = never
    /// (set from the chat policy threshold).
    public var trimAt: Int
    /// What the attachments of history messages add, by message id: pictures as
    /// `image_url` parts, text files and notes after the message's text.
    public var enclosures: [Int64: [Enclosure]]
    /// The tools offered, in order (`ToolCatalog.specs`); empty offers none.
    public var tools: [ToolSpec]

    /// `tools` nil offers the terminal alone when `settings.terminalTool` is on (requests
    /// built without a catalog, such as summaries, which turn the switch off).
    public init(settings: Settings, key: String, history: [Message], trimAt: Int = Settings.defaultTrimAt,
                enclosures: [Int64: [Enclosure]] = [:], tools: [ToolSpec]? = nil) {
        self.settings = settings
        self.key = settings.activeProfile?.endpoint == settings.endpoint && settings.activeProfile?.keyless == true ? "" : key
        self.history = history
        self.trimAt = trimAt
        self.enclosures = enclosures
        self.tools = tools ?? (settings.terminalTool ? [ToolSpec.terminal()] : [])
    }
}

/// What a running completion reports.
public enum CompletionEvent: Sendable, Equatable {
    /// More text of the current reply. A reply that ends in tool calls is a note: its text
    /// goes with its first call (`Command.note`), and the next reply's text starts afresh.
    case delta(String)
    /// The server refused the request and named its real context window.
    case window(Int)
    /// Token usage reported by the server for one round.
    case meter(input: Int, output: Int)
    /// Token cost of the tool rounds now kept in the working window, sent after old rounds
    /// were dropped.
    case toolWindow(Int)
    /// Reasoning text the server streamed beside the answer (`reasoning_content` or
    /// `reasoning`). Not part of the answer; the engine may show it.
    case reasoning(String)
}

/// The engine's side of a completion.
public struct CompletionHandlers: Sendable {
    /// Called in order, awaited before the provider goes on.
    public var event: @Sendable (CompletionEvent) async -> Void
    /// Carry out one tool call and return what the model should read: a terminal command
    /// (`tool` nil) or a native tool call (`tool` and raw `arguments` set, `text` the tool's
    /// name). Suspends until the tool, the user or the command gate answers; throws when the
    /// turn is stopped. `command.root` and `command.message` are left empty by the provider.
    public var ask: @Sendable (Command) async throws -> String
    /// Asked after each round of tool calls: messages that join the turn there, sent to the
    /// model as user messages after the round's results (finished background jobs).
    public var inbox: @Sendable () async -> [String]

    public init(event: @escaping @Sendable (CompletionEvent) async -> Void,
                ask: @escaping @Sendable (Command) async throws -> String,
                inbox: @escaping @Sendable () async -> [String] = { [] }) {
        self.event = event
        self.ask = ask
        self.inbox = inbox
    }

    /// For calls that neither stream to the UI nor use tools (summaries).
    public static let none = CompletionHandlers(event: { _ in }, ask: { _ in throw DuskError.unknownTool })
}

/// OpenAI-compatible Chat Completions client: URLSession, https only, no redirects.
public protocol ChatProvider: Sendable {
    /// POST `{endpoint}/chat/completions` and return the answer: the text of the last
    /// reply, the one without tool calls (the last note when that reply has no text).
    ///
    /// - Body as in `body()`: optional system message, history, `stream`, `tools` from
    ///   `request.tools` when there are any, `max_completion_tokens` when `outputLimit > 0`, `reasoning_effort`
    ///   when `sendEffort`.
    /// - Reads SSE or a plain JSON reply (`response::read`), reporting `.delta` and `.meter`.
    /// - Tool loop as in `converse()`: validate the whole batch of calls (every name among
    ///   `request.tools`, else `dusk.unknown_tool`; `terminal` through `command_text`, native
    ///   arguments capped at `ToolCall.maxArgumentBytes`; nothing runs when one fails), repair missing or repeated call ids, ask for each command in
    ///   order through `handlers.ask` with `step`/`position`/`batch` set and a process-unique
    ///   `Command.id`, append the results and call again. `ToolWindow` drops the oldest
    ///   rounds past `trimAt` and fails with `dusk.result_too_large` past the hard limit.
    /// - Errors: the transport's (`Transport.map`: `dusk.server_timeout`, `dusk.host_not_found`,
    ///   `dusk.refused`, `dusk.offline`, `dusk.tls`, `dusk.cleartext`, `dusk.network:<code>`,
    ///   `dusk.connection`), `dusk.window:<n>` (after
    ///   `.window(n)`), `dusk.http:<status>` for 400/413/422, `dusk.status:<status>`,
    ///   `dusk.empty_response`, `dusk.unknown_tool`, `dusk.missing_command`,
    ///   `dusk.invalid_command` and the ones from response.rs. A request with pictures
    ///   refused with 400/413/422 fails with `dusk.unsupported_pictures`.
    /// - Cancelling the calling task stops the request.
    func complete(_ request: CompletionRequest, handlers: CompletionHandlers) async throws -> String

    /// GET `{endpoint}/models` with a 15 s timeout: ids trimmed, sorted and unique, each with
    /// the first context window found (`model_entry`). Validates the endpoint first.
    /// `dusk.catalog` when there is no `data` array, `dusk.empty_catalog` when it is empty.
    func models(endpoint: String, key: String) async throws -> [ModelInfo]
    func models(endpoint: String, key: String, proxies: [String]) async throws -> [ModelInfo]

    /// The `tools` array of the request as compact JSON, for token estimates
    /// (`provider::tools`).
    func tools() -> String
}

extension ChatProvider {
    public func models(endpoint: String, key: String, proxies: [String]) async throws -> [ModelInfo] {
        guard proxies.isEmpty else { throw DuskError.invalidProvider }
        return try await models(endpoint: endpoint, key: key)
    }

    /// A tool-free, non-streaming call, as `dispatch` makes for `Summarize`. Build the
    /// request with `ContextPlanner.summaryInput`.
    public func summarize(_ request: CompletionRequest) async throws -> String {
        try await complete(request, handlers: .none)
    }
}
