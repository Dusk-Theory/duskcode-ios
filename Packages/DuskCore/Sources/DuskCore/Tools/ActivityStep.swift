import Foundation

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
