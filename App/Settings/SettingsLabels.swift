// What the settings list shows for each group, page and row: titles and icons.
import DuskCore

extension SettingsGroup {
    var title: String {
        switch self {
        case .agent: uiString("group_agent", table: .settings)
        case .safety: uiString("group_safety", table: .settings)
        case .app: uiString("group_app", table: .settings)
        }
    }
}

extension SettingsPage {
    var title: String {
        switch self {
        case .models: uiString("page_models", table: .settings)
        case .tools: uiString("page_tools", table: .settings)
        case .connectors: uiString("page_connectors", table: .connectors)
        case .prompt: uiString("system_prompt", table: .settings)
        case .modes: uiString("page_modes", table: .modes)
        case .chat: uiString("page_chat", table: .settings)
        case .skills: uiString("skills", table: .catalog)
        case .agents: uiString("agents", table: .catalog)
        case .scheduled: uiString("scheduled", table: .scheduled)
        case .approvals: uiString("page_approvals", table: .settings)
        case .limits: uiString("limits", table: .settings)
        case .secrets: uiString("page_secrets", table: .settings)
        case .appearance: uiString("appearance", table: .settings)
        case .language: uiString("language", table: .settings)
        case .notifications: uiString("page_notifications", table: .settings)
        case .usage: uiString("page_usage", table: .settings)
        case .setup: uiString("page_setup", table: .setup)
        case .logs: uiString("page_logs", table: .logs)
        case .licenses: uiString("page_licenses", table: .settings)
        }
    }

    var icon: String {
        switch self {
        case .models: "cpu"
        case .tools: "terminal_window"
        case .connectors: "cloud"
        case .prompt: "note_pencil"
        case .modes: "list"
        case .chat: "pencil"
        case .skills: "folder"
        case .agents: "fork"
        case .scheduled: "clock"
        case .approvals: "check"
        case .limits: "gauge"
        case .secrets: "copy_simple"
        case .appearance: "magnifying_glass"
        case .language: "globe"
        case .notifications: "play"
        case .usage: "gear_six"
        case .setup: "play"
        case .logs: "list"
        case .licenses: "note_pencil"
        }
    }
}

extension SettingRow {
    var title: String {
        switch self {
        case .providers: uiString("providers", table: .settings)
        case .defaultModel: uiString("default_model", table: .settings)
        case .effort: uiString("reasoning_effort", table: .settings)
        case .stream: uiString("stream", table: .settings)
        case .terminalTool: uiString("allow_tools", table: .settings)
        case .searchBackend: uiString("search_backend", table: .connectors)
        case .webConnectors: uiString("web_connectors", table: .connectors)
        case .systemPrompt: uiString("system_prompt", table: .settings)
        case .defaultMode: uiString("default_mode", table: .modes)
        case .modePrompts: uiString("mode_prompts", table: .modes)
        case .customModes: uiString("modes", table: .settings)
        case .snippets: uiString("snippets", table: .settings)
        case .instructions: uiString("instructions_files", table: .settings)
        case .skills: uiString("skills", table: .catalog)
        case .agents: uiString("agents", table: .catalog)
        case .scheduledTasks: uiString("scheduled_tasks", table: .scheduled)
        case .accessMode: uiString("default_access", table: .settings)
        case .steps: uiString("command_budget", table: .settings)
        case .outputLimit: uiString("output_limit", table: .settings)
        case .serverTimeout: uiString("server_timeout", table: .settings)
        case .commandTimeout: uiString("command_timeout", table: .settings)
        case .agentsAtWork: uiString("agents_limit", table: .settings)
        case .window: uiString("context_window", table: .settings)
        case .keys: uiString("stored_keys", table: .settings)
        case .textSize: uiString("text_size", table: .settings)
        case .wrapCode: uiString("wrap", table: .settings)
        case .haptics: uiString("haptics", table: .settings)
        case .language: uiString("language", table: .settings)
        case .notifications: uiString("agent_channel_title", table: .settings)
        case .notificationSound: uiString("notification_sound", table: .settings)
        case .background: uiString("agent_battery", table: .settings)
        case .setupAgain: uiString("setup_again", table: .setup)
        case .integrity: uiString("integrity", table: .setup)
        case .logging: uiString("logs_row", table: .logs)
        case .licenses: uiString("page_licenses", table: .settings)
        }
    }
}
