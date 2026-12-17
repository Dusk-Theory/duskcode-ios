// What a native tool may use while it runs: the chat's folders, what was read in the chat,
// the differ, the chat's task board, the connector and catalog settings and the app's services.
// Built by the engine for each call.
import Foundation

public struct ToolContext: Sendable {
    /// The chat the call belongs to.
    public let chat: Int64
    /// The folders file tools may touch; nil when the chat has neither a project nor a
    /// session folder.
    public let scope: FileScope?
    /// Files read in this chat: an edit or a write of an existing file needs one.
    public let reads: ReadLedger
    public let differ: any Differ
    public let board: TaskBoardAccess
    /// Settings › Connectors as the turn started (search backend, SearXNG server).
    public let connectors: ConnectorSettings
    /// Which skills and agents are on, as the turn started.
    public let catalog: CatalogSettings
    /// Runs an agent within the turn (`ask_agent`).
    public let agents: AgentRunner
    public let services: ToolServices
    public let now: @Sendable () -> Date
    /// The chat runs in Full access: web_fetch may reach plain http, any port and the
    /// user's own network. The file tools learn it from `scope` (`FileScope.isFull`).
    public let fullAccess: Bool
    /// The background jobs (`jobs`); nil where there are none.
    public let jobs: JobBook?

    public init(chat: Int64, scope: FileScope? = nil, reads: ReadLedger = ReadLedger(), differ: any Differ,
                board: TaskBoardAccess = .none, connectors: ConnectorSettings = .default, catalog: CatalogSettings = .default,
                agents: AgentRunner = .none, services: ToolServices = .none, now: @escaping @Sendable () -> Date = { Date() },
                fullAccess: Bool = false, jobs: JobBook? = nil) {
        self.fullAccess = fullAccess
        self.jobs = jobs
        self.chat = chat
        self.scope = scope
        self.reads = reads
        self.differ = differ
        self.board = board
        self.connectors = connectors
        self.catalog = catalog
        self.agents = agents
        self.services = services
        self.now = now
    }

    /// The scope, or a failure for a chat without folders.
    public func folders() throws -> FileScope {
        guard let scope else {
            throw ToolFailure("this chat has no project and no folder; use the terminal or ask the user to attach a project")
        }
        return scope
    }

    /// Unix milliseconds.
    public var stamp: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }
}

/// What the app lends the tools and the engine: the Keychain (the Brave key of web_search),
/// the user's answer to a link the model offers (open_url) and the default access mode.
public struct ToolServices: Sendable {
    public var secrets: any SecretStore
    public var openURL: @Sendable (_ url: URL, _ reason: String?) async -> OpenURLChoice
    /// The access mode of a chat that has not chosen one, as the app keeps it where no
    /// command can change it (a `CommandMode` raw value: "ask", "run" or "bypass"). Read at
    /// each turn and each call, so a narrower default applies at once.
    public var defaultAccess: @Sendable () -> String

    public init(secrets: any SecretStore,
                openURL: @escaping @Sendable (_ url: URL, _ reason: String?) async -> OpenURLChoice,
                defaultAccess: @escaping @Sendable () -> String = { "ask" }) {
        self.secrets = secrets
        self.openURL = openURL
        self.defaultAccess = defaultAccess
    }

    /// No secrets, every link declined, Manual approve (tests, previews).
    public static let none = ToolServices(secrets: MemorySecretStore(), openURL: { _, _ in .declined })
}

/// The chat's task board as the engine keeps it: read it, write it back whole.
public struct TaskBoardAccess: Sendable {
    public var load: @Sendable () async throws -> [AgentTask]
    public var save: @Sendable (_ tasks: [AgentTask]) async throws -> Void

    public init(load: @escaping @Sendable () async throws -> [AgentTask],
                save: @escaping @Sendable (_ tasks: [AgentTask]) async throws -> Void) {
        self.load = load
        self.save = save
    }

    /// No board (tests of other tools).
    public static let none = TaskBoardAccess(load: { [] }, save: { _ in throw ToolFailure("this chat has no task board") })
}
