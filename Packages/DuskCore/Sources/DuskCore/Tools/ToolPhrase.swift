// What a tool call is doing, said the way a person would say it: "Reading a file" rather
// than `read_file` (the original's `tools::call::phrase`). Each tool has a few ways to say
// it, chosen by the call, so a run of the same tool reads less like a log; the tool's own
// name stays for whoever opens the step. The core picks the string key, the app's Activity
// table holds the words in every language.
import Foundation

public enum ToolPhrase {
    /// The ways to say each tool, as keys of the app's Activity table.
    static let ways: [String: [String]] = [
        TerminalTool.name: ["phrase_terminal_1", "phrase_terminal_2", "phrase_terminal_3"],
        "read_file": ["phrase_read_file_1", "phrase_read_file_2", "phrase_read_file_3"],
        "list_dir": ["phrase_list_dir_1", "phrase_list_dir_2"],
        "search_files": ["phrase_search_files_1", "phrase_search_files_2", "phrase_search_files_3"],
        "edit_file": ["phrase_edit_file_1", "phrase_edit_file_2", "phrase_edit_file_3"],
        "write_file": ["phrase_write_file_1", "phrase_write_file_2"],
        TasksTool.name: ["phrase_tasks_1", "phrase_tasks_2"],
        "web_fetch": ["phrase_web_fetch_1", "phrase_web_fetch_2"],
        "web_search": ["phrase_web_search_1", "phrase_web_search_2"],
        "image_search": ["phrase_image_search_1", "phrase_image_search_2"],
        "display_image": ["phrase_display_image_1"],
        "open_url": ["phrase_open_url_1"],
        LoadSkillTool.name: ["phrase_load_skill_1", "phrase_load_skill_2"],
        AskAgentTool.name: ["phrase_ask_agent_1", "phrase_ask_agent_2", "phrase_ask_agent_3"],
    ]
    /// Any other tool (an MCP server's).
    static let other = "phrase_other"

    /// The key of a phrase for a call of `tool` (nil: the terminal); `seed` picks among its
    /// ways and is the same for one call, live and stored.
    public static func key(tool: String?, seed: String) -> String {
        guard let ways = ways[tool ?? TerminalTool.name] else { return other }
        let pick = seed.utf8.reduce(UInt(0)) { $0 &* 31 &+ UInt($1) }
        return ways[Int(pick % UInt(ways.count))]
    }

    /// The phrase key of a stored step: its line is the seed.
    public static func key(_ step: ActivityStep) -> String {
        key(tool: step.tool, seed: step.command)
    }

    /// The phrase key of a call in flight, the same as its step's once recorded.
    public static func key(_ command: Command) -> String {
        key(tool: command.isTerminal ? nil : command.tool, seed: command.text)
    }
}
