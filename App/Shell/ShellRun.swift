// One command line in flight: its output as it streams, why it was stopped, and the kill
// switch. `stop` ends the whole run (Stop, time limit, output limit) and repeats ios_kill()
// until it is over; `interrupt` is Ctrl-C at the terminal: one SIGINT for the program
// running now (a REPL with its own handler keeps running) and no further commands of the
// line, as an interactive shell does. The kill itself (ios_kill) comes from IOSSystemShell.
import Foundation

final class ShellRun: @unchecked Sendable {
    enum Stream { case stdout, stderr }
    enum Reason { case cancelled, timeout, capped }

    private let lock = NSLock()
    private let limit: Int
    /// Output is kept for the result (and capped); false streams it only, for a typed line
    /// whose output the terminal shows and nobody else reads.
    private let keeps: Bool
    private let events: ShellEvents
    private let kill: @Sendable () -> Void
    private var stdout = Data()
    private var stderr = Data()
    private var merged = Data()
    private var capped: String?
    private var active = false
    private var killer: DispatchSourceTimer?
    private var _reason: Reason?
    private var _interrupted = false

    init(limit: Int, keeps: Bool = true, events: @escaping ShellEvents = { _ in },
         kill: @escaping @Sendable () -> Void = {}) {
        self.limit = limit
        self.keeps = keeps
        self.events = events
        self.kill = kill
    }

    var reason: Reason? { lock.withLock { _reason } }
    /// Ctrl-C was pressed: run no further command of the line.
    var interrupted: Bool { lock.withLock { _interrupted } }

    /// Ctrl-C: one kill for the command running now (its SIGINT handler, if it has one, runs
    /// instead), and the rest of the line is skipped.
    func interrupt() {
        let running = lock.withLock {
            _interrupted = true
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

    func end() {
        lock.withLock {
            active = false
            killer?.cancel()
            killer = nil
        }
    }

    /// Stop with `reason` unless already stopped. While a command runs, ios_kill() is
    /// repeated every half second: a kill that lands between two commands of a list, or
    /// before a pipeline has started, would otherwise be lost.
    func stop(_ reason: Reason) {
        lock.withLock {
            guard _reason == nil else { return }
            _reason = reason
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
    }

    func append(_ data: Data, to stream: Stream) {
        guard keeps else {
            events(.output(data))
            return
        }
        var overflow = false
        let kept: Bool = lock.withLock {
            guard capped == nil else { return false }
            if stream == .stdout { stdout.append(data) } else { stderr.append(data) }
            merged.append(data)
            // Characters, as on Android; bytes are a cheap lower bound to check first.
            if merged.count > limit {
                let text = String(decoding: merged, as: UTF8.self)
                if text.count > limit {
                    capped = String(text.prefix(limit))
                    overflow = true
                }
            }
            return true
        }
        if kept { events(.output(data)) }
        if overflow { stop(.capped) }
    }

    func output(status: Int32, elapsed: Int64) -> ShellOutput {
        lock.withLock {
            let out = String(decoding: stdout, as: UTF8.self)
            let err = String(decoding: stderr, as: UTF8.self)
            let text = String(decoding: merged, as: UTF8.self)
            switch _reason {
            case .timeout:
                return ShellOutput(stdout: out, stderr: err, text: uiString("timed_out", table: .terminal, text), code: nil, elapsed: elapsed)
            case .capped:
                return ShellOutput(stdout: out, stderr: err, text: uiString("output_capped", table: .terminal, capped ?? text),
                                   code: nil, elapsed: elapsed)
            case .cancelled, .none:
                return ShellOutput(stdout: out, stderr: err, text: text, code: status, elapsed: elapsed)
            }
        }
    }
}
