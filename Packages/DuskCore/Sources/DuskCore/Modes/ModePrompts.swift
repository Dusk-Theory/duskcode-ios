// The prompt of each mode: the template the app ships (`BuiltInModes/<mode>.md`, adapted
// from the original's resources/modes and internal/ROOT.md) or the user's own text from
// Settings › Agent › Modes. Either may hold a `{shared_rules}` line, which stands for the
// rules every mode shares (`BuiltInModes/shared.md`), so they are written once. The text
// lives in the sealed settings, never in a file the shell could rewrite.
import Foundation

public enum ModePrompts {
    /// The most characters of a mode's own text, as for the master prompt.
    public static let maxCharacters = SystemPrompt.maxCharacters
    /// The line that stands for the shared rules.
    public static let sharedLine = "{shared_rules}"

    /// The template of `mode`, as Reset puts it back.
    public static func template(_ mode: ChatMode) -> String {
        resource(mode.rawValue)
    }

    /// What a chat in `mode` is told: the user's text for it when there is one, else the
    /// template, with the shared rules in place of their line. A blank text tells nothing.
    public static func text(_ mode: ChatMode, overrides: [ChatMode: String]) -> String {
        let written = overrides[mode] ?? template(mode)
        guard written.split(whereSeparator: \.isNewline).contains(where: { $0.trimmingCharacters(in: .whitespaces) == sharedLine })
        else { return written.trimmingCharacters(in: .whitespacesAndNewlines) }
        let shared = resource("shared").trimmingCharacters(in: .whitespacesAndNewlines)
        return written.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) == sharedLine ? shared : String($0) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `dusk.mode_prompt_too_long` for a text past `maxCharacters`.
    public static func validate(_ overrides: [ChatMode: String]) throws {
        guard overrides.values.allSatisfy({ $0.count <= maxCharacters }) else { throw DuskError.modePromptTooLong }
    }

    /// The folder of the shipped prompts in the package's resources.
    static var folder: URL? { Bundle.module.url(forResource: "BuiltInModes", withExtension: nil) }

    /// The shipped prompts by name, read once.
    private static let shipped: [String: String] = Dictionary(uniqueKeysWithValues: (ChatMode.allCases.map(\.rawValue) + ["shared"])
        .map { name in (name, folder.flatMap { try? String(contentsOf: $0.appending(path: name + ".md"), encoding: .utf8) } ?? "") })

    /// A shipped prompt; "" if the package lacks it (the tests check it does not).
    private static func resource(_ name: String) -> String {
        shipped[name] ?? ""
    }
}
