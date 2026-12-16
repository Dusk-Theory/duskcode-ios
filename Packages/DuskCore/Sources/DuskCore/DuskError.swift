import Foundation

/// An app-defined diagnostic. `code` is the same string the Rust core put in its errors
/// ("dusk.busy", "dusk.window:8192", "dusk.status:401"); the part before the first ":" names
/// the diagnostic and the rest are its arguments. The app translates codes in Diagnostics;
/// text that does not start with "dusk." is shown as it is.
public struct DuskError: Error, Sendable, Equatable, LocalizedError, CustomStringConvertible {
    public let code: String

    public init(_ code: String) { self.code = code }

    public var description: String { code }
    public var errorDescription: String? { code }

    /// The diagnostic name without arguments.
    public var name: String { code.split(separator: ":", maxSplits: 1).first.map(String.init) ?? code }
}

extension DuskError {
    // config.rs
    public static let invalidEffort = DuskError("dusk.invalid_effort")
    public static let invalidZoom = DuskError("dusk.invalid_zoom")
    public static let invalidTimeout = DuskError("dusk.invalid_timeout")
    public static let invalidLimits = DuskError("dusk.invalid_limits")
    public static let httpsRequired = DuskError("dusk.https_required")
    public static let invalidURL = DuskError("dusk.invalid_url")
    public static let modelRequired = DuskError("dusk.model_required")
    // app.rs
    public static let busy = DuskError("dusk.busy")
    public static let emptyMessage = DuskError("dusk.empty_message")
    public static let noProvider = DuskError("dusk.no_provider")
    public static let contextFull = DuskError("dusk.context_full")
    public static let interrupted = DuskError("dusk.interrupted")
    public static let finished = DuskError("dusk.finished")
    public static let stale = DuskError("dusk.stale")
    public static let cancelled = DuskError("dusk.cancelled")
    public static let unavailable = DuskError("dusk.unavailable")
    public static let notOpen = DuskError("dusk.not_open")
    public static let crash = DuskError("dusk.crash")
    // context.rs
    public static let shortHistory = DuskError("dusk.short_history")
    // databases/
    public static let emptyTitle = DuskError("dusk.empty_title")
    public static let invalidProject = DuskError("dusk.invalid_project")
    public static let duplicateProject = DuskError("dusk.duplicate_project")
    /// Stored records failed their integrity check and were reset (`Tampering`).
    public static let tampered = DuskError("dusk.tampered")
    // provider/
    public static let serverTimeout = DuskError("dusk.server_timeout")
    public static let connection = DuskError("dusk.connection")
    /// The server's name did not resolve (DNS): a typo, a VPN or a blocking resolver.
    public static let hostNotFound = DuskError("dusk.host_not_found")
    /// Nothing accepted the connection at the server's address and port.
    public static let refused = DuskError("dusk.refused")
    /// The device has no usable network, or lost it.
    public static let offline = DuskError("dusk.offline")
    /// The TLS handshake or a certificate failed.
    public static let tls = DuskError("dusk.tls")
    /// Plain http to a server that is not marked local, or not on the local network.
    public static let cleartext = DuskError("dusk.cleartext")
    public static let catalog = DuskError("dusk.catalog")
    public static let emptyCatalog = DuskError("dusk.empty_catalog")
    public static let emptyResponse = DuskError("dusk.empty_response")
    public static let unknownTool = DuskError("dusk.unknown_tool")
    public static let missingCommand = DuskError("dusk.missing_command")
    public static let invalidCommand = DuskError("dusk.invalid_command")
    public static let resultTooLarge = DuskError("dusk.result_too_large")
    public static let stopped = DuskError("dusk.stopped")
    public static let generation = DuskError("dusk.generation")
    public static let streamFailed = DuskError("dusk.stream_failed")
    public static let tooLarge = DuskError("dusk.too_large")
    public static let missingChat = DuskError("dusk.missing_chat")
    /// A chat's session folder cannot be made or entered (`ChatFolders`).
    public static let chatFolder = DuskError("dusk.chat_folder")
    // providers and prompts (iOS)
    public static let invalidProvider = DuskError("dusk.invalid_provider")
    public static let keyRequired = DuskError("dusk.key_required")
    public static let invalidPrompt = DuskError("dusk.invalid_prompt")
    /// A master system prompt past `SystemPrompt.maxCharacters`.
    public static let promptTooLong = DuskError("dusk.prompt_too_long")
    /// A mode's own prompt past `ModePrompts.maxCharacters`.
    public static let modePromptTooLong = DuskError("dusk.mode_prompt_too_long")
    public static let invalidPolicy = DuskError("dusk.invalid_policy")
    // attachments and artifacts (iOS)
    /// A picture whose file or canvas is past `ImagePreparer`'s limits.
    public static let imageTooLarge = DuskError("dusk.image_too_large")
    public static let unreadableImage = DuskError("dusk.unreadable_image")
    /// A file past `Attachment.maxBytes`.
    public static let fileTooLarge = DuskError("dusk.file_too_large")
    /// An attachment's file is gone, is a link or is not where its chat keeps files.
    public static let missingSource = DuskError("dusk.missing_source")
    /// The provider refused a request with pictures; the user may send it without them.
    public static let unsupportedPictures = DuskError("dusk.unsupported_pictures")
    /// An artifact path that is not a regular file inside the chat's folder or project.
    public static let missingArtifact = DuskError("dusk.missing_artifact")
    /// Settings › Connectors: a SearXNG URL that cannot be used (`ConnectorSettings.validate`).
    public static let invalidConnector = DuskError("dusk.invalid_connector")
    /// Settings › Connectors: an MCP server that cannot be saved (`MCPServer.validate`), a
    /// name taken by another server, or more than `MCPServer.limit` servers.
    public static let invalidMCP = DuskError("dusk.invalid_mcp")

    // scheduled tasks (iOS)
    /// A blank or overlong prompt or title, or days and times that do not exist (`Timetable`).
    public static let invalidSchedule = DuskError("dusk.invalid_schedule")
    /// A single run whose time has already passed.
    public static let schedulePast = DuskError("dusk.schedule_past")
    /// An interval outside 5 minutes to a week.
    public static let scheduleInterval = DuskError("dusk.schedule_interval")
    /// `Timetable.maxSchedules` already exist.
    public static let tooManySchedules = DuskError("dusk.too_many_schedules")
    /// A scheduled or Shortcuts run needs a saved project (D23), and a chat in it.
    public static let projectRequired = DuskError("dusk.project_required")

    // skills and agents (iOS)
    /// A SKILL.md or AGENT.md that does not start with front matter that reads.
    public static let nodeFrontMatter = DuskError("dusk.node_front_matter")
    /// No description, one past 1024 characters, or a `name` that differs from the folder.
    public static let nodeInvalid = DuskError("dusk.node_invalid")
    /// A node file with front matter and nothing after it.
    public static let nodeEmpty = DuskError("dusk.node_empty")
    /// A name that is not 1 to 64 of a-z, 0-9, - and _.
    public static let nodeName = DuskError("dusk.node_name")
    /// The folder or archive holds no SKILL.md (AGENT.md) at its top.
    public static let nodeMissing = DuskError("dusk.node_missing")
    /// More than `NodeBundle.maxBytes` in all, or a node file past its own limit.
    public static let nodeTooLarge = DuskError("dusk.node_too_large")
    /// More than `NodeBundle.maxFiles` files.
    public static let nodeTooManyFiles = DuskError("dusk.node_too_many_files")
    /// A symbolic link or a special file.
    public static let nodeLink = DuskError("dusk.node_link")
    /// A path that leaves the folder, is absolute or has a part that cannot be a file name.
    public static let nodePath = DuskError("dusk.node_path")
    /// A Markdown file that is not UTF-8 text.
    public static let nodeNotText = DuskError("dusk.node_not_text")
    /// A .zip that cannot be read: damaged, encrypted, ZIP64 or an unsupported method.
    public static let nodeArchive = DuskError("dusk.node_archive")
    /// A skill or agent of that name is already installed, or the name is a built-in one's.
    public static let nodeTaken = DuskError("dusk.node_taken")
    /// Built-in skills and agents are switched, not edited or deleted.
    public static let nodeBuiltIn = DuskError("dusk.node_built_in")
    /// An agent's name that is not 1 to `AgentDraft.maxName` of a-z, 0-9, - and _.
    public static let agentName = DuskError("dusk.agent_name")
    /// An agent without a description, or one past `AgentDraft.maxDescription` or with a
    /// control character.
    public static let agentDescription = DuskError("dusk.agent_description")
    /// An agent without a prompt, or one past `AgentDraft.maxPrompt`.
    public static let agentPrompt = DuskError("dusk.agent_prompt")
    /// A tool name an agent cannot have.
    public static let agentTools = DuskError("dusk.agent_tools")
    /// `CatalogLibrary.maxUserAgents` of the user's agents exist already.
    public static let agentLimit = DuskError("dusk.agent_limit")

    public static func window(_ tokens: Int) -> DuskError { DuskError("dusk.window:\(tokens)") }
    public static func http(_ status: Int) -> DuskError { DuskError("dusk.http:\(status)") }
    public static func status(_ status: Int) -> DuskError { DuskError("dusk.status:\(status)") }
    /// A transport failure without a diagnostic of its own, with its `URLError` code.
    public static func network(_ code: Int) -> DuskError { DuskError("dusk.network:\(code)") }

    /// The server could not be reached: the diagnostics `Transport.map` makes.
    public var isNetwork: Bool {
        ["dusk.server_timeout", "dusk.connection", "dusk.host_not_found", "dusk.refused", "dusk.offline", "dusk.tls",
         "dusk.cleartext", "dusk.network"].contains(name)
    }
}
