import Foundation

/// How full the context window is, as the composer's ring shows it: four equal quarters,
/// filled as the share fills, coloured by how full it is (the original's bar/ring.rs).
public struct ContextMeter: Sendable, Equatable {
    public enum Level: Sendable, Equatable {
        case normal, warning, danger
    }

    /// Used share of the window, 0...1; 0 when the window is unknown.
    public let share: Double
    public let used: Int
    /// Window size in tokens, 0 when unknown.
    public let limit: Int

    public init(used: Int, limit: Int) {
        self.used = max(0, used)
        self.limit = max(0, limit)
        share = limit > 0 ? min(1, Double(max(0, used)) / Double(limit)) : 0
    }

    /// How much of each quarter is covered, 0...1 each.
    public var quarters: [Double] {
        (0..<4).map { part in min(1, max(0, share * 4 - Double(part))) }
    }

    /// Danger past 90 %, warning past 70 %.
    public var level: Level {
        share > 0.9 ? .danger : share > 0.7 ? .warning : .normal
    }

    /// Nearly full: time to compact, said before the limit says it.
    public var nearlyFull: Bool { share > 0.85 }

    /// The percent in the ring's middle, digits only, 0...100: 0 for an unknown window, 1 for
    /// a sliver, so a started context never reads as empty.
    public var label: String {
        if limit == 0 { return "0" }
        if share > 0, share < 0.01 { return "1" }
        return String(Int((share * 100).rounded(.down)))
    }
}
