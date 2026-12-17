// The settings record, its defaults and validation. Property names are the JSON keys
// stored in `preferences`; a missing key takes its default and an unknown one is ignored,
// such as `termux` (the default shell, from before the built-in shell was the only one).
import Foundation

public struct Settings: Codable, Sendable, Equatable {
    /// One of `Settings.efforts`. Sent as `reasoning_effort` only when `sendEffort` is on.
    public var effort: String
    /// The master system prompt (Settings › Agent › System prompt), at most
    /// `SystemPrompt.maxCharacters`. A turn appends the app's notes after it (`SystemPrompt`).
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
    /// Offer tools to the model at all ("Allow tools"; Android's name, when the terminal was
    /// the only tool). Which ones: every tool of the catalog not in `toolsOff`.
    public var terminalTool: Bool
    /// Command timeout in seconds, 1...`maxCommandTimeout`; a new record has 120.
    public var commandTimeout: Int
    /// Commands per turn before a checkpoint pause, 0 = no checkpoint.
    public var steps: Int
    public var wrapCode: Bool
    /// Saved providers. Changed only through `.saveProvider` and `.forgetProvider`.
    public var profiles: [ProviderProfile]
    /// Id of the active profile, "" without one; `endpoint` and `remoteModel` mirror it.
    public var provider: String
    /// Hosts the user agreed to send chats to (App Review 5.1.2), lowercased.
    public var consented: [String]
    /// Projects whose AGENTS.md / CLAUDE.md is not read.
    public var instructionsOff: [Int64]
    /// Id of the chosen theme in `ThemeCatalog`; an unknown id wears the default.
    public var theme: String
    /// One of `ThemeCatalog.modes`: follow the system's light or dark, or keep the theme.
    public var themeMode: String
    /// Teach the model the `{{tone: label}}` colour labels (`Marks`) in the system prompt.
    public var labels: Bool
    /// Web connectors: tools, search backend and its server (iOS only).
    public var connectors: ConnectorSettings
    /// Names of the tools switched off on Agent › Tools (iOS-only key). A tool added later
    /// is on until switched off.
    public var toolsOff: [String]
    /// Remote MCP servers (iOS-only key). Changed only through the engine's MCP methods,
    /// which keep their keys in the `SecretStore` and record consent for their hosts.
    public var mcp: [MCPServer]
    /// Which skills and agents are on (iOS-only key). Changed only through the engine's
    /// catalog methods, which record the approved fingerprints (`CatalogSettings`).
    public var catalog: CatalogSettings
    /// The mode of a chat that has not chosen one (Settings › Agent › Modes, iOS-only key).
    /// In a turn's settings (`TurnSettings`), the mode that chat runs in; its tools are
    /// the only ones the turn offers (`ToolCatalog.offered`).
    public var mode: ChatMode
    /// The user's own text for a mode, in place of its template (`ModePrompts`), each at
    /// most `ModePrompts.maxCharacters` (iOS-only key). A mode not here uses the template.
    public var modePrompts: [ChatMode: String]
    /// Settings › Notifications › Sound: a turn's alerts ring (iOS-only key, on by default).
    public var notificationSound: Bool
    /// Settings › Limits › Agents at work: subagents running at once in all chats, from
    /// `agentsAtWork` (the original's `max_agents_at_work`, 8 by default; iOS-only key).
    public var maxAgentsAtWork: Int
    /// Which one-time migrations the stored record has had (iOS-only key): a record without
    /// it is 0 and is brought to `Settings.currentRevision` by `migrated()` when the store reads it.
    public var revision: Int

    public init(effort: String = "medium", prompt: String = Settings.defaultPrompt, sendEffort: Bool = false,
                rememberProvider: Bool = false, endpoint: String = "", remoteModel: String = "",
                autoLimit: Int = 0, limitSource: String = "", zoom: Int = 100, stream: Bool = true,
                outputLimit: Int = 0, timeout: Int = 90, terminalTool: Bool = true,
                commandTimeout: Int = 120, steps: Int = 0, wrapCode: Bool = false, profiles: [ProviderProfile] = [],
                provider: String = "", consented: [String] = [], instructionsOff: [Int64] = [],
                theme: String = ThemeCatalog.defaultID, themeMode: String = "system", labels: Bool = true,
                connectors: ConnectorSettings = .default, toolsOff: [String] = [], mcp: [MCPServer] = [],
                catalog: CatalogSettings = .default, mode: ChatMode = .main, modePrompts: [ChatMode: String] = [:],
                notificationSound: Bool = true, maxAgentsAtWork: Int = Settings.defaultAgentsAtWork,
                revision: Int = Settings.currentRevision) {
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
        self.terminalTool = terminalTool
        self.commandTimeout = commandTimeout
        self.steps = steps
        self.wrapCode = wrapCode
        self.profiles = profiles
        self.provider = provider
        self.consented = consented
        self.instructionsOff = instructionsOff
        self.theme = theme
        self.themeMode = themeMode
        self.labels = labels
        self.connectors = connectors
        self.toolsOff = toolsOff
        self.mcp = mcp
        self.catalog = catalog
        self.mode = mode
        self.modePrompts = modePrompts
        self.notificationSound = notificationSound
        self.maxAgentsAtWork = maxAgentsAtWork
        self.revision = revision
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
        terminalTool = try c.decodeIfPresent(Bool.self, forKey: .terminalTool) ?? d.terminalTool
        commandTimeout = try c.decodeIfPresent(Int.self, forKey: .commandTimeout) ?? d.commandTimeout
        steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? d.steps
        wrapCode = try c.decodeIfPresent(Bool.self, forKey: .wrapCode) ?? d.wrapCode
        profiles = try c.decodeIfPresent([ProviderProfile].self, forKey: .profiles) ?? d.profiles
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? d.provider
        consented = try c.decodeIfPresent([String].self, forKey: .consented) ?? d.consented
        instructionsOff = try c.decodeIfPresent([Int64].self, forKey: .instructionsOff) ?? d.instructionsOff
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? d.theme
        themeMode = try c.decodeIfPresent(String.self, forKey: .themeMode) ?? d.themeMode
        labels = try c.decodeIfPresent(Bool.self, forKey: .labels) ?? d.labels
        connectors = (try? c.decodeIfPresent(ConnectorSettings.self, forKey: .connectors)) ?? d.connectors
        toolsOff = try c.decodeIfPresent([String].self, forKey: .toolsOff) ?? d.toolsOff
        mcp = (try? c.decodeIfPresent([MCPServer].self, forKey: .mcp)) ?? d.mcp
        catalog = (try? c.decodeIfPresent(CatalogSettings.self, forKey: .catalog)) ?? d.catalog
        mode = (try? c.decodeIfPresent(ChatMode.self, forKey: .mode)) ?? d.mode
        modePrompts = (try? c.decodeIfPresent([ChatMode: String].self, forKey: .modePrompts)) ?? d.modePrompts
        notificationSound = try c.decodeIfPresent(Bool.self, forKey: .notificationSound) ?? d.notificationSound
        maxAgentsAtWork = try c.decodeIfPresent(Int.self, forKey: .maxAgentsAtWork) ?? d.maxAgentsAtWork
        // Missing means the record predates the marker, not today's default.
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case effort, prompt, sendEffort, rememberProvider, endpoint, remoteModel, autoLimit, limitSource, zoom, stream
        case outputLimit, timeout, terminalTool, commandTimeout, steps, wrapCode
        case profiles, provider, consented, instructionsOff
        case theme, themeMode, labels, toolsOff
        case connectors, mcp, catalog, mode, modePrompts, notificationSound, maxAgentsAtWork, revision
    }

    /// The keys Android knows always; the iOS-only keys only when they hold something, so
    /// a record without them reads the same on both.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(effort, forKey: .effort)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(sendEffort, forKey: .sendEffort)
        try c.encode(rememberProvider, forKey: .rememberProvider)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(remoteModel, forKey: .remoteModel)
        try c.encode(autoLimit, forKey: .autoLimit)
        try c.encode(limitSource, forKey: .limitSource)
        try c.encode(zoom, forKey: .zoom)
        try c.encode(stream, forKey: .stream)
        try c.encode(outputLimit, forKey: .outputLimit)
        try c.encode(timeout, forKey: .timeout)
        try c.encode(terminalTool, forKey: .terminalTool)
        try c.encode(commandTimeout, forKey: .commandTimeout)
        try c.encode(steps, forKey: .steps)
        try c.encode(wrapCode, forKey: .wrapCode)
        if !profiles.isEmpty { try c.encode(profiles, forKey: .profiles) }
        if !provider.isEmpty { try c.encode(provider, forKey: .provider) }
        if !consented.isEmpty { try c.encode(consented, forKey: .consented) }
        if !instructionsOff.isEmpty { try c.encode(instructionsOff, forKey: .instructionsOff) }
        if theme != ThemeCatalog.defaultID { try c.encode(theme, forKey: .theme) }
        if themeMode != "system" { try c.encode(themeMode, forKey: .themeMode) }
        if !labels { try c.encode(labels, forKey: .labels) }
        if connectors != .default { try c.encode(connectors, forKey: .connectors) }
        if !toolsOff.isEmpty { try c.encode(toolsOff, forKey: .toolsOff) }
        if !mcp.isEmpty { try c.encode(mcp, forKey: .mcp) }
        if catalog != .default { try c.encode(catalog, forKey: .catalog) }
        if mode != .main { try c.encode(mode, forKey: .mode) }
        if !modePrompts.isEmpty { try c.encode(modePrompts, forKey: .modePrompts) }
        if !notificationSound { try c.encode(notificationSound, forKey: .notificationSound) }
        if maxAgentsAtWork != Self.defaultAgentsAtWork { try c.encode(maxAgentsAtWork, forKey: .maxAgentsAtWork) }
        if revision > 0 { try c.encode(revision, forKey: .revision) }
    }
}

extension Settings {
    /// The effort stops in slider order. `default` sends no `reasoning_effort`, `off` sends
    /// "none"; the rest go as they are.
    public static let efforts = ["default", "off", "minimal", "low", "medium", "high", "xhigh", "max"]
    public static let defaultEffort = "default"

    public static let defaultPrompt = "Ты Duskcode, помощник разработчика. Отвечай на языке пользователя. Предлагай проверяемые изменения и кратко объясняй код. Не утверждай, что выполнил команды, если у тебя нет доступа к проекту."

    public static let `default` = Settings()

    /// The longest a command may run, in seconds: builds and transfers take a while.
    public static let maxCommandTimeout = 3600

    /// The revision a record written by this version has.
    /// 1: tools are offered by default; a record from before had `terminalTool` false
    /// written by the old default, so it is turned on once.
    public static let currentRevision = 1

    /// The record brought to `Settings.currentRevision`. A choice made after a step stays as it is,
    /// because the step runs only for a record below its revision.
    public func migrated() -> Settings {
        var settings = self
        if settings.revision < 1 { settings.terminalTool = true }
        settings.revision = max(settings.revision, Self.currentRevision)
        return settings
    }

    /// Subagents at work at once: the original's bounds and default.
    public static let agentsAtWork = 1...32
    public static let defaultAgentsAtWork = 8

    /// The policy threshold used while no chat policy applies (not stored).
    public static let defaultTrimAt = 85

    /// Throws `DuskError` with the same codes as `Settings::validate`.
    public func validate(remote: Bool) throws {
        guard Settings.efforts.contains(effort) else { throw DuskError.invalidEffort }
        try SystemPrompt.validate(prompt)
        guard (65...200).contains(zoom) else { throw DuskError.invalidZoom }
        guard (5...600).contains(timeout), (1...Self.maxCommandTimeout).contains(commandTimeout) else { throw DuskError.invalidTimeout }
        guard autoLimit == 0 || outputLimit <= autoLimit, outputLimit >= 0, (0...999_999).contains(steps) else {
            throw DuskError.invalidLimits
        }
        guard Self.agentsAtWork.contains(maxAgentsAtWork) else { throw DuskError.invalidLimits }
        guard profiles.count <= ProviderProfile.limit, consented.count <= 256,
              instructionsOff.count <= 10_000, toolsOff.count <= 64, toolsOff.allSatisfy({ $0.utf8.count <= 64 }) else {
            throw DuskError.invalidLimits
        }
        try connectors.validate()
        guard mcp.count <= MCPServer.limit, Set(mcp.map(\.name)).count == mcp.count, Set(mcp.map(\.id)).count == mcp.count else {
            throw DuskError.invalidMCP
        }
        for server in mcp { try server.validate() }
        try catalog.validate()
        try ModePrompts.validate(modePrompts)
        if remote || !endpoint.isEmpty {
            try Self.checkEndpoint(endpoint, local: profiles.contains { $0.endpoint == endpoint && $0.local })
            guard !remote || !remoteModel.isBlank else {
                throw DuskError.modelRequired
            }
        }
    }

    /// An endpoint the app may send to: https without credentials, query or fragment; plain
    /// http only when `local` and the host is on the user's own network (D4).
    /// `dusk.https_required` without a scheme or host, `dusk.invalid_url` otherwise.
    public static func checkEndpoint(_ endpoint: String, local: Bool) throws {
        guard let url = URLComponents(string: endpoint), let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, !host.isEmpty else {
            throw DuskError.httpsRequired
        }
        let secure = scheme.lowercased() == "https" || scheme.lowercased() == "http" && local && LocalNetwork.isLocal(host: host)
        guard secure, (url.user ?? "").isEmpty, url.password == nil, url.query == nil, url.fragment == nil else {
            throw DuskError.invalidURL
        }
    }

    /// The active profile.
    public var activeProfile: ProviderProfile? { profiles.first { $0.id == provider } }
}
