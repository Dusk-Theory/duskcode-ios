// The a-Shell probe (ONB-2): one harmless command through the same Shortcut round trip as
// every a-Shell command (`AShellShortcut`), to tell the user which part of the setup is
// missing. `ProbeVerdict.judge` (core) decides what the callback and files mean, so a
// missing Shortcut or bookmark is reported as soon as the evidence arrives.
//
// Security: the callback counts only with a fresh 128-bit CSPRNG token, compared in
// constant time (`AShellShortcut.handle`). The script prints a second random value that
// must come back unchanged, so another run's files cannot pass for this one. Neither value
// is logged; both die with the probe.
import DuskCore
import Foundation

@MainActor enum AShellProbe {
    /// The last verdict this session, for the setup pages and Settings.
    private(set) static var last: ProbeVerdict?

    static func run() async -> ProbeVerdict {
        let verdict = await probe()
        last = verdict
        return verdict
    }

    private static func probe() async -> ProbeVerdict {
        let apps = AShellFacts.read()
        guard apps.installed else { return .aShellMissing }
        guard apps.shortcutsInstalled else { return .shortcutsMissing }

        let id = "probe-" + AShellShortcut.token()
        let expected = AShellShortcut.token()
        let folder = AShellShortcut.exchange
        let files = ["sh", "out", "status", "cwd", "part"].map { folder.appending(path: "\(id).\($0)") }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try AShellShortcut.script("printf %s \(expected)", id: id).write(to: files[0], atomically: true, encoding: .utf8)
        } catch {
            return .wrongOutput
        }

        let token = AShellShortcut.token()
        let lines = "jump \(AShellShortcut.bookmark)\nsh .duskcode/\(id).sh\nopen \(AShellShortcut.callback(token, "done"))"
        guard let url = AShellShortcut.url(name: AShellShortcut.configuredName(), text: lines, token: token) else {
            return .shortcutFailed("")
        }
        let pending: AShellShortcut.Pending
        do {
            pending = try await AShellShortcut.Pending.start(url, token: token)
        } catch {
            return .shortcutFailed((error as? ShellFailure)?.message ?? "")
        }
        defer { AShellShortcut.Pending.finish(pending) }

        let start = Date()
        var answered: Date?
        while true {
            var seen = ProbeVerdict.Observation(elapsed: -start.timeIntervalSinceNow)
            switch pending.callback {
            case let .finished(result):
                seen.callback = .finished
                // A Shortcut that returns {"output", "status"} answers without the files.
                if let result {
                    seen.exitStatus = result.status
                    seen.outputMatches = AShellShortcut.matches(result.output, expected)
                }
            case let .failed(message): seen.callback = .failed(message)
            case .cancelled: seen.callback = .cancelled
            case nil: break
            }
            if seen.callback != nil, answered == nil { answered = Date() }
            seen.sinceCallback = answered.map { -$0.timeIntervalSinceNow } ?? 0
            if seen.exitStatus == nil, let status = exitStatus(files[2]) {
                seen.exitStatus = status
                seen.outputMatches = AShellShortcut.matches(output(files[1]), expected)
            }
            if let verdict = ProbeVerdict.judge(seen) { return verdict }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return .cancelled }
        }
    }

    private static func exitStatus(_ file: URL) -> Int32? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The probe prints 32 characters; anything much longer is not its output.
    private static func output(_ file: URL) -> String {
        guard let data = try? Data(contentsOf: file), data.count <= 256 else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
