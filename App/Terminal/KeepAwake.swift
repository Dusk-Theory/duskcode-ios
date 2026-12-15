// While the user's own command runs, the screen stays on and the app asks for background
// time, so switching away briefly does not stop it. The model's runs have their own
// background task (`AgentRuns`).
import UIKit

@MainActor final class KeepAwake {
    private var task = UIBackgroundTaskIdentifier.invalid
    private var ended = false
    private static var holders = 0

    init() {
        Self.holders += 1
        UIApplication.shared.isIdleTimerDisabled = true
        task = UIApplication.shared.beginBackgroundTask(withName: "Duskcode terminal") { [weak self] in
            self?.endTask()
        }
    }

    /// Let the screen sleep again and give the background time back.
    func end() {
        endTask()
        guard !ended else { return }
        ended = true
        Self.holders -= 1
        if Self.holders == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func endTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
