// What the setup knows about the device right now. The app reads these from iOS (privacy
// permissions, background refresh) and from the snapshot, again whenever it becomes active,
// since the user may have changed them in Settings.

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

    public init() {}
}
