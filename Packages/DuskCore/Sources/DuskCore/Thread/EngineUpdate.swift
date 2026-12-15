import Foundation

/// What `Engine.updates()` delivers. This replaces Android's `Request.Poll`: instead of
/// asking every 75 ms, the UI is told when something changed on its own.
public enum EngineUpdate: Sendable, Equatable {
    /// The running turn moved on: more text, a new or cleared pending command, a new `live`
    /// count. Carries the whole partial text, not a delta, so updates may be dropped or
    /// merged safely. Merge into the current state with `Snapshot.applying(_:)`.
    case progress(TurnProgress)
    /// The running turn ended by itself (answer stored, provider error, interruption). The
    /// snapshot is complete and replaces the UI state; `error` holds the diagnostic of a
    /// failed turn. Not sent for changes made through `execute`, whose return value already
    /// is the new state.
    case snapshot(Snapshot)
}
