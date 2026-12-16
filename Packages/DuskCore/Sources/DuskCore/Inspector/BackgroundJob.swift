// The slot of the side panel's Jobs module. Nothing makes jobs yet: the background shell
// jobs lane fills `InspectorContent(jobs:)` from its own state, and the module shows once
// the list is not empty.

/// One background shell job of a chat, as the side panel lists it.
public struct BackgroundJob: Sendable, Equatable, Identifiable {
    public var id: String
    /// The command line the job runs.
    public var command: String
    public var running: Bool
    /// The exit code once it ended; nil while it runs or when it was stopped.
    public var exitCode: Int?
    /// Unix milliseconds of its start.
    public var started: Int64

    public init(id: String, command: String, running: Bool, exitCode: Int? = nil, started: Int64) {
        self.id = id
        self.command = command
        self.running = running
        self.exitCode = exitCode
        self.started = started
    }
}
