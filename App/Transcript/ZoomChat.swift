// Pinch to scale the transcript text between 65 and 200 percent, with a short percent
// label; `save` is called when the pinch ends.
import SwiftUI

struct ZoomChat<Content: View>: View {
    let saved: Int
    let save: (Int) -> Void
    let content: () -> Content

    @State private var percent: Double
    /// Percent when the running pinch began; nil between pinches.
    @State private var base: Double?
    @State private var label = false
    @State private var hide: Task<Void, Never>?
    @GestureState private var active = false

    init(saved: Int, save: @escaping (Int) -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.saved = saved
        self.save = save
        self.content = content
        _percent = State(initialValue: Double(saved))
    }

    var body: some View {
        content()
            .environment(\.zoom, CGFloat(percent / 100))
            .environment(\.pinching, base != nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(pinch)
            .overlay(alignment: .top) {
                if label {
                    Text("\(Int(percent.rounded()))%")
                        .font(Dusk.text(15))
                        .monospacedDigit()
                        .foregroundStyle(Dusk.amber)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Dusk.raised, in: Capsule())
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                        .padding(.top, 12)
                        .contentTransition(.numericText())
                        .entrance(.pop)
                        .accessibilityIdentifier("zoom")
                }
            }
            .motion(Motion.snappy, value: label)
            .onChange(of: saved) { _, value in
                if base == nil { percent = Double(value) }
            }
            // Also runs when the system cancels the gesture, where `onEnded` is skipped.
            .onChange(of: active) { _, pinching in
                if !pinching { commit() }
            }
            .accessibilityIdentifier("zoomArea")
    }

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .updating($active) { _, state, _ in state = true }
            .onChanged { value in
                if base == nil {
                    base = percent
                    hide?.cancel()
                    label = true
                }
                let next = (base ?? percent) * Double(value.magnification)
                if next.isFinite { percent = min(200, max(65, next)) }
            }
    }

    private func commit() {
        guard base != nil else { return }
        base = nil
        percent = percent.rounded()
        save(Int(percent))
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { label = false }
        }
    }
}

private struct ZoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

private struct PinchingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Transcript zoom as a factor (1 = 100 %). Text in the transcript multiplies its size by it.
    var zoom: CGFloat {
        get { self[ZoomKey.self] }
        set { self[ZoomKey.self] = newValue }
    }

    /// True during a pinch, so expensive rows can skip work.
    var pinching: Bool {
        get { self[PinchingKey.self] }
        set { self[PinchingKey.self] = newValue }
    }
}
