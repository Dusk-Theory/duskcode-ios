// Translate only app-defined diagnostics;
// never rewrite provider content or command output.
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
    "generation", "stream_failed", "server_timeout", "connection", "window", "http", "status", "catalog",
    "empty_catalog", "empty_response", "unknown_tool", "missing_command", "invalid_command", "result_too_large",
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

// Preserve the metadata already stored by versions through 0.4.
private let oldStats = try? NSRegularExpression(pattern: #"^(.*) · (\d+) симв\. · (\d+) ток\.$"#)

/// The line under a message from its `detail` tag (`dusk.stats:…`, `dusk.meter:…`,
/// `dusk.stopped`, legacy text).
func messageDetail(_ detail: String) -> String {
    if detail.hasPrefix("dusk.meter:") {
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4 { return messageDetail(parts[3]) + "\n" + uiString("reported_usage", table: .diagnostics, parts[1], parts[2]) }
    }
    if detail == "Остановлено" { return uiString("core_stopped", table: .diagnostics) }
    if detail.hasPrefix("dusk.stats:") {
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4 { return uiString("stats", table: .diagnostics, parts[3], parts[1], parts[2]) }
    }
    let text = detail as NSString
    if let match = oldStats?.firstMatch(in: detail, range: NSRange(location: 0, length: text.length)), match.numberOfRanges == 4 {
        return uiString("stats", table: .diagnostics, text.substring(with: match.range(at: 1)), text.substring(with: match.range(at: 2)),
                        text.substring(with: match.range(at: 3)))
    }
    return diagnostic(detail)
}
