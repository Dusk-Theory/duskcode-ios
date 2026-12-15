// The external environment (the Termux analogue): a-Shell through a user-installed
// Shortcut. Settings explains the setup (`ashell_setup`).
//
// a-Shell cannot see the app's container on its own, so the user bookmarks
// Documents/workspace in a-Shell (`pickFolder`, then `bookmark duskcode`). Projects are
// folders inside it, the same ones the built-in shell uses. For every command Duskcode
// writes a script to workspace/.duskcode/<id>.sh and runs the Shortcut with
//
//   shortcuts://x-callback-url/run-shortcut?name=<name>&input=text&text=<lines>
//     &x-success=duskcode://shell/<token>/ok&x-error=duskcode://shell/<token>/err
//     &x-cancel=duskcode://shell/<token>/cancel
//
// where <lines> make a-Shell enter the bookmark, run the script with sh (dash) and come
// back to Duskcode. Any app can open duskcode://, so a callback counts only when it
// carries the random <token> of the command in flight, which only Shortcuts and a-Shell
// are given. The script enters the project, runs the command with stdout and stderr
// in <id>.out, writes where it ended to <id>.cwd and the exit status to <id>.status last;
// Duskcode polls for that file and meanwhile streams <id>.out as it grows.
// A Shortcut may instead return JSON {"output": String, "status": Int} as its result,
// which arrives in the x-success callback and is used directly.
import DuskShell
import Foundation
import UIKit

final class AShellShortcut: Shell, @unchecked Sendable {
    let environment = ShellEnvironment.aShell

    /// Default name of the Shortcut the user installs.
    static let shortcutName = "Duskcode a-Shell"
    /// Name of the a-Shell bookmark of Documents/workspace.
    static let bookmark = "duskcode"

    /// The Shortcut to run, from the Keychain: the Shortcut gets every command's text, so a
    /// shell command must not be able to point it at another one (UserDefaults could).
    static func configuredName(_ preferences: ProtectedPreferences = ProtectedPreferences()) -> String {
        let saved = preferences.string(.shortcutName)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.flatMap { $0.isEmpty ? nil : $0 } ?? shortcutName
    }

    /// Where scripts and their results live, inside the bookmarked workspace.
    static var exchange: URL {
        IOSSystemShell.workspace.appending(path: ".duskcode", directoryHint: .isDirectory)
    }

    private let lock = NSLock()
    private var stopped = false

    func available() async -> Bool {
        await MainActor.run {
            guard let shortcuts = URL(string: "shortcuts://"), let shell = URL(string: "ashell:") else { return false }
            return UIApplication.shared.canOpenURL(shortcuts) && UIApplication.shared.canOpenURL(shell)
        }
    }

    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        try Task.checkCancellation()
        let start = DispatchTime.now()
        let id = UUID().uuidString.lowercased()
        let name = Self.configuredName()
        let folder = Self.exchange
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "\(id).sh")
        let out = folder.appending(path: "\(id).out")
        let status = folder.appending(path: "\(id).status")
        let cwd = folder.appending(path: "\(id).cwd")
        defer {
            for file in [script, out, status, cwd, folder.appending(path: "\(id).part")] {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let command = request.colors ? "export CLICOLOR=1 CLICOLOR_FORCE=1 TERM=xterm-256color\n" + request.command
            : request.command
        try Self.script(command, id: id).write(to: script, atomically: true, encoding: .utf8)
        let token = Self.token()
        let lines = "jump \(Self.bookmark)\nsh .duskcode/\(id).sh\nopen \(Self.callback(token, "done"))"
        guard let url = Self.url(name: name, text: lines, token: token) else {
            throw ShellFailure(message: uiString("install_termux", table: .terminal))
        }

        lock.withLock { stopped = false }
        let pending = try await Pending.start(url, token: token)
        defer { Task { @MainActor in Pending.finish(pending) } }
        events(.waiting(.shortcut))
        var streamed = 0
        var running = false

        // Leave time for switching between Shortcuts, a-Shell and back.
        let deadline = Date().addingTimeInterval(TimeInterval(max(1, request.timeout) + 30))
        let elapsed = { IOSSystemShell.milliseconds(since: start) }
        while true {
            if lock.withLock({ stopped }) { throw CancellationError() }
            if !running, FileManager.default.fileExists(atPath: out.path(percentEncoded: false)) {
                running = true
                events(.waiting(.aShell))
            }
            streamed = Self.tail(out, from: streamed, limit: request.outputLimit * 4, events: events)
            if let code = Self.status(status) {
                var output = Self.output(Self.read(out, limit: request.outputLimit), code: code, limit: request.outputLimit,
                                         elapsed: elapsed())
                output.folder = Self.folder(cwd)
                return output
            }
            switch await MainActor.run(body: { pending.callback }) {
            case let .failed(message):
                return ShellOutput(stdout: "", stderr: "", text: message.isEmpty ? uiString("ashell_unavailable", table: .terminal) : uiString("ashell_unavailable", table: .terminal) + "\n" + message, code: nil, elapsed: elapsed())
            case .cancelled:
                return ShellOutput(stdout: "", stderr: "", text: uiString("ashell_empty", table: .terminal), code: nil, elapsed: elapsed())
            case let .finished(result?):
                return Self.output(result.output, code: result.status, limit: request.outputLimit, elapsed: elapsed())
            case .finished(nil), nil:
                break
            }
            if Date() > deadline {
                return ShellOutput(stdout: "", stderr: "",
                                   text: uiString("ashell_timeout", table: .terminal),
                                   code: nil, elapsed: elapsed())
            }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    /// Stop waiting. A command already running in a-Shell cannot be stopped from here.
    func cancel() async {
        lock.withLock { stopped = true }
        await MainActor.run { Pending.current?.callback = .cancelled }
    }

    /// Route a `duskcode://shell/<token>/<event>` callback to the waiting command; one
    /// without the token of that command is dropped. Returns false for other URLs.
    /// Called from `ChatViewModel.open(_:)`.
    @MainActor static func handle(_ url: URL) -> Bool {
        guard url.scheme == "duskcode", url.host() == "shell" else { return false }
        let path = url.pathComponents.filter { $0 != "/" }
        guard let pending = Pending.current, path.count == 2, matches(path[0], pending.token) else { return true }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        switch path[1] {
        case "ok", "done":
            let result = value("result").flatMap { ShortcutResult(json: $0) }
            if case .finished(.some) = pending.callback { break }
            pending.callback = .finished(result)
        case "err":
            pending.callback = .failed(value("errorMessage") ?? value("error") ?? "")
        case "cancel":
            pending.callback = .cancelled
        default:
            break
        }
        return true
    }

    /// Open a command in a-Shell without waiting for a result (no Shortcut needed).
    @MainActor static func open(_ command: String) async -> Bool {
        guard let encoded = command.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "ashell:" + encoded) else { return false }
        return await UIApplication.shared.open(url)
    }

    // MARK: Pieces

    /// The script a-Shell runs from the workspace: enter the project (part of `command`),
    /// run, record the exit status atomically when the shell exits for any reason.
    static func script(_ command: String, id: String) -> String {
        """
        D="$PWD/.duskcode"
        W="$PWD"
        trap 's=$?; case "$PWD" in "$W") : > "$D/\(id).cwd";; "$W"/*) printf %s "${PWD#"$W"/}" > "$D/\(id).cwd";; esac; echo $s > "$D/\(id).part"; mv "$D/\(id).part" "$D/\(id).status"' EXIT
        {
        \(command)
        } > "$D/\(id).out" 2>&1 < /dev/null

        """
    }

    /// 128 random bits from the system CSPRNG, as hex.
    static func token() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    static func callback(_ token: String, _ event: String) -> String {
        "duskcode://shell/\(token)/\(event)"
    }

    /// Constant-time comparison, so the time taken says nothing about the token.
    static func matches(_ given: String, _ token: String) -> Bool {
        let a = Array(given.utf8), b = Array(token.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func url(name: String, text: String, token: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        let query = [
            ("name", name), ("input", "text"), ("text", text),
            ("x-success", callback(token, "ok")), ("x-error", callback(token, "err")),
            ("x-cancel", callback(token, "cancel")),
        ].map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
        return URL(string: "shortcuts://x-callback-url/run-shortcut?" + query)
    }

    private static func status(_ file: URL) -> Int32? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Send what `file` gained past `offset` (up to `limit` bytes in all) to `events`;
    /// returns the new offset.
    private static func tail(_ file: URL, from offset: Int, limit: Int, events: ShellEvents) -> Int {
        guard offset < limit, let handle = try? FileHandle(forReadingFrom: file) else { return offset }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: limit - offset), !data.isEmpty else { return offset }
        events(.output(data))
        return offset + data.count
    }

    /// Where the script ended, if it is a folder of the workspace reached without symlinks.
    /// The file lies in the shared workspace, so its text is checked like any other path.
    private static func folder(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file), data.count <= 4096 else { return nil }
        let path = String(decoding: data, as: UTF8.self)
        return WorkingFolder.accepts(path, in: IOSSystemShell.workspace) ? path : nil
    }

    private static func read(_ file: URL, limit: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        // Characters are at most 4 bytes; one more to know that something was cut.
        let data = (try? handle.read(upToCount: limit * 4 + 1)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// As Termux on Android: output beyond the limit is cut and marked.
    private static func output(_ text: String, code: Int32, limit: Int, elapsed: Int64) -> ShellOutput {
        let shown = text.count <= limit ? text : String(text.prefix(limit)) + uiString("truncated", table: .terminal)
        return ShellOutput(stdout: shown, stderr: "", text: shown, code: code, elapsed: elapsed)
    }

    /// What a Shortcut may return instead of the files.
    struct ShortcutResult: Equatable, Sendable {
        var output: String
        var status: Int32

        init?(json: String) {
            guard let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let code = (object["status"] as? NSNumber)?.int32Value ?? (object["status"] as? String).flatMap({ Int32($0) })
            else { return nil }
            output = object["output"] as? String ?? ""
            status = code
        }
    }

    enum Callback: Equatable, Sendable {
        /// x-success, with the Shortcut's JSON result if it returned one.
        case finished(ShortcutResult?)
        case failed(String)
        case cancelled
    }

    /// The one request in flight.
    @MainActor final class Pending {
        static var current: Pending?
        /// The secret a callback must carry to count for this request.
        let token: String
        var callback: Callback?

        private init(token: String) { self.token = token }

        static func start(_ url: URL, token: String) async throws -> Pending {
            guard current == nil else { throw ShellFailure(message: uiString("ashell_busy", table: .terminal)) }
            let pending = Pending(token: token)
            current = pending
            guard await UIApplication.shared.open(url) else {
                current = nil
                throw ShellFailure(message: uiString("install_termux", table: .terminal))
            }
            return pending
        }

        static func finish(_ pending: Pending) {
            if current === pending { current = nil }
        }
    }
}
