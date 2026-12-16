// One command line in flight: its output as it streams, why it was stopped, and the kill
// switch. Output never stops a command: the terminal gets every byte, the result keeps a
// bounded head and tail (`OutputWindow`), and the text for the model is an excerpt of
// `limit` characters. `stop` ends the whole run (Stop, time limit) and repeats ios_kill()
// until it is over; `interrupt` is Ctrl-C at the terminal: one SIGINT for the program
// running now (a REPL with its own handler keeps running) and no further commands of the
// line, as an interactive shell does. The kill itself (ios_kill) comes from IOSSystemShell.
// A run still going `stuckAfter` a stop is stuck (`onStuck`): its thread ignores the kill, and
// the shell's queue would wait for it for good.
import DuskShell
import Foundation

final class ShellRun: @unchecked Sendable {
    enum Stream { case stdout, stderr }
    enum Reason { case cancelled, timeout }

    private let lock = NSLock()
    private let limit: Int
    /// Output is kept for the result (and capped); false streams it only, for a typed line
    /// whose output the terminal shows and nobody else reads.
    private let keeps: Bool
    private let events: ShellEvents
    private let kill: @Sendable () -> Void
    private let stuckAfter: DispatchTimeInterval
    private let onStuck: @Sendable (ShellRun) -> Void
    private var watchdog: DispatchWorkItem?
    private var stdout = OutputWindow()
    private var stderr = OutputWindow()
    private var merged = OutputWindow()
    private var active = false
    private var killer: DispatchSourceTimer?
    private var _reason: Reason?
    private var _interrupted = false
    private var _stoppedAt: DispatchTime?
    /// Notices from the shell, after the output (`note`).
    private var notes = ""
    /// The output so far ends with a newline.
    private var endsLine = false

    init(limit: Int, keeps: Bool = true, events: @escaping ShellEvents = { _ in },
         kill: @escaping @Sendable () -> Void = {},
         stuckAfter: DispatchTimeInterval = .seconds(5), onStuck: @escaping @Sendable (ShellRun) -> Void = { _ in }) {
        self.limit = limit
        self.keeps = keeps
        self.events = events
        self.kill = kill
        self.stuckAfter = stuckAfter
        self.onStuck = onStuck
    }

    var reason: Reason? { lock.withLock { _reason } }
    /// Ctrl-C was pressed: run no further command of the line.
    var interrupted: Bool { lock.withLock { _interrupted } }
    /// When the run was first stopped or interrupted; nil while nobody asked it to end.
    var stoppedAt: DispatchTime? { lock.withLock { _stoppedAt } }

    /// Ctrl-C: one kill for the command running now (its SIGINT handler, if it has one, runs
    /// instead), and the rest of the line is skipped.
    func interrupt() {
        let running = lock.withLock {
            _interrupted = true
            if _stoppedAt == nil { _stoppedAt = .now() }
            return active
        }
        if running { DispatchQueue.global().async { [kill] in kill() } }
    }

    func begin() {
        lock.withLock {
            active = true
            if _reason != nil { startKilling() }
        }
    }

    /// The command returned: no more kills. The watchdog stays armed until `end`, while the
    /// shell closes the run's streams: a cancelled thread may still hold their lock, and the
    /// close would then wait for good.
    func commandReturned() {
        lock.withLock {
            killer?.cancel()
            killer = nil
        }
    }

    func end() {
        lock.withLock {
            active = false
            killer?.cancel()
            killer = nil
            watchdog?.cancel()
            watchdog = nil
        }
    }

    /// Stop with `reason` unless already stopped. While a command runs, ios_kill() is
    /// repeated every half second: a kill that lands between two commands of a list, or
    /// before a pipeline has started, would otherwise be lost.
    func stop(_ reason: Reason) {
        lock.withLock {
            guard _reason == nil else { return }
            _reason = reason
            if _stoppedAt == nil { _stoppedAt = .now() }
            if active { startKilling() }
        }
    }

    private func startKilling() {
        guard killer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now(), repeating: .milliseconds(500))
        timer.setEventHandler { [kill] in kill() }
        timer.resume()
        killer = timer
        let check = DispatchWorkItem { [weak self] in self?.checkStuck() }
        DispatchQueue.global().asyncAfter(deadline: .now() + stuckAfter, execute: check)
        watchdog = check
    }

    /// The watchdog: still running after the stop and its kills. Reported once.
    private func checkStuck() {
        let stuck = lock.withLock {
            guard active, watchdog != nil else { return false }
            watchdog = nil
            return true
        }
        if stuck { onStuck(self) }
    }

    func append(_ data: Data, to stream: Stream) {
        if keeps {
            lock.withLock {
                if stream == .stdout { stdout.append(data) } else { stderr.append(data) }
                merged.append(data)
                endsLine = data.last == 0x0A
            }
        }
        events(.output(data))
    }

    /// A notice from the shell itself (`TerminalText.alert`): shown after the output as it
    /// streams, on a line of its own, and kept at the end of the result whatever stopped the
    /// run.
    func note(_ text: String) {
        let line = lock.withLock {
            let line = merged.keptBytes > 0 && !endsLine && notes.isEmpty ? "\n" + text : text
            notes += line
            return line
        }
        events(.output(Data(line.utf8)))
    }

    func output(status: Int32, elapsed: Int64) -> ShellOutput {
        lock.withLock {
            let omitted = { (count: Int) in uiString("output_omitted", table: .terminal, uiNumber(count)) }
            let out = stdout.text(marker: omitted)
            let err = stderr.text(marker: omitted) + notes
            let text = merged.excerpt(limit: limit, marker: omitted)
            var output = switch _reason {
            case .timeout:
                ShellOutput(stdout: out, stderr: err, text: uiString("timed_out", table: .terminal, text), code: nil, elapsed: elapsed)
            case .cancelled, .none:
                ShellOutput(stdout: out, stderr: err, text: text, code: status, elapsed: elapsed)
            }
            output.text += notes
            return output
        }
    }
}

/// The time limit of a run: a clock that stops while the user answers a question of the
/// command (an ssh password, `SSHPromptBroker`), so a short limit never closes the sheet under
/// the user. Pauses nest; `cancel` disarms it for good.
final class ShellDeadline: @unchecked Sendable {
    private let lock = NSLock()
    private let expire: @Sendable () -> Void
    private var remaining: UInt64
    private var armedAt: DispatchTime?
    private var generation = 0
    private var pauses = 0
    private var over = false

    init(seconds: Int, expire: @escaping @Sendable () -> Void) {
        self.expire = expire
        remaining = UInt64(max(0, seconds)) * NSEC_PER_SEC
        lock.withLock { arm() }
    }

    func pause() {
        lock.withLock {
            pauses += 1
            guard pauses == 1, !over, let armedAt else { return }
            let spent = DispatchTime.now().uptimeNanoseconds - armedAt.uptimeNanoseconds
            remaining -= min(remaining, spent)
            self.armedAt = nil
            generation += 1
        }
    }

    func resume() {
        lock.withLock {
            guard pauses > 0 else { return }
            pauses -= 1
            if pauses == 0, !over { arm() }
        }
    }

    func cancel() {
        lock.withLock {
            over = true
            generation += 1
        }
    }

    /// Under the lock.
    private func arm() {
        generation += 1
        let armed = generation
        armedAt = .now()
        DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(Int(clamping: remaining))) { [self] in
            let fire = lock.withLock {
                guard armed == generation, !over else { return false }
                over = true
                return true
            }
            if fire { expire() }
        }
    }
}
