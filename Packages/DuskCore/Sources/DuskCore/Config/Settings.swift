// The settings record, its defaults and validation. Property names are the JSON keys
// stored in `preferences`; a missing key takes its default.
import Foundation

public struct Settings: Codable, Sendable, Equatable {
    /// One of `Settings.efforts`. Sent as `reasoning_effort` only when `sendEffort` is on.
    public var effort: String
    /// System prompt.
    public var prompt: String
    public var sendEffort: Bool
    /// Keep the API key in the Keychain (Android: Keystore) and reconnect on launch.
    public var rememberProvider: Bool
    /// Base URL of an OpenAI-compatible API, https only, e.g. `https://host/v1`.
    public var endpoint: String
    public var remoteModel: String
    /// Context window in tokens, 0 = unknown.
    public var autoLimit: Int
    /// Where `autoLimit` came from: "" (manual or unknown), "family", "catalog", "server".
    public var limitSource: String
    /// Transcript zoom in percent, 65...200.
    public var zoom: Int
    public var stream: Bool
    /// `max_completion_tokens`, 0 = not sent.
    public var outputLimit: Int
    /// Provider request timeout in seconds, 5...600.
    public var timeout: Int
    /// Default shell when a chat has no project: false = built-in (iOS: ios_system),
    /// true = external (Android: Termux, iOS: a-Shell).
    public var termux: Bool
    /// Offer the `terminal` tool to the model.
    public var terminalTool: Bool
    /// Command timeout in seconds, 1...300.
    public var commandTimeout: Int
    /// Commands per turn before a checkpoint pause, 0 = no checkpoint.
    public var steps: Int
    public var wrapCode: Bool

    public init(effort: String = "medium", prompt: String = Settings.defaultPrompt, sendEffort: Bool = false,
                rememberProvider: Bool = false, endpoint: String = "", remoteModel: String = "",
                autoLimit: Int = 0, limitSource: String = "", zoom: Int = 100, stream: Bool = true,
                outputLimit: Int = 0, timeout: Int = 90, termux: Bool = false, terminalTool: Bool = false,
                commandTimeout: Int = 30, steps: Int = 0, wrapCode: Bool = false) {
        self.effort = effort
        self.prompt = prompt
        self.sendEffort = sendEffort
        self.rememberProvider = rememberProvider
        self.endpoint = endpoint
        self.remoteModel = remoteModel
        self.autoLimit = autoLimit
        self.limitSource = limitSource
        self.zoom = zoom
        self.stream = stream
        self.outputLimit = outputLimit
        self.timeout = timeout
        self.termux = termux
        self.terminalTool = terminalTool
        self.commandTimeout = commandTimeout
        self.steps = steps
        self.wrapCode = wrapCode
    }

    /// Every field is optional in stored JSON (`#[serde(default)]`): a missing key takes its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        effort = try c.decodeIfPresent(String.self, forKey: .effort) ?? d.effort
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? d.prompt
        sendEffort = try c.decodeIfPresent(Bool.self, forKey: .sendEffort) ?? d.sendEffort
        rememberProvider = try c.decodeIfPresent(Bool.self, forKey: .rememberProvider) ?? d.rememberProvider
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? d.endpoint
        remoteModel = try c.decodeIfPresent(String.self, forKey: .remoteModel) ?? d.remoteModel
        autoLimit = try c.decodeIfPresent(Int.self, forKey: .autoLimit) ?? d.autoLimit
        limitSource = try c.decodeIfPresent(String.self, forKey: .limitSource) ?? d.limitSource
        zoom = try c.decodeIfPresent(Int.self, forKey: .zoom) ?? d.zoom
        stream = try c.decodeIfPresent(Bool.self, forKey: .stream) ?? d.stream
        outputLimit = try c.decodeIfPresent(Int.self, forKey: .outputLimit) ?? d.outputLimit
        timeout = try c.decodeIfPresent(Int.self, forKey: .timeout) ?? d.timeout
        termux = try c.decodeIfPresent(Bool.self, forKey: .termux) ?? d.termux
        terminalTool = try c.decodeIfPresent(Bool.self, forKey: .terminalTool) ?? d.terminalTool
        commandTimeout = try c.decodeIfPresent(Int.self, forKey: .commandTimeout) ?? d.commandTimeout
        steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? d.steps
        wrapCode = try c.decodeIfPresent(Bool.self, forKey: .wrapCode) ?? d.wrapCode
    }
}

extension Settings {
    /// The effort stops in slider order. `default` sends no `reasoning_effort`, `off` sends
    /// "none"; the rest go as they are.
    public static let efforts = ["default", "off", "minimal", "low", "medium", "high", "xhigh", "max"]
    public static let defaultEffort = "default"

    public static let defaultPrompt = "Ты Duskcode, помощник разработчика. Отвечай на языке пользователя. Предлагай проверяемые изменения и кратко объясняй код. Не утверждай, что выполнил команды, если у тебя нет доступа к проекту."

    public static let `default` = Settings()

    /// The policy threshold used while no chat policy applies (not stored).
    public static let defaultTrimAt = 85

    /// Throws `DuskError` with the same codes as `Settings::validate`.
    public func validate(remote: Bool) throws {
        guard Settings.efforts.contains(effort) else { throw DuskError.invalidEffort }
        guard (65...200).contains(zoom) else { throw DuskError.invalidZoom }
        guard (5...600).contains(timeout), (1...300).contains(commandTimeout) else { throw DuskError.invalidTimeout }
        guard autoLimit == 0 || outputLimit <= autoLimit, outputLimit >= 0, (0...999_999).contains(steps) else {
            throw DuskError.invalidLimits
        }
        if remote || !endpoint.isEmpty {
            guard let url = URLComponents(string: endpoint), let scheme = url.scheme, !scheme.isEmpty,
                  let host = url.host, !host.isEmpty else {
                throw DuskError.httpsRequired
            }
            guard scheme.lowercased() == "https", (url.user ?? "").isEmpty, url.password == nil,
                  url.query == nil, url.fragment == nil else {
                throw DuskError.invalidURL
            }
            guard !remote || !remoteModel.isBlank else {
                throw DuskError.modelRequired
            }
        }
    }
}
