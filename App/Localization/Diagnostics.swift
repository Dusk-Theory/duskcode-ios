// Translate only app-defined diagnostics; never rewrite provider content or command output.
import DuskCore
import Foundation

/// String keys of the diagnostics that are not simply "core_" + name.
private let renamed = [
    "short_history": "short_history",
    "invalid_project": "project_unavailable",
    "duplicate_project": "duplicate_project",
]

/// Diagnostics with a "core_<name>" string.
private let core: Set<String> = [
    "invalid_effort", "invalid_zoom", "invalid_timeout", "invalid_limits", "https_required", "invalid_url",
    "model_required", "busy", "empty_message", "no_provider", "context_full", "interrupted", "finished", "stale",
    "cancelled", "stopped", "unavailable", "not_open", "crash", "missing_chat", "empty_title", "too_large",
    "generation", "stream_failed", "server_timeout", "connection", "host_not_found", "refused", "offline", "tls",
    "cleartext", "network", "window", "http", "status", "catalog",
    "empty_catalog", "empty_response", "unknown_tool", "missing_command", "invalid_command", "result_too_large",
    "chat_folder", "invalid_provider", "key_required", "invalid_prompt", "invalid_policy", "invalid_connector",
    "invalid_mcp", "prompt_too_long", "mode_prompt_too_long",
    "node_front_matter", "node_invalid", "node_empty", "node_name", "node_missing", "node_too_large", "node_too_many_files",
    "node_link", "node_path", "node_not_text", "node_archive", "node_taken", "node_built_in",
    "agent_name", "agent_description", "agent_prompt", "agent_tools", "agent_limit",
    "image_too_large", "unreadable_image", "file_too_large", "missing_source", "unsupported_pictures", "missing_artifact",
    "invalid_schedule", "schedule_past", "schedule_interval", "too_many_schedules", "project_required",
]

/// The text to show for an error message: "dusk.…" codes (with their ":" arguments) become
/// localized sentences, anything else is returned unchanged.
func diagnostic(_ message: String) -> String {
    guard message.hasPrefix("dusk.") else { return message }
    let parts = message.dropFirst(5).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    let name = String(parts.first ?? "")
    guard let key = renamed[name] ?? (core.contains(name) ? "core_" + name : nil) else { return message }
    return parts.count > 1 ? uiString(key, table: .diagnostics, String(parts[1])) : uiString(key, table: .diagnostics)
}

/// The line under a message from its `detail` tag (`dusk.stats:…`, `dusk.meter:…`,
/// `dusk.stopped`). Only tags this app wrote are read: Android databases are never opened.
func messageDetail(_ detail: String) -> String {
    if detail.hasPrefix("dusk.meter:") {
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4 { return messageDetail(parts[3]) + "\n" + uiString("reported_usage", table: .diagnostics, parts[1], parts[2]) }
    }
    if detail.hasPrefix("dusk.stats:") {
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4 { return uiString("stats", table: .diagnostics, parts[3], parts[1], parts[2]) }
    }
    return diagnostic(detail)
}
