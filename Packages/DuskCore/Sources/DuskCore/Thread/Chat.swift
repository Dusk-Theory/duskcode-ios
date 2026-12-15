import Foundation

/// A chat as the history lists it. Android's JSON has `id`, `title` and `project`; the
/// other keys are iOS-only and may be missing (`pinned` then decodes as false).
public struct Chat: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var title: String
    public var project: Int64?
    /// Kept at the top of the history.
    public var pinned: Bool
    /// Unix milliseconds of its creation or newest message; nil for chats from before v5.
    public var updated: Int64?
    /// Its session folder relative to the workspace ("chats/15_12_2026"), nil until the first
    /// send creates it and for chats that never get one (see `SessionFolder`).
    public var folder: String?

    public init(id: Int64, title: String, project: Int64? = nil, pinned: Bool = false, updated: Int64? = nil,
                folder: String? = nil) {
        self.id = id
        self.title = title
        self.project = project
        self.pinned = pinned
        self.updated = updated
        self.folder = folder
    }

    /// A memory-only chat (`Request.start(temporary: true)`): its id is negative.
    public var temporary: Bool { id < 0 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        project = try c.decodeIfPresent(Int64.self, forKey: .project)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        updated = try c.decodeIfPresent(Int64.self, forKey: .updated)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
    }
}

/// Where a chat keeps its files. Stored in `chats.folder`: NULL, '' or the path.
public enum SessionFolder: Sendable, Equatable {
    /// A chat that had messages before session folders existed: it keeps working in the
    /// workspace root and gets no folder.
    case none
    /// The folder is made at the first send, so empty chats leave nothing on disk.
    case pending
    /// The folder, relative to the workspace for a saved chat.
    case ready(String)
}
