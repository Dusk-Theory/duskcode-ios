import Foundation
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

/// The system's progress UI for a run on iOS 26 (`BGContinuedProcessingTask`), shown in the
/// Dynamic Island and on the Lock Screen.
///
/// The system keeps that UI until the app says the work is over, so every way a run ends
/// must end it here: the attached task is completed, and a request the system has not
/// launched yet is cancelled. A task that arrives with no run waiting for it, or after its
/// run ended, is completed at once.
@MainActor
final class ContinuedRun {
    static let identifier = "dev.duskcode.ios.agent"

    /// The run the launch handler gives the task to. One app, one run at a time.
    private static weak var owner: ContinuedRun?
    private static var registered = false

    /// The launched task, as a `ContinuedTask`.
    private var task: AnyObject?
    /// Submitted, not launched yet.
    private var pending = false
    private var expire: (() -> Void)?

    /// Whether the system holds the run, so the app need not post its own progress.
    var holds: Bool { task != nil }

    /// Ask the system to show and keep the run. `expire` runs when the system ends it early.
    func start(title: String, subtitle: String, expire: @escaping () -> Void) {
        end(success: true)
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), Self.register() else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        guard (try? BGTaskScheduler.shared.submit(request)) != nil else { return }
        Self.owner = self
        pending = true
        self.expire = expire
        #endif
    }

    /// Show the run's current step. `ticks` moves the bar toward the end without reaching it.
    func update(title: String, subtitle: String, ticks: Int) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), let task = task as? ContinuedTask else { return }
        task.update(title: title, subtitle: subtitle, ticks: ticks)
        #endif
    }

    /// The run is over: take the system UI away. Safe to call any number of times.
    func end(success: Bool) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let task = task as? ContinuedTask {
                task.complete(success: success)
            } else if pending {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
            }
        }
        #endif
        task = nil
        pending = false
        expire = nil
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func register() -> Bool {
        if registered { return true }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { launched(task) }
        }
        return registered
    }

    @available(iOS 26.0, *)
    private static func launched(_ task: BGTask) {
        guard let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
        let once = ContinuedTask(task)
        guard let owner, owner.pending, owner.task == nil else { return once.complete(success: true) }
        owner.pending = false
        owner.task = once
        // The handler may run on any thread, and the process may be suspended right after
        // it returns: complete the task in it, then stop the run on the main actor.
        task.expirationHandler = { [weak owner] in
            once.complete(success: false)
            Task { @MainActor in owner?.expired(once) }
        }
    }

    @available(iOS 26.0, *)
    private func expired(_ once: ContinuedTask) {
        guard task === once else { return }
        let expire = expire
        task = nil
        self.expire = nil
        expire?()
    }
    #endif
}

#if compiler(>=6.2)
/// A launched task, completed exactly once from whichever thread ends it first.
@available(iOS 26.0, *)
private final class ContinuedTask: @unchecked Sendable {
    private let lock = NSLock()
    private var task: BGContinuedProcessingTask?

    init(_ task: BGContinuedProcessingTask) {
        task.progress.totalUnitCount = 1000
        self.task = task
    }

    func update(title: String, subtitle: String, ticks: Int) {
        lock.withLock {
            guard let task else { return }
            let completed = min(999, Int64(1000 - 1000 / (1 + Double(ticks) / 40)))
            if completed > task.progress.completedUnitCount { task.progress.completedUnitCount = completed }
            task.updateTitle(title, subtitle: subtitle)
        }
    }

    func complete(success: Bool) {
        lock.withLock {
            guard let task else { return }
            self.task = nil
            task.progress.completedUnitCount = task.progress.totalUnitCount
            task.setTaskCompleted(success: success)
        }
    }
}
#endif
