import Foundation

/// Per-chat context policy. `turns`: 0 = all, -1 = none, n = last n exchanges.
/// `threshold`: 0 = off, otherwise 50...95 percent of the window. See databases/projects.rs.
///
/// The optional fields are this chat's choices over the global defaults; nil follows the
/// default. They are iOS-only and omitted from the JSON when nil.
public struct Policy: Codable, Sendable, Equatable {
    public var turns: Int
    public var threshold: Int
    public var note: String
    /// Provider profile id (`ProviderProfile.id`).
    public var provider: String?
    public var model: String?
    /// One of `Settings.efforts`.
    public var effort: String?
    /// Command access mode, `CommandMode` raw value ("ask", "run", "bypass").
    public var access: String?
    /// Name of the user's own prompt mode (`PromptCatalog.modes`), added to the chat's
    /// `chatMode`.
    public var mode: String?
    /// The chat's mode; nil follows `Settings.mode` (`effectiveMode(default:)`).
    public var chatMode: ChatMode?

    public init(turns: Int = 0, threshold: Int = 85, note: String = "", provider: String? = nil, model: String? = nil,
                effort: String? = nil, access: String? = nil, mode: String? = nil, chatMode: ChatMode? = nil) {
        self.turns = turns
        self.threshold = threshold
        self.note = note
        self.provider = provider
        self.model = model
        self.effort = effort
        self.access = access
        self.mode = mode
        self.chatMode = chatMode
    }

    public static let `default` = Policy()

    /// turns -1...10000, threshold 0 or 50...95, the note at most `Limits.noteCharacters`
    /// characters (`dusk.invalid_limits` otherwise).
    public var isValid: Bool {
        (-1...10000).contains(turns) && (threshold == 0 || (50...95).contains(threshold))
            && note.count <= Limits.noteCharacters
    }

    /// The access modes a chat may choose.
    public static let accessModes = ["ask", "run", "bypass"]

    /// `dusk.invalid_policy` for an unknown effort or access mode or an overlong choice.
    /// The context fields are checked by the store (`ChatStore.setPolicy`).
    public func validate() throws {
        let fits = [provider, model, mode].allSatisfy { ($0?.count ?? 0) <= 256 }
        guard fits, effort.map(Settings.efforts.contains) ?? true, access.map(Self.accessModes.contains) ?? true else {
            throw DuskError.invalidPolicy
        }
    }
}
