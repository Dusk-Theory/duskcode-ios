import Foundation

/// A working folder a chat can be attached to. `path` is relative to the workspace root
/// (Documents/workspace); its commands run in the built-in shell. The store keeps Android's
/// `termux` column but the model has no shell choice (schema v7).
public struct Project: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var name: String
    public var path: String
    public var note: String

    public init(id: Int64, name: String, path: String, note: String) {
        self.id = id
        self.name = name
        self.path = path
        self.note = note
    }
}
