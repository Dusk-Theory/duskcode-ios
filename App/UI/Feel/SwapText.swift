// One thing taking the place of another in a row (the original's `activity::swap`): the old
// words fade out and rise a little, the new ones come up into their place, and the room
// they take eases from the old width to the new, so what stands after them glides instead
// of stepping. At most one swap runs: what comes meanwhile takes over from where it stands,
// so nothing flashes and nothing queues. Under Reduce Motion the new words simply stand.
import SwiftUI

/// Where a swap stands: pure state, driven by the view's clock and its measurements.
struct SwapState<Value: Equatable> {
    /// How long a swap takes, in seconds.
    static var length: Double { 0.2 }
    /// How far the old value rises and the new one comes up, in points.
    static var travel: CGFloat { 3 }
    /// The old value is gone by this share of the swap, and the new one starts to show a
    /// little before: words in the same place are never both readable at once.
    static var outBy: Double { 0.45 }
    static var inFrom: Double { 0.3 }

    struct Going {
        let was: Value
        /// How strong `was` stood when the swap began: less than whole when it was itself
        /// still coming in.
        let strength: Double
        /// The width the room had when the swap began.
        let width: CGFloat?
        let since: Date
    }

    /// What one frame draws.
    struct Frame {
        /// The old value and how strong it still shows, while it goes.
        var old: (value: Value, strength: Double)?
        /// How strong the new value shows.
        var new: Double = 1
        /// How far the old value has risen, and the new one has yet to come up.
        var risen: CGFloat = 0
        var below: CGFloat = 0
        /// The room's width between the two; nil when it is as wide as what it shows.
        var width: CGFloat?
    }

    private(set) var now: Value
    /// Counts the values shown, so a view can tell one from the next.
    private(set) var serial = 0
    /// The width `now` takes, once laid out.
    private(set) var width: CGFloat?
    private(set) var going: Going?

    init(_ value: Value) {
        now = value
    }

    /// Show `value` from `date` on. `still`: Reduce Motion, so a change simply stands.
    mutating func show(_ value: Value, at date: Date, still: Bool) {
        guard value != now else { return }
        // What stood, or was coming in, goes from the strength and width it has.
        let strength: Double
        let room: CGFloat?
        if let going {
            let t = progress(going, at: date)
            strength = Self.coming(t)
            room = Self.between(going.width, width, t) ?? going.width
        } else {
            strength = 1
            room = width
        }
        going = still ? nil : Going(was: now, strength: strength, width: room, since: date)
        now = value
        serial += 1
        width = nil
    }

    /// The laid-out width of `value`; ignored once another value took its place.
    mutating func measured(_ size: CGFloat, of value: Value) {
        if value == now { width = size }
    }

    /// Forget a swap that has run its course.
    mutating func settle(at date: Date) {
        if let going, progress(going, at: date) >= 1 { self.going = nil }
    }

    /// A swap is under way at `date`: the clock must tick.
    func running(at date: Date) -> Bool {
        going.map { progress($0, at: date) < 1 } ?? false
    }

    func frame(at date: Date) -> Frame {
        guard let going else { return Frame() }
        let t = progress(going, at: date)
        guard t < 1 else { return Frame() }
        let moved = Self.easeOut(t)
        return Frame(old: (going.was, going.strength * (1 - min(max(t / Self.outBy, 0), 1))),
                     new: Self.coming(t),
                     risen: Self.travel * moved,
                     below: Self.travel * (1 - moved),
                     width: Self.between(going.width, width, t) ?? going.width)
    }

    private func progress(_ going: Going, at date: Date) -> Double {
        min(max(date.timeIntervalSince(going.since) / Self.length, 0), 1)
    }

    /// How strong the new value shows at `t` of the swap.
    static func coming(_ t: Double) -> Double {
        easeOut((t - inFrom) / (1 - inFrom))
    }

    static func easeOut(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return 1 - pow(1 - t, 3)
    }

    private static func between(_ from: CGFloat?, _ to: CGFloat?, _ t: Double) -> CGFloat? {
        guard let from, let to else { return nil }
        return from + (to - from) * easeOut(t)
    }
}

/// Words that swap: `content` draws one value (plain text, a shimmer). The room is one line
/// and ends in an ellipsis when the row is too narrow.
struct SwapText<Value: Equatable, Content: View>: View {
    let value: Value
    @ViewBuilder let content: (Value) -> Content

    @State private var swap: SwapState<Value>
    @Environment(\.accessibilityReduceMotion) private var still

    init(_ value: Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value
        self.content = content
        _swap = State(initialValue: SwapState(value))
    }

    var body: some View {
        Group {
            // The clock runs only during a swap; standing words cost nothing.
            if swap.going == nil {
                room(SwapState<Value>.Frame())
            } else {
                TimelineView(.animation) { context in
                    room(swap.frame(at: context.date))
                }
            }
        }
        .background(alignment: .leading) { measure }
        .onChange(of: value) { _, next in
            swap.show(next, at: .now, still: still)
            guard swap.going != nil else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(SwapState<Value>.length + 0.02))
                swap.settle(at: .now)
            }
        }
    }

    private func room(_ frame: SwapState<Value>.Frame) -> some View {
        ZStack(alignment: .leading) {
            content(swap.now)
                .lineLimit(1)
                .opacity(frame.new)
                .offset(y: frame.below)
            if let old = frame.old {
                content(old.value)
                    .lineLimit(1)
                    .opacity(old.strength)
                    .offset(y: -frame.risen)
            }
        }
        .frame(maxWidth: frame.width, alignment: .leading)
        // Clipped at the sides only: the words travel a few points up and down.
        .mask { Rectangle().padding(.vertical, -8) }
    }

    /// The width the new value takes when nothing clips it.
    private var measure: some View {
        let shown = swap.now
        return content(shown)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .id(swap.serial)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
                swap.measured(width, of: shown)
            }
    }
}
