// Slash commands typed in the composer. They only open the app's own places or start a
// chat: none reaches a shell or the model, and an unknown `/word` is sent as text.
import Foundation

public enum SlashCommand: Equatable, Sendable {
    case new
    case model(String?)
    case effort(String?)
    case context
    case history
    case settings
    case projects
    case rename
    case terminal
    case changes

    /// The names the menu offers, in its order, the common ones first.
    public static let names = ["/new", "/model", "/effort", "/context", "/history", "/settings",
                               "/projects", "/rename", "/terminal", "/changes"]

    /// Longest text read as a command; a longer one is a message that starts with a slash.
    public static let maxLength = 120

    /// The command `text` is, or nil when it is a message (no leading slash, unknown name,
    /// arguments where none are taken, or too long).
    public static func parse(_ text: String) -> SlashCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), trimmed.count <= maxLength, !trimmed.contains("\n") else { return nil }
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let name = words.first, words.count <= 2 else { return nil }
        let argument = words.count == 2 ? words[1] : nil
        switch name.lowercased() {
        case "/model": return .model(argument)
        case "/effort": return .effort(argument?.lowercased())
        default: break
        }
        guard argument == nil else { return nil }
        switch name.lowercased() {
        case "/new": return .new
        case "/context": return .context
        case "/history": return .history
        case "/settings": return .settings
        case "/projects": return .projects
        case "/rename": return .rename
        case "/terminal": return .terminal
        case "/changes": return .changes
        default: return nil
        }
    }

    /// The commands the text may go on to while it is one `/word` being typed.
    public static func matches(_ text: String) -> [String] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace), text.count <= 32 else { return [] }
        let typed = text.lowercased()
        return names.filter { $0.hasPrefix(typed) && $0 != typed }
    }
}
