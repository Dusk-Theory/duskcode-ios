// Saved prompts: snippets the user mentions as @name, and modes a chat runs in. What the
// model reads from them is put together in `TurnSettings`.
import Foundation

/// A saved snippet or mode.
public struct Prompt: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Text the user mentions with `@name` in a message.
        case snippet
        /// Instructions a whole chat follows (`Policy.mode`).
        case mode
    }

    public var kind: Kind
    /// `[a-z0-9][a-z0-9_-]{0,31}`: the file name and the `@name`.
    public var name: String
    public var text: String
    /// Modes only: the terminal tool stays on. The built-in plan mode turns it off.
    public var tools: Bool
    /// Shipped with the app; cannot be changed or deleted.
    public var builtIn: Bool

    public init(kind: Kind, name: String, text: String, tools: Bool = true, builtIn: Bool = false) {
        self.kind = kind
        self.name = name
        self.text = text
        self.tools = tools
        self.builtIn = builtIn
    }

    public var id: String { "\(kind.rawValue)/\(name)" }

    /// The most text one prompt holds, in UTF-8 bytes.
    public static let maxBytes = 32 * 1024

    /// A valid file name and `@name`.
    public static func validName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.unicodeScalars.count <= 32 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        return CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains(first)
            && name.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// `dusk.invalid_prompt` for a bad name, blank or overlong text, or a built-in.
    public func validate() throws {
        guard Self.validName(name), !text.isBlank, text.utf8.count <= Self.maxBytes, !builtIn else {
            throw DuskError.invalidPrompt
        }
    }

    /// The modes every install has.
    public static let builtInModes = [
        Prompt(kind: .mode, name: "plan", text: """
        Plan mode: do not change files or run commands. Study the request, ask what is unclear, and answer \
        with a numbered plan of concrete steps, the files involved and how to check the result.
        """, tools: false, builtIn: true),
    ]
}

/// Every snippet and mode, built-ins first, then the saved ones by name.
public struct PromptCatalog: Sendable, Equatable {
    public var snippets: [Prompt]
    public var modes: [Prompt]

    public init(snippets: [Prompt] = [], modes: [Prompt] = Prompt.builtInModes) {
        self.snippets = snippets
        self.modes = modes
    }

    public func mode(_ name: String?) -> Prompt? {
        name.flatMap { name in modes.first { $0.name == name } }
    }

    /// The snippets `text` mentions as `@name`, in the order of their first mention. A
    /// mention starts the text or follows a character that is not a letter, digit or `@`.
    public func mentions(in text: String) -> [Prompt] {
        var found: [Prompt] = []
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            defer { index += 1 }
            guard scalars[index] == "@" else { continue }
            if index > 0, CharacterSet.alphanumerics.contains(scalars[index - 1]) || scalars[index - 1] == "@" { continue }
            var end = index + 1
            while end < scalars.count, "abcdefghijklmnopqrstuvwxyz0123456789_-".unicodeScalars.contains(scalars[end]) { end += 1 }
            let name = String(String.UnicodeScalarView(scalars[(index + 1)..<end]))
            if let snippet = snippets.first(where: { $0.name == name }), !found.contains(snippet) { found.append(snippet) }
            index = end - 1
        }
        return found
    }
}
