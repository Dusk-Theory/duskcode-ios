// Port of bridge/src/main/kotlin/dev/duskcode/bridge/Contract.kt and the serde types in
// native/src/{bridge.rs,databases/,changes.rs,markdown.rs,context.rs,provider/mod.rs}.
// Field names and meaning are identical to Android. `Long` is `Int64`, `Int` is `Int`.
//
// JSON: keys are the property names (camelCase). Optional values are omitted when nil on
// encode and accepted as missing or `null` on decode.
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

/// Per-chat context policy. `turns`: 0 = all, -1 = none, n = last n exchanges.
/// `threshold`: 0 = off, otherwise 50...95 percent of the window. See databases/projects.rs.
public struct Policy: Codable, Sendable, Equatable {
    public var turns: Int
    public var threshold: Int
    public var note: String

    public init(turns: Int = 0, threshold: Int = 85, note: String = "") {
        self.turns = turns
        self.threshold = threshold
        self.note = note
    }

    public static let `default` = Policy()
}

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

/// What the app measured around one command. `elapsed` is milliseconds, `code` the exit code
/// (nil when the command did not finish), `changes` the project diff (nil without a project).
public struct Report: Codable, Sendable, Equatable {
    public var elapsed: Int64
    public var code: Int?
    public var changes: Changes?

    public init(elapsed: Int64 = 0, code: Int? = nil, changes: Changes? = nil) {
        self.elapsed = elapsed
        self.code = code
        self.changes = changes
    }
}

/// A finished (or stopped) tool step stored with the user message that started the turn.
/// `output` is capped at 4096 characters by the engine.
public struct ActivityStep: Codable, Sendable, Equatable {
    public var command: String
    public var termux: Bool
    public var path: String
    public var output: String
    public var stopped: Bool
    public var report: Report

    public init(command: String, termux: Bool, path: String, output: String, stopped: Bool, report: Report = Report()) {
        self.command = command
        self.termux = termux
        self.path = path
        self.output = output
        self.stopped = stopped
        self.report = report
    }
}

public struct Chat: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var title: String
    public var project: Int64?

    public init(id: Int64, title: String, project: Int64? = nil) {
        self.id = id
        self.title = title
        self.project = project
    }
}

/// `role` is "user" or "assistant". `detail` is a display-only tag, see Diagnostics
/// (`dusk.stats:<chars>:<tokens>:<model>`, `dusk.meter:<in>:<out>:<rest>`, `dusk.stopped`).
/// `elapsed` is milliseconds, nil for user messages and legacy rows.
public struct Message: Codable, Sendable, Equatable, Identifiable {
    public var role: String
    public var content: String
    public var detail: String
    public var elapsed: Int64?
    public var id: Int64
    public var pinned: Bool
    public var actions: [ActivityStep]

    public init(role: String, content: String, detail: String = "", elapsed: Int64? = nil,
                id: Int64 = 0, pinned: Bool = false, actions: [ActivityStep] = []) {
        self.role = role
        self.content = content
        self.detail = detail
        self.elapsed = elapsed
        self.id = id
        self.pinned = pinned
        self.actions = actions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        detail = try c.decode(String.self, forKey: .detail)
        elapsed = try c.decodeIfPresent(Int64.self, forKey: .elapsed)
        id = try c.decode(Int64.self, forKey: .id)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        actions = try c.decodeIfPresent([ActivityStep].self, forKey: .actions) ?? []
    }
}

public struct MarkdownRun: Codable, Sendable, Equatable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var strike: Bool
    public var code: Bool
    public var link: String?

    public init(text: String, bold: Bool = false, italic: Bool = false, strike: Bool = false,
                code: Bool = false, link: String? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.strike = strike
        self.code = code
        self.link = link
    }
}

/// One display block. `kind` values and the use of each field are defined by
/// native/src/markdown.rs (text, heading, code, list item, rule, table…).
public struct MarkdownBlock: Codable, Sendable, Equatable {
    public var kind: String
    public var runs: [MarkdownRun]
    public var marker: String
    public var indent: Int
    public var quote: Bool
    public var level: Int
    public var language: String
    public var rows: [[[MarkdownRun]]]

    public init(kind: String, runs: [MarkdownRun] = [], marker: String = "", indent: Int = 0,
                quote: Bool = false, level: Int = 0, language: String = "", rows: [[[MarkdownRun]]] = []) {
        self.kind = kind
        self.runs = runs
        self.marker = marker
        self.indent = indent
        self.quote = quote
        self.level = level
        self.language = language
        self.rows = rows
    }
}

/// A terminal command the model asked for and the turn is waiting on.
/// `id` is unique per process; `server` is the endpoint that asked; `timeout` is seconds;
/// `root` is the project path and `message` the user message of the turn (both filled by the
/// engine); `step` counts commands in the turn from 1; `position`/`batch` place it inside
/// one assistant reply with several tool calls.
public struct Command: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var text: String
    public var server: String
    public var termux: Bool
    public var timeout: Int
    public var root: String
    public var message: Int64
    public var step: Int64
    public var position: Int
    public var batch: Int

    public init(id: Int64, text: String, server: String, termux: Bool, timeout: Int, root: String = "",
                message: Int64 = 0, step: Int64 = 1, position: Int = 1, batch: Int = 1) {
        self.id = id
        self.text = text
        self.server = server
        self.termux = termux
        self.timeout = timeout
        self.root = root
        self.message = message
        self.step = step
        self.position = position
        self.batch = batch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        server = try c.decode(String.self, forKey: .server)
        termux = try c.decode(Bool.self, forKey: .termux)
        timeout = try c.decode(Int.self, forKey: .timeout)
        root = try c.decodeIfPresent(String.self, forKey: .root) ?? ""
        message = try c.decodeIfPresent(Int64.self, forKey: .message) ?? 0
        step = try c.decodeIfPresent(Int64.self, forKey: .step) ?? 1
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 1
        batch = try c.decodeIfPresent(Int.self, forKey: .batch) ?? 1
    }
}

/// Token estimate of the next request, by part.
/// `reserve` is the output limit, `omitted` a message count, `pinned` the pinned share of
/// `history`, `live` the tool traffic of the running turn. `mcp` is always 0.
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

/// One entry of the provider's model catalog. `limit` is the context window when the
/// catalog states one.
public struct ModelInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var limit: Int?

    public init(id: String, limit: Int? = nil) {
        self.id = id
        self.limit = limit
    }
}
