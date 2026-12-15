// The master system prompt (Settings › Agent › System prompt) and the order a turn's
// system text is put together in: the user's own words first, the app's notes after them.
import Foundation

/// The system text of a turn.
///
/// The user owns the first part: the master prompt (`Settings.prompt`), the chat's mode and
/// mentioned snippets (`TurnSettings`), the project's instructions and the chat's notes
/// (`ContextPlanner`). The app owns what follows: the chat's folder, the date, the
/// unattended-run note and the task board. Editing the master prompt can change the first
/// part only, so the app's notes, the safety ones among them, are always there and always
/// come last, where the model reads them after anything the user wrote.
public enum SystemPrompt {
    /// The most characters the master prompt may hold.
    public static let maxCharacters = 20_000

    /// The default master prompt, which Reset puts back.
    public static var defaultText: String { Settings.defaultPrompt }

    /// `user` followed by the app's `notes`, blank parts left out, separated by blank lines.
    public static func compose(user: String, notes: [String]) -> String {
        ([user] + notes).filter { !$0.isBlank }.joined(separator: "\n\n")
    }

    /// `dusk.prompt_too_long` past `maxCharacters`.
    public static func validate(_ text: String) throws {
        guard text.count <= maxCharacters else { throw DuskError.promptTooLong }
    }
}
