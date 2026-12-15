// The a-Shell probe: Duskcode runs one harmless command through the same Shortcut round
// trip as every command and reads where it stopped. The app opens the Shortcut and watches
// the callback and the files; this decides what they mean, as soon as they mean something,
// so a missing Shortcut or bookmark is reported without waiting for the timeout.
//
// The callback counts only with the probe's random token (checked by the app, in constant
// time); the script prints a second random value that must come back unchanged, so output
// left by another run cannot pass for this one.

/// What the probe found.
public enum ProbeVerdict: Equatable, Sendable {
    /// The command ran in the workspace and printed what it was given.
    case ready
    /// a-Shell is not installed.
    case aShellMissing
    /// The Shortcuts app is not installed.
    case shortcutsMissing
    /// Shortcuts reported an error, most often that no Shortcut has the configured name.
    /// The text is Shortcuts' own message, possibly empty.
    case shortcutFailed(String)
    /// The Shortcut came back but the script never ran in the workspace: a-Shell has no
    /// `duskcode` bookmark of it, or one of another folder.
    case bookmarkMissing
    /// The script ran but its output or exit status is not what it was given.
    case wrongOutput
    /// The user cancelled the Shortcut.
    case cancelled
    /// Nothing came back in time.
    case timedOut

    /// How long the files may lag behind the callback before the bookmark is blamed.
    public static let grace = 3.0
    /// How long to wait in all: switching to Shortcuts, a-Shell and back.
    public static let timeout = 60.0

    /// What the probe has seen so far.
    public struct Observation: Equatable, Sendable {
        /// The Shortcut's callback, nil before any.
        public var callback: Callback?
        /// Seconds since the callback arrived.
        public var sinceCallback = 0.0
        /// The script's exit status, once its status file exists.
        public var exitStatus: Int32?
        /// The script printed the value it was given.
        public var outputMatches = false
        /// Seconds since the probe started.
        public var elapsed = 0.0

        public init(callback: Callback? = nil, sinceCallback: Double = 0, exitStatus: Int32? = nil,
                    outputMatches: Bool = false, elapsed: Double = 0) {
            self.callback = callback
            self.sinceCallback = sinceCallback
            self.exitStatus = exitStatus
            self.outputMatches = outputMatches
            self.elapsed = elapsed
        }
    }

    /// The Shortcut's x-callback result.
    public enum Callback: Equatable, Sendable {
        case finished
        case failed(String)
        case cancelled
    }

    /// The verdict `seen` supports, or nil to keep waiting. A status file wins over any
    /// callback: the script ran, whatever Shortcuts says afterwards.
    public static func judge(_ seen: Observation) -> ProbeVerdict? {
        if let status = seen.exitStatus { return status == 0 && seen.outputMatches ? .ready : .wrongOutput }
        switch seen.callback {
        case let .failed(message): return .shortcutFailed(message)
        case .cancelled: return .cancelled
        case .finished where seen.sinceCallback >= grace: return .bookmarkMissing
        case .finished, nil: break
        }
        return seen.elapsed >= timeout ? .timedOut : nil
    }
}
