import Foundation

/// A working folder a chat can be attached to. `path` is relative to the workspace root
/// (Documents/workspace). `termux` selects the external shell: on iOS that is a-Shell.
public struct Project: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var name: String
    public var path: String
    public var termux: Bool
    public var note: String

    public init(id: Int64, name: String, path: String, termux: Bool, note: String) {
        self.id = id
        self.name = name
        self.path = path
        self.termux = termux
        self.note = note
    }
}
