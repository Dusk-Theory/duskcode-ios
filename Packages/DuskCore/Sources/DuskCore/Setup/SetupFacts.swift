// What the setup knows about the device right now. The app reads these from iOS (privacy
// permissions, installed apps, the a-Shell probe) and from the snapshot, again whenever it
// becomes active, since the user may have changed them in Settings or another app.

/// The facts the setup pages decide by.
public struct SetupFacts: Equatable, Sendable {
    /// A privacy permission as iOS reports it.
    public enum Permission: String, Equatable, Sendable {
        /// iOS has not asked yet; asking shows the system prompt.
        case notAsked
        case allowed
        /// Denied or restricted: only the Settings app can change it.
        case denied
    }

    /// A provider is saved and selected.
    public var connected = false
    /// The model may run terminal commands.
    public var toolsEnabled = false
    public var notifications = Permission.notAsked
    public var camera = Permission.notAsked
    /// The device has a camera (not every iPad model or simulator does).
    public var hasCamera = true
    /// Background App Refresh; `notAsked` while unknown.
    public var background = Permission.notAsked
    /// Commands run in a-Shell by default.
    public var wantsAShell = false
    public var aShell = AShellFacts()

    public init() {}
}

/// What the a-Shell round trip needs and what the last probe said.
public struct AShellFacts: Equatable, Sendable {
    /// One thing a-Shell needs before commands can run there.
    public enum Part: String, CaseIterable, Sendable, Identifiable {
        /// a-Shell itself, from the App Store.
        case app
        /// The Shortcuts app (it can be deleted).
        case shortcuts
        /// The Duskcode Shortcut that hands commands to a-Shell.
        case shortcut
        /// a-Shell's bookmark of Duskcode's workspace folder.
        case bookmark

        public var id: String { rawValue }
    }

    /// The state of one part as far as anything can tell.
    public enum State: Equatable, Sendable {
        case ok
        case missing
        /// Only a probe can tell, and none has said yet.
        case unknown
    }

    public var installed = false
    public var shortcutsInstalled = false
    /// The last probe's verdict this session; nil before any.
    public var verdict: ProbeVerdict?

    public init(installed: Bool = false, shortcutsInstalled: Bool = false, verdict: ProbeVerdict? = nil) {
        self.installed = installed
        self.shortcutsInstalled = shortcutsInstalled
        self.verdict = verdict
    }

    /// Commands can run in a-Shell: both apps are there and a probe went through.
    public var ready: Bool { installed && shortcutsInstalled && verdict == .ready }

    /// The state of `part`. The Shortcut counts as working once the probe got as far as
    /// a-Shell; the bookmark only once the probe's script ran in the workspace.
    public func state(_ part: Part) -> State {
        switch part {
        case .app: return installed ? .ok : .missing
        case .shortcuts: return shortcutsInstalled ? .ok : .missing
        case .shortcut:
            switch verdict {
            case .ready, .bookmarkMissing, .wrongOutput: return .ok
            case .shortcutFailed: return .missing
            default: return .unknown
            }
        case .bookmark:
            switch verdict {
            case .ready: return .ok
            case .bookmarkMissing: return .missing
            default: return .unknown
            }
        }
    }
}
