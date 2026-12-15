import Foundation

/// One changed file. `kind` is "added", "deleted" or "modified"; `patch` is a unified diff.
public struct FileDiff: Codable, Sendable, Equatable {
    public var path: String
    public var kind: String
    public var added: Int
    public var removed: Int
    public var patch: String
    public var truncated: Bool

    public init(path: String, kind: String, added: Int, removed: Int, patch: String, truncated: Bool) {
        self.path = path
        self.kind = kind
        self.added = added
        self.removed = removed
        self.patch = patch
        self.truncated = truncated
    }
}

public struct Changes: Codable, Sendable, Equatable {
    public var files: [FileDiff]
    public var partial: Bool

    public init(files: [FileDiff] = [], partial: Bool = false) {
        self.files = files
        self.partial = partial
    }
}
