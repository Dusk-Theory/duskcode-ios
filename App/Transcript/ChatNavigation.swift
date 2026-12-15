// Where the transcript should go and what it shows as current, shared by the views that
// ask for a jump (message history, the navigator sheet) and the transcript that performs it.
import Observation
import SwiftUI

@MainActor @Observable
final class ChatNavigation {
    static let shared = ChatNavigation()

    /// The message to scroll to; the transcript takes it and sets it back to nil.
    var target: Int64?
    /// The message that flashes after a jump, for 1.2 s.
    private(set) var flash: Int64?
    /// The message at the top of the transcript, for the history's "you are here".
    var visible: Int64?

    @ObservationIgnored private var fade: Task<Void, Never>?

    private init() {}

    /// Scroll the transcript to `message` and flash it. Kept by id, so the jump lands even
    /// when the transcript changes meanwhile.
    func jump(to message: Int64) {
        target = message
        flash = message
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1_200))
            if !Task.isCancelled { self?.flash = nil }
        }
    }
}
