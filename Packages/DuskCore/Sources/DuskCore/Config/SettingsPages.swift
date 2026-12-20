// The settings pages, their groups and the rows on them, in the original's order: Agent,
// Safety, App. Titles are the app's (localized); the core owns the structure, the words
// search finds each row by, and which page owns a field that failed validation.

/// A group of the settings list.
public enum SettingsGroup: String, CaseIterable, Sendable {
    /// What the agent is and works with.
    case agent
    /// What the agent may do and reach.
    case safety
    /// The app itself.
    case app

    public var pages: [SettingsPage] { SettingsPage.allCases.filter { $0.group == self } }
}

/// A page of the settings, in list order.
public enum SettingsPage: String, CaseIterable, Sendable, Identifiable {
    case models, tools, connectors, prompt, modes, chat, skills, agents, scheduled
    case approvals, limits, secrets
    case appearance, language, notifications, usage, logs, setup, licenses

    public var id: String { rawValue }

    public var group: SettingsGroup {
        switch self {
        case .models, .tools, .connectors, .prompt, .modes, .chat, .skills, .agents, .scheduled: .agent
        case .approvals, .limits, .secrets: .safety
        case .appearance, .language, .notifications, .usage, .logs, .setup, .licenses: .app
        }
    }

    public var rows: [SettingRow] { SettingRow.allCases.filter { $0.page == self } }

    /// The page that owns the field a validation error names; nil when none does.
    public static func owner(of error: DuskError) -> SettingsPage? {
        switch error.name {
        case DuskError.invalidEffort.code, DuskError.httpsRequired.code, DuskError.invalidURL.code,
             DuskError.modelRequired.code, DuskError.invalidProvider.code, DuskError.keyRequired.code: .models
        case DuskError.invalidTimeout.code, DuskError.invalidLimits.code: .limits
        case DuskError.invalidZoom.code: .appearance
        case DuskError.invalidPrompt.code: .chat
        case DuskError.promptTooLong.code: .prompt
        case DuskError.modePromptTooLong.code: .modes
        case DuskError.invalidConnector.code, DuskError.invalidMCP.code: .connectors
        default: nil
        }
    }
}

/// One setting, findable by search.
public enum SettingRow: String, CaseIterable, Sendable, Identifiable {
    case providers, defaultModel, effort, stream
    case terminalTool
    case searchBackend, webConnectors
    case systemPrompt
    case defaultMode, modePrompts
    case customModes, snippets, instructions
    case skills, agents
    case scheduledTasks
    case accessMode, steps
    case outputLimit, serverTimeout, commandTimeout, agentsAtWork, window
    case keys
    case textSize, wrapCode, haptics
    case language
    case notifications, notificationSound
    case background
    case setupAgain, integrity
    case logging
    case licenses

    public var id: String { rawValue }

    public var page: SettingsPage {
        switch self {
        case .providers, .defaultModel, .effort, .stream: .models
        case .terminalTool: .tools
        case .searchBackend, .webConnectors: .connectors
        case .systemPrompt: .prompt
        case .defaultMode, .modePrompts: .modes
        case .customModes, .snippets, .instructions: .chat
        case .skills: .skills
        case .agents: .agents
        case .scheduledTasks: .scheduled
        case .accessMode, .steps: .approvals
        case .outputLimit, .serverTimeout, .commandTimeout, .agentsAtWork, .window: .limits
        case .keys: .secrets
        case .textSize, .wrapCode, .haptics: .appearance
        case .language: .language
        case .notifications, .notificationSound: .notifications
        case .background: .usage
        case .setupAgain, .integrity: .setup
        case .logging: .logs
        case .licenses: .licenses
        }
    }

    /// English words people look for the row by, besides its localized title.
    public var keywords: String {
        switch self {
        case .providers: "provider custom api openai compatible endpoint server local connect"
        case .defaultModel: "model default"
        case .effort: "effort reasoning thinking"
        case .stream: "stream streaming"
        case .terminalTool: "terminal tool tools commands shell files read edit write search tasks"
        case .searchBackend: "search web duckduckgo searxng brave key"
        case .webConnectors: "connectors web fetch internet images wikimedia open url links"
        case .systemPrompt: "system prompt master base default instructions reset"
        case .defaultMode: "mode modes default main plan orchestrator team команда new chat"
        case .modePrompts: "mode modes prompt main plan orchestrator team команда shared rules reset"
        case .customModes: "custom modes own instructions"
        case .snippets: "snippets prompts mentions @"
        case .instructions: "agents.md claude.md project instructions"
        case .skills: "skills skill.md load_skill instructions import zip folder workshop"
        case .agents: "agents agent.md ask_agent subagent helper reviewer scout import zip folder"
        case .scheduledTasks: "scheduled schedule tasks timer reminders repeat daily shortcuts siri"
        case .accessMode: "access permissions approve full manual auto bypass"
        case .steps: "steps checkpoint budget commands"
        case .outputLimit: "output tokens limit"
        case .serverTimeout: "timeout server wait"
        case .commandTimeout: "timeout command wait"
        case .agentsAtWork: "agents subagents parallel at once limit slots background"
        case .window: "context window tokens"
        case .keys: "keys secrets tokens keychain api"
        case .textSize: "text size zoom font"
        case .wrapCode: "wrap code lines"
        case .haptics: "haptics vibration feedback taptic touch"
        case .language: "language english russian"
        case .notifications: "notifications alerts"
        case .notificationSound: "sound notifications alerts ring chime"
        case .background: "background battery system usage"
        case .setupAgain: "setup onboarding welcome first run again"
        case .integrity: "jailbreak integrity device modified"
        case .logging: "logs logging diagnostics errors crash report journal"
        case .licenses: "licenses open source third party notices legal copyright credits about"
        }
    }

    /// The row matches every word of `query` in its title or keywords.
    public func matches(_ query: String, title: String) -> Bool {
        let haystack = (title + " " + keywords + " " + page.rawValue).lowercased()
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { haystack.contains($0) }
    }
}
