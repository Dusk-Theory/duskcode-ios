import Foundation

/// Token estimate of the next request, by part.
/// `reserve` is the output limit, `omitted` a message count, `pinned` the pinned share of
/// `history`, `live` the tool traffic of the running turn, `mcp` the MCP servers' tool specs
/// (counted apart from the built-in `tools`).
public struct Usage: Codable, Sendable, Equatable {
    public var system: Int
    public var tools: Int
    public var history: Int
    public var mcp: Int
    public var project: Int
    public var note: Int
    public var reserve: Int
    public var omitted: Int
    public var pinned: Int
    public var draft: Int
    public var live: Int

    public init(system: Int = 0, tools: Int = 0, history: Int = 0, mcp: Int = 0, project: Int = 0,
                note: Int = 0, reserve: Int = 0, omitted: Int = 0, pinned: Int = 0, draft: Int = 0, live: Int = 0) {
        self.system = system
        self.tools = tools
        self.history = history
        self.mcp = mcp
        self.project = project
        self.note = note
        self.reserve = reserve
        self.omitted = omitted
        self.pinned = pinned
        self.draft = draft
        self.live = live
    }

    public var total: Int { system + tools + history + mcp + project + note + live + draft }
}
