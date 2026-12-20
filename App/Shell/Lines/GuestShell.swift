import DuskCore
import DuskShell
import Foundation

/// Pick a backend once, before any user command. Never retry a command on another shell.
struct GuestRuntime: Sendable {
    let path: String
    let directories: [String]
    let apt: Bool

    static let current: GuestRuntime? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        return select(guest: IntegrityCheck.container != nil, modified: IntegrityCheck.files.contains(where: FileManager.default.fileExists(atPath:)),
                      executable: FileManager.default.isExecutableFile(atPath:), probe: probe)
        #endif
    }()

    static func select(guest: Bool, modified: Bool, executable: (String) -> Bool,
                       probe: (String, [String]) -> Bool?) -> GuestRuntime? {
        guard guest || modified else { return nil }
        // Never auto-run binaries from a workspace, Downloads or another user-writable package directory.
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/local/bin"]
        let jb = ["/var/jb/usr/bin", "/var/jb/bin", "/var/jb/usr/sbin", "/var/jb/sbin"]
        let directories = guest ? system + jb : jb + system
        var first: GuestRuntime?
        let shells = ["sh", "bash", "zsh"].flatMap { name in directories.map { $0 + "/" + name } }
        for path in shells where executable(path) {
            guard let apt = probe(path, directories) else { continue }
            let candidate = GuestRuntime(path: path, directories: directories, apt: apt)
            if apt { return candidate }
            if first == nil { first = candidate }
            // Once a shell works, a different spelling of the same executable with
            // the same search path cannot add a package manager.
            if !directories.contains(where: { executable($0 + "/apt") }) { break }
        }
        return first
    }

    private static func probe(_ path: String, _ directories: [String]) -> Bool? {
        let runtime = GuestRuntime(path: path, directories: directories, apt: false)
        let cwd = FileManager.default.temporaryDirectory
        var bytes = Data()
        let result = try? NativeProcess().run(executable: path,
            command: "printf dusk-ready; if command -v apt >/dev/null && apt --version >/dev/null 2>&1; then printf '+apt'; fi",
            cwd: cwd, environment: runtime.environment, timeout: 2) { data, error in
            if !error && bytes.count < 64 { bytes.append(data.prefix(64)) }
        }
        guard result?.status == 0 else { return nil }
        switch String(decoding: bytes, as: UTF8.self) {
        case "dusk-ready": return false
        case "dusk-ready+apt": return true
        default: return nil
        }
    }

    var environment: [String: String] {
        ["PATH": directories.joined(separator: ":"), "SHELL": path, "HOME": NSHomeDirectory(),
         "TMPDIR": FileManager.default.temporaryDirectory.path, "LANG": "en_US.UTF-8"]
    }

    var commands: Set<String> {
        var names: Set<String> = ["cd", "pwd", "export", "alias", "exit", "unset", "command", "read", "printf"]
        for directory in directories {
            let folder = URL(fileURLWithPath: directory)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [] {
                guard !name.hasPrefix("."), name.range(of: #"^[a-zA-Z0-9_+.-]+$"#, options: .regularExpression) != nil else { continue }
                let file = folder.appending(path: name)
                if FileManager.default.isExecutableFile(atPath: file.path),
                   (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false { names.insert(name) }
            }
        }
        return names
    }
}

/// Start the probe off the UI thread. Keyboard and resize callbacks never wait for it.
final class AutomaticShell: Shell, @unchecked Sendable {
    private let lock = NSLock()
    private var selected: (any Shell)?
    private var size = (80, 24)
    private let ready = DispatchGroup()

    init() {
        ready.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let shell: any Shell
            if let runtime = GuestRuntime.current { shell = GuestShell(runtime: runtime) }
            else { shell = IOSSystemShell() }
            lock.withLock {
                shell.resize(columns: size.0, rows: size.1)
                selected = shell
            }
            ready.leave()
        }
    }

    private var backend: (any Shell)? { lock.withLock { selected } }
    var rawInput: Bool { backend?.rawInput ?? false }
    var pagerActive: Bool { backend?.pagerActive ?? false }
    var completions: Set<String> { backend?.completions ?? [] }
    func interrupt() { backend?.interrupt() }
    func cancel() async { await backend?.cancel() }
    func detach() -> (any BackgroundLine)? { backend?.detach() }
    func resize(columns: Int, rows: Int) {
        lock.withLock {
            size = (columns, rows)
            selected?.resize(columns: columns, rows: rows)
        }
    }
    func background(_ request: ShellRequest) throws -> any BackgroundLine {
        guard let backend else { throw POSIXError(.EAGAIN) }
        return try backend.background(request)
    }
    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        if backend == nil {
            await withCheckedContinuation { pending in ready.notify(queue: .global()) { pending.resume() } }
        }
        try Task.checkCancellation()
        guard let backend else { throw POSIXError(.EAGAIN) }
        return try await backend.run(request, events: events)
    }
}

final class GuestShell: Shell, @unchecked Sendable {
    private let runtime: GuestRuntime
    private let lock = NSLock()
    private var foreground: (line: ShellLine, process: NativeProcess, typed: Bool)?
    private var size = (columns: 80, rows: 24)

    init(runtime: GuestRuntime) { self.runtime = runtime }
    var rawInput: Bool { lock.withLock { foreground?.process.interactive == true } }
    var completions: Set<String> { runtime.commands }

    func resize(columns: Int, rows: Int) {
        lock.withLock {
            size = (max(1, columns), max(1, rows))
            foreground?.process.resize(columns: size.columns, rows: size.rows)
        }
    }

    func cancel() async { lock.withLock { foreground?.line.cancel() } }
    func interrupt() { lock.withLock { foreground?.process.interrupt() } }

    func detach() -> (any BackgroundLine)? {
        lock.withLock {
            guard let current = foreground, !current.typed, current.line.detach() else { return nil }
            foreground = nil
            current.line.limit(seconds: JobBook.adoptedSeconds)
            return current.line
        }
    }

    func background(_ request: ShellRequest) throws -> any BackgroundLine {
        try start(request, background: true, events: { _ in }).0
    }

    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        try Task.checkCancellation()
        let (line, run) = try start(request, background: false, events: events)
        defer { lock.withLock { if foreground?.line === line { foreground = nil } } }
        return try await withTaskCancellationHandler {
            let result = await withCheckedContinuation { pending in
                DispatchQueue.global(qos: .userInitiated).async { pending.resume(returning: line.wait()) }
            }
            guard let result else { throw ShellDetached() }
            if run.reason == .cancelled { throw CancellationError() }
            return result
        } onCancel: { line.cancel() }
    }

    private func start(_ request: ShellRequest, background: Bool, events: @escaping ShellEvents) throws -> (ShellLine, ShellRun) {
        let process = NativeProcess()
        let run = ShellRun(limit: request.outputLimit, keeps: request.input == nil, events: events, kill: { process.stop() })
        let cwd = request.cwd ?? IOSSystemShell.workspace
        let typed = request.input != nil
        return try lock.withLock {
            guard background || foreground == nil else { throw POSIXError(.EBUSY) }
            let line = ShellLine(session: ShellLine.borrow(), background: background)
            if !background { foreground = (line, process, typed) }
            let variables = LineVariables(request, cwd: cwd, size: typed ? size : nil)
            let env = runtime.environment.merging(variables.all, uniquingKeysWith: { _, new in new })
            line.limit(seconds: request.timeout)
            line.start(run) { [runtime] run in
                let start = DispatchTime.now()
                run.begin()
                defer { run.end(); request.input?.close() }
                do {
                    let result = try process.run(executable: runtime.path, command: request.command, cwd: cwd,
                        environment: env, input: request.input?.open().map { fileno($0.stdin) },
                        timeout: max(request.timeout, JobBook.adoptedSeconds)) { data, error in
                        run.append(data, to: error ? .stderr : .stdout)
                    }
                    var output = run.output(status: result.status, elapsed: IOSSystemShell.milliseconds(since: start))
                    output.folder = WorkingFolder.relative(result.directory ?? cwd, in: IOSSystemShell.workspace)
                    return output
                } catch {
                    if run.reason == nil { run.note(error.localizedDescription) }
                    var output = run.output(status: 1, elapsed: IOSSystemShell.milliseconds(since: start))
                    output.code = nil
                    return output
                }
            }
            return (line, run)
        }
    }
}
