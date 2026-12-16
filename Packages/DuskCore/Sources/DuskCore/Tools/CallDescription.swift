// What a call or a thought is doing, in the model's own words: the optional `description`
// a watched tool call carries ("Find where sessions are created") and the bold title a
// reasoning summary starts a section with (the original's `tools::description`). The text
// is the model's, so it is tidied to one plain line with keys masked before anyone sees it.
import Foundation

public enum CallDescription {
    /// The argument a call says what it does in.
    public static let name = "description"
    /// The most characters shown; the model is asked for 5 to 10 words.
    public static let maxCharacters = 120

    static let about = "What this call does, in 5-10 words, present tense, for the person watching, "
        + "such as \"Find where sessions are created\"."

    /// The optional field of every tool a person watches run. Never required, and the
    /// tool never reads it (`ToolCall.parse` leaves it out of the arguments).
    public static let field = ToolSchema.Field(name, .string(maxBytes: 1024), about: about)
    /// The terminal's: its command runs while the person watches the words.
    public static let terminalField = ToolSchema.Field(
        name, .string(maxBytes: 1024),
        about: about + " Always give it: the person watching reads it while the command runs.")

    /// Whether `schema` takes a call description (one of the two fields above, not a
    /// field of the same name that an MCP tool means otherwise).
    public static func takes(_ schema: ToolSchema) -> Bool {
        guard let field = schema.field(name) else { return false }
        return field == Self.field || field == terminalField
    }

    /// The `description` of a call's arguments JSON, tidied; nil when there is none.
    public static func of(arguments: String?) -> String? {
        guard let arguments, arguments.utf8.count <= ToolCall.maxArgumentBytes,
              let object = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
              let text = object[name] as? String else { return nil }
        return tidy(text)
    }

    /// `text` as one plain line: control and format characters (bidi marks, zero-width
    /// spaces) dropped, whitespace runs one space, keys masked, at most `maxCharacters`
    /// characters then "…". nil when nothing is left.
    public static func tidy(_ text: String) -> String? {
        var plain = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                plain.append(" ")
            } else if ![.control, .format, .surrogate, .privateUse, .unassigned].contains(scalar.properties.generalCategory) {
                plain.append(scalar)
            }
        }
        let line = String(plain).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        let masked = KeyMask.mask(line)
        guard masked.count > maxCharacters else { return masked }
        return String(masked.prefix(maxCharacters)) + "\u{2026}"
    }

    /// The title of a reasoning section when `line` is one: a line that starts with a bold
    /// span ("**Checking the session store**"). nil until the closing `**` has come.
    public static func reasoningTitle(_ line: String) -> String? {
        let trimmed = line.drop(while: \.isWhitespace)
        guard trimmed.hasPrefix("**") else { return nil }
        let inner = trimmed.dropFirst(2)
        guard let end = inner.range(of: "**") else { return nil }
        return tidy(String(inner[..<end.lowerBound]))
    }
}
