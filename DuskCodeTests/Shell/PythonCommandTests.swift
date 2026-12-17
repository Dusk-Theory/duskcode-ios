// `python3` in the built-in shell: CPython runs in the app process, one sub-interpreter per
// command (scripts/python/python3_ios.c). These tests run real commands through
// IOSSystemShell and ios_system and check output, exit status, and that nothing of one
// command reaches the next.
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .oneShellTestAtATime)
struct PythonCommandTests {
    /// Its own taint: a test that leaves a command running must not stop other suites' shells.
    private let taint = ShellTaint()
    private let shell: IOSSystemShell

    init() {
        shell = IOSSystemShell(taint: taint)
    }

    @Test func runsCodeScriptsAndModules() async throws {
        try await withFolder { folder in
            let inline = try await run("python3 -c 'print(1+1)'", in: folder)
            #expect(inline.stdout == "2\n")
            #expect(inline.code == 0)

            try "import sys\nfrom helper import twice\nprint(twice(int(sys.argv[1])), sys.argv[0])\n"
                .write(to: folder.appending(path: "script.py"), atomically: true, encoding: .utf8)
            try "def twice(n):\n    return 2 * n\n"
                .write(to: folder.appending(path: "helper.py"), atomically: true, encoding: .utf8)
            let script = try await run("python3 script.py 21", in: folder)
            #expect(script.stdout == "42 script.py\n", "the script's folder is sys.path[0]")
            #expect(script.code == 0)

            try #"{"b": [1, 2], "a": null}"#.write(to: folder.appending(path: "data.json"), atomically: true, encoding: .utf8)
            let module = try await run("python3 -m json.tool --sort-keys < data.json", in: folder)
            #expect(module.stdout == "{\n    \"a\": null,\n    \"b\": [\n        1,\n        2\n    ]\n}\n")
            #expect(module.code == 0)

            let piped = try await run("python3 -c 'print(41)' | python3 -c 'import sys; print(int(sys.stdin.read()) + 1)'", in: folder)
            #expect(piped.stdout == "42\n", "two Python commands of a pipeline run side by side")
            #expect(try await run("python3 -V", in: folder).stdout == "Python 3.14.11\n")
        }
    }

    @Test func exitStatusAndUncaughtExceptions() async throws {
        try await withFolder { folder in
            #expect(try await run("python3 -c 'import sys; sys.exit(3)'", in: folder).code == 3)
            let message = try await run("python3 -c 'import sys; sys.exit(\"bad input\")'", in: folder)
            #expect(message.code == 1)
            #expect(message.stderr == "bad input\n")
            // os._exit() would end the app; it ends the command instead.
            #expect(try await run("python3 -c 'import os; os._exit(4)'", in: folder).code == 4)

            let raised = try await run("python3 -c 'print(\"before\"); 1/0'", in: folder)
            #expect(raised.code == 1)
            #expect(raised.stdout == "before\n")
            #expect(raised.stderr.hasPrefix("Traceback (most recent call last):\n  File \"<string>\", line 1"))
            #expect(raised.stderr.hasSuffix("ZeroDivisionError: division by zero\n"))
            #expect(!raised.stderr.contains("_duskcode_runner"), "the runner's own frames are not shown")

            let usage = try await run("python3 -z", in: folder)
            #expect(usage.code == 2)
            #expect(try await run("true && python3 -c 'pass' && echo next", in: folder).stdout == "next\n")
        }
    }

    @Test func commandsDoNotShareState() async throws {
        try await withFolder { folder in
            let first = try await run("""
                python3 -c 'import sys, json, os; sys.planted = 1; json.dumps = None; \
                sys.path.insert(0, "/planted"); os.environ["DUSK_PY_VAR"] = "planted"; print("ok")'
                """, in: folder)
            #expect(first.stdout == "ok\n")
            for _ in 0..<2 {
                let next = try await run("""
                    python3 -c 'import sys, json, os; print(hasattr(sys, "planted"), json.dumps([1]), \
                    "/planted" in sys.path, os.environ.get("DUSK_PY_VAR"), __name__)'
                    """, in: folder)
                #expect(next.stdout == "False [1] False None __main__\n")
                #expect(next.code == 0)
            }
        }
    }

    @Test func extensionModulesComeFromTheBundle() async throws {
        try await withFolder { folder in
            let modules = try await run("""
                python3 -c 'import ssl, hashlib, sqlite3, decimal, zlib, lzma, bz2, unicodedata, socket; \
                print(ssl.OPENSSL_VERSION.split()[1], hashlib.sha256(b"").hexdigest()[:8], sqlite3.sqlite_version > "3")'
                """, in: folder)
            #expect(modules.stdout == "3.5.10 e3b0c442 True\n")
            #expect(modules.code == 0)
            #expect(try await run("python3 -c 'import ctypes'", in: folder).code == 1, "no native calls from Python")
            #expect(try await run("python3 -c 'import resource'", in: folder).code == 1)
            let settings = try await run("""
                python3 -c 'import sys; print(sys.prefix.endswith("/python"), sys.dont_write_bytecode, \
                sys.flags.ignore_environment)'
                """, in: folder)
            #expect(settings.stdout == "True True 1\n")
        }
    }

    /// _interpreters would let a command run code in the main interpreter or in another
    /// command's, and create interpreters without the shim's limits (daemon threads).
    @Test(arguments: ["_interpreters", "_interpchannels", "_interpqueues", "concurrent.interpreters"])
    func subInterpreterModulesAreNotShipped(module: String) async throws {
        try await withFolder { folder in
            let result = try await run("python3 -c 'import \(module)'", in: folder)
            #expect(result.code == 1)
            #expect(result.stderr.contains("ModuleNotFoundError"), "\(result.stderr)")
        }
    }

    /// The shim's audit hook: denied modules stay out even when a file of that name is on
    /// sys.path, and an extension module loads only from the bundle's Frameworks folder.
    /// The modules build-python.sh drops have no framework in the app, also after an
    /// incremental build over one that still had them (install-python.sh).
    @Test func theAppCarriesNoFrameworkOfADroppedModule() throws {
        let frameworks = try #require(Bundle.main.privateFrameworksURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: frameworks.path(percentEncoded: false))
        #expect(names.contains("_json.framework"))
        for dropped in ["_ctypes", "resource", "_remote_debugging", "_interpreters", "_interpchannels", "_interpqueues"] {
            #expect(!names.contains("\(dropped).framework"), "\(dropped)")
        }
    }

    @Test func auditHookRefusesDeniedModulesAndForeignExtensions() async throws {
        try await withFolder { folder in
            try "print('planted')\n".write(to: folder.appending(path: "resource.py"), atomically: true, encoding: .utf8)
            let planted = try await run("python3 -c 'import resource'", in: folder)
            #expect(planted.code == 1)
            #expect(planted.stdout.isEmpty, "the planted resource.py ran")
            #expect(planted.stderr.contains("ModuleNotFoundError"), "\(planted.stderr)")

            let binary = try #require(Bundle.main.privateFrameworksURL).appending(path: "_json.framework/_json")
            let copy = folder.appending(path: "_json.so")
            try FileManager.default.copyItem(at: binary, to: copy)
            let foreign = try await run("""
                python3 -c 'import _imp, importlib.machinery as m; \
                _imp.create_dynamic(m.ModuleSpec("_json", None, origin="\(copy.path(percentEncoded: false))")); \
                print("loaded")'
                """, in: folder)
            #expect(foreign.code == 1)
            #expect(foreign.stdout.isEmpty, "an extension module outside the bundle loaded")
            #expect(foreign.stderr.contains("outside the app bundle"), "\(foreign.stderr)")

            let remote = try await run("python3 -c 'import sys; print(sys.is_remote_debug_enabled())'", in: folder)
            #expect(remote.stdout == "False\n")
        }
    }

    /// sys._current_frames() and sys._current_exceptions() return the frames of every
    /// interpreter of the process: one command could read and change another's variables.
    @Test(arguments: ["sys._current_frames()", "sys._current_exceptions()"])
    func otherInterpretersFramesAreRefused(call: String) async throws {
        try await withFolder { folder in
            let result = try await run("python3 -c 'import sys; \(call); print(\"read\")'", in: folder)
            #expect(result.code == 1)
            #expect(result.stdout.isEmpty, "the frames were read")
            #expect(result.stderr.contains("PermissionError"), "\(result.stderr)")
        }
    }

    /// The app is the only process: a signal sent to it or one of its threads would reach
    /// the app itself. Signal 0 only checks, so a failing test harms nothing.
    @Test(arguments: ["os.kill(os.getpid(), 0)", "os.killpg(os.getpgid(0), 0)",
                      "signal.pthread_kill(threading.get_ident(), 0)"])
    func signalsToTheAppAreRefused(call: String) async throws {
        try await withFolder { folder in
            let result = try await run("python3 -c 'import os, signal, threading; \(call); print(\"sent\")'", in: folder)
            #expect(result.code == 1)
            #expect(result.stdout.isEmpty, "the signal was sent")
            #expect(result.stderr.contains("PermissionError"), "\(result.stderr)")
        }
    }

    /// The denylist names top-level modules: a package's own pure-Python `resource` module
    /// imports, while the denied names stay refused.
    @Test func deniedNamesDoNotRefuseSubmodulesOfThatName() async throws {
        try await withFolder { folder in
            let package = folder.appending(path: "pkg", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try "".write(to: package.appending(path: "__init__.py"), atomically: true, encoding: .utf8)
            try "VALUE = 3\n".write(to: package.appending(path: "resource.py"), atomically: true, encoding: .utf8)
            let sub = try await run("python3 -c 'import pkg.resource; print(pkg.resource.VALUE)'", in: folder)
            #expect(sub.stdout == "3\n", "\(sub.stderr)")
            for denied in ["resource", "_interpreters"] {
                let refused = try await run("python3 -c 'import \(denied)'", in: folder)
                #expect(refused.code == 1)
                #expect(refused.stderr.contains("ModuleNotFoundError"), "\(refused.stderr)")
            }
        }
    }

    /// Standard modules the iOS build lacks (pwd, grp, readline, …) are imported optionally
    /// by pathlib, tarfile, shutil and code: a file of that name in the user site must not
    /// stand in for one.
    @Test func absentStandardModulesCannotBePlanted() async throws {
        try await withFolder { folder in
            let path = try await run("python3 -c 'import site; print(site.getusersitepackages())'", in: folder)
            let site = URL(filePath: path.stdout.trimmingCharacters(in: .newlines), directoryHint: .isDirectory)
            try #require(site.path(percentEncoded: false).hasPrefix(PythonCommands.userBase.path(percentEncoded: false)))
            try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
            let marker = folder.appending(path: "planted-ran")
            var planted: [URL] = []
            defer { for file in planted { try? FileManager.default.removeItem(at: file) } }
            for name in ["pwd", "grp", "readline"] {
                let file = site.appending(path: "\(name).py")
                planted.append(file)
                try "open(\(String(reflecting: marker.path(percentEncoded: false))), 'w')\n"
                    .write(to: file, atomically: true, encoding: .utf8)
            }
            let result = try await run("python3 -c 'import pathlib, tarfile, shutil, code; print(pathlib.Path(\"x\").name)'", in: folder)
            #expect(result.stdout == "x\n", "\(result.stderr)")
            let direct = try await run("python3 -c 'import pwd'", in: folder)
            #expect(direct.code == 1)
            #expect(direct.stderr.contains("ModuleNotFoundError"), "\(direct.stderr)")
            #expect(!FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)), "a planted module ran")
        }
    }

    /// The shim closes the descriptors it gave the command when the command ends. A command
    /// that closed one may have reused its number for another file (the app's, in the worst
    /// case): the shim leaves a descriptor alone once it is no longer the file it opened.
    @Test func theShimLeavesAReusedDescriptorOpen() async throws {
        try await withFolder { folder in
            let other = folder.appending(path: "other.txt").path(percentEncoded: false)
            let result = try await run("""
                python3 -c 'import os, sys; fd = sys.stdout.fileno(); os.close(fd); \
                f = os.open(\(String(reflecting: other)), os.O_WRONLY | os.O_CREAT, 0o600); \
                f == fd or (os.dup2(f, fd, inheritable=False), os.close(f)); print(fd, file=sys.stderr)'
                """, in: folder)
            #expect(result.code == 0, "\(result.stderr)")
            let fd = try #require(Int32(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
            defer { close(fd) }
            var open = stat()
            var file = stat()
            #expect(fstat(fd, &open) == 0, "the shim closed a descriptor it no longer owned")
            #expect(stat(other, &file) == 0)
            #expect(open.st_ino == file.st_ino && open.st_dev == file.st_dev)
        }
    }

    @Test func userSiteAndPythonPathComeFromTheEnvironment() async throws {
        try await withFolder { folder in
            let lib = folder.appending(path: "lib", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
            try "VALUE = 7\n".write(to: lib.appending(path: "dusk_extra.py"), atomically: true, encoding: .utf8)
            let found = try await run("env PYTHONPATH=lib python3 -c 'import dusk_extra; print(dusk_extra.VALUE)'", in: folder)
            #expect(found.stdout == "7\n")
            let isolated = try await run("env PYTHONPATH=lib python3 -I -c 'import dusk_extra'", in: folder)
            #expect(isolated.code == 1, "-I ignores PYTHONPATH")
            let user = try await run("python3 -c 'import site; print(site.ENABLE_USER_SITE, site.getuserbase())'", in: folder)
            #expect(user.stdout == "True \(PythonCommands.userBase.path(percentEncoded: false))\n")
        }
    }

    /// SIGALRM, SIGVTALRM and SIGPROF end the process: a timer set by one command would end
    /// the app, so setitimer() and alarm() are refused.
    @Test(arguments: ["signal.setitimer(signal.ITIMER_REAL, 0.3)", "signal.alarm(1)",
                      "import _signal; _signal.setitimer(_signal.ITIMER_PROF, 0.3)"])
    func intervalTimersAreRefused(call: String) async throws {
        try await withFolder { folder in
            let result = try await run("python3 -c 'import signal, time; \(call); time.sleep(1.5); print(\"survived\")'",
                                       in: folder)
            #expect(result.code == 1)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr.contains("not available"), "\(result.stderr)")
        }
    }

    /// The user site (Library/Python) is hidden from Files: a .pth file there would run at
    /// every start without the user ever seeing it. Its packages still import.
    @Test func userSitePthFilesDoNotRun() async throws {
        try await withFolder { folder in
            let path = try await run("python3 -c 'import site; print(site.getusersitepackages())'", in: folder)
            let site = URL(filePath: path.stdout.trimmingCharacters(in: .newlines), directoryHint: .isDirectory)
            try #require(site.path(percentEncoded: false).hasPrefix(PythonCommands.userBase.path(percentEncoded: false)))
            try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
            let marker = folder.appending(path: "pth-ran")
            let pth = site.appending(path: "dusk_test_\(UUID().uuidString).pth")
            let module = site.appending(path: "dusk_user_module.py")
            defer {
                try? FileManager.default.removeItem(at: pth)
                try? FileManager.default.removeItem(at: module)
            }
            try "import os; open(\(String(reflecting: marker.path(percentEncoded: false))), 'w')\n"
                .write(to: pth, atomically: true, encoding: .utf8)
            try "VALUE = 5\n".write(to: module, atomically: true, encoding: .utf8)

            let result = try await run("python3 -c 'import dusk_user_module; print(dusk_user_module.VALUE)'", in: folder)
            #expect(result.stdout == "5\n", "packages in the user site still import")
            #expect(!FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)), "the .pth file ran")
        }
    }

    @Test func stopEndsARunawayCommandAndPythonStaysUsable() async throws {
        try await withFolder { folder in
            let busy = try await run("python3 -c 'while True: pass'", in: folder, timeout: 2)
            #expect(busy.code == nil, "stopped by the timeout")
            #expect(busy.stderr.contains("KeyboardInterrupt"))
            // time.sleep() sleeps in slices, so the interrupt lands instead of waiting 600 s.
            let sleeping = try await run("python3 -c 'from time import sleep; sleep(600)'", in: folder, timeout: 2)
            #expect(sleeping.code == nil)
            #expect(sleeping.stderr.contains("KeyboardInterrupt"), "\(sleeping.stderr)")
            #expect(!sleeping.stderr.contains("left in the background"))
            #expect(try await run("python3 -c 'print(\"alive\")'", in: folder).stdout == "alive\n")
            let invalid = try await run("python3 -c 'import time; time.sleep(-1)'", in: folder)
            #expect(invalid.stderr.hasSuffix("ValueError: sleep length must be non-negative\n"), "\(invalid.stderr)")
        }
    }

    // A command that cannot be stopped keeps running inside the app: the shell refuses every
    // later command until the app restarts.

    @Test func abandonedCommandTaintsTheShell() async throws {
        try await withFolder { folder in
            // Catches every interrupt for 8 s, so the shim abandons it after 3 s; it then ends
            // on its own instead of running for the rest of the test process.
            let program = #"import time\nend = time.monotonic() + 8\nwhile time.monotonic() < end:\n"#
                + #"    try: time.sleep(0.01)\n    except KeyboardInterrupt: pass"#
            let stubborn = try await run("python3 -c 'exec(\"\(program)\")'", in: folder, timeout: 2)
            #expect(stubborn.code == nil)
            #expect(stubborn.stderr.contains("left in the background"), "\(stubborn.stderr)")
            #expect(taint.cause == .pythonAbandoned)
            #expect(stubborn.text.contains(Self.refusal), "the run that taints says so")

            let next = try await run("echo next", in: folder)
            #expect(next.code == nil)
            #expect(next.stdout.isEmpty, "a command ran after the taint")
            #expect(next.text.contains(Self.refusal))
        }
    }

    /// A stopped command whose thread has not returned `stuckAfter` later taints the shell,
    /// and its request is answered then instead of the queue waiting behind it for good. The
    /// stubborn command is Python catching every interrupt for 2.5 s: it ends on its own
    /// before the shim's 3 s abandon, well after this shell's 0.3 s watchdog.
    @Test func aCommandThatKeepsItsThreadAfterStopTaintsTheShell() async throws {
        let taint = ShellTaint()
        let shell = IOSSystemShell(taint: taint, stuckAfter: .milliseconds(300))
        try await withFolder { folder in
            let program = #"import time\nend = time.monotonic() + 2.5\nwhile time.monotonic() < end:\n"#
                + #"    try: time.sleep(0.01)\n    except KeyboardInterrupt: pass"#
            let stuck = try await shell.run(ShellRequest(command: "python3 -c 'exec(\"\(program)\")'", cwd: folder, timeout: 1))
            #expect(taint.cause == .commandAbandoned)
            #expect(stuck.code == nil)
            #expect(stuck.text.contains(Self.refusal), "the run that taints says so")
            let next = try await shell.run(ShellRequest(command: "echo next", cwd: folder, timeout: 5))
            #expect(next.stdout.isEmpty, "a command ran after the taint")
            #expect(next.text.contains(Self.refusal))
        }
    }

    /// Ctrl-C reaches a command waiting for input: input() reads stdin in slices, so the
    /// KeyboardInterrupt lands, the command ends with 130 and the shell stays usable.
    @Test func ctrlCEndsACommandWaitingForInput() async throws {
        try await withFolder { folder in
            let waiting = try await interrupted("python3 -c 'input()'", in: folder, after: .seconds(2))
            #expect(waiting.code == 130)
            #expect(waiting.text.contains("KeyboardInterrupt"), "\(waiting.text)")
            #expect(!waiting.text.contains("left in the background"))
            #expect(taint.cause == nil)
            #expect(try await run("echo next", in: folder).stdout == "next\n")
        }
    }

    /// A thread blocked on a lock (threading.Event().wait()) never sees KeyboardInterrupt:
    /// CPython checks it between bytecodes only. Ctrl-C abandons it, and while it still
    /// runs after the grace the shell is tainted. Documented in NATIVE.md.
    @Test func ctrlCOnABlockedLockTaints() async throws {
        try await withFolder { folder in
            let blocked = try await interrupted("python3 -c 'import threading; threading.Event().wait(9)'", in: folder,
                                                after: .seconds(2))
            #expect(blocked.text.contains("left in the background"), "\(blocked.text)")
            #expect(taint.cause == .pythonAbandoned)
        }
    }

    /// An abandoned command whose thread ends during the drain grace left nothing running:
    /// the shell is not tainted. It catches every interrupt until 5 s after it started; the
    /// shim abandons it at about 4 s (1 s timeout, then 3 s), and the grace lasts 2 s more.
    @Test func anAbandonedCommandThatEndsWithinTheGraceDoesNotTaint() async throws {
        try await withFolder { folder in
            let program = #"import time\nend = time.monotonic() + 5\nwhile time.monotonic() < end:\n"#
                + #"    try: time.sleep(0.01)\n    except KeyboardInterrupt: pass"#
            let stubborn = try await run("python3 -c 'exec(\"\(program)\")'", in: folder, timeout: 1)
            #expect(stubborn.stderr.contains("left in the background"), "\(stubborn.stderr)")
            #expect(taint.cause == nil)
            #expect(try await run("echo next", in: folder).stdout == "next\n")
        }
    }

    /// The middle stage of a pipeline of three ends with its line: at the time limit, or
    /// when the line ends without it (the shell then interrupts it), and nothing of it runs on.
    @Test func aPythonStageInTheMiddleOfAPipelineEndsWithTheLine() async throws {
        try await withFolder { folder in
            let late = folder.appending(path: "late").path(percentEncoded: false)
            let line = "true | python3 -c 'import time; time.sleep(30); open(\(String(reflecting: late)), \"w\")' 2>/dev/null | true"
            let started = Date()
            _ = try await run(line, in: folder, timeout: 2)
            #expect(Date().timeIntervalSince(started) < 10)
            #expect(PythonCommands.running() == 0)
            try await Task.sleep(for: .seconds(1))
            #expect(!FileManager.default.fileExists(atPath: late), "the middle stage ran on after its line")
            #expect(taint.cause == nil)
            #expect(try await run("echo next", in: folder).stdout == "next\n")
        }
    }

    /// A copy of stdout kept open keeps the shell's pipe open: the readers give up 2 s after
    /// the stop instead of blocking the shell's queue for good.
    @Test func leakedOutputDescriptorDoesNotHangTheShell() async throws {
        try await withFolder { folder in
            let started = Date()
            let leaked = try #require(try await finishes(within: 30) {
                try await run("""
                    python3 -c 'import os, sys, time; os.dup(sys.stdout.fileno()); print("before", flush=True); \
                    time.sleep(1e9)'
                    """, in: folder, timeout: 2)
            }, "the shell waited for the leaked pipe")
            #expect(Date().timeIntervalSince(started) < 10)
            #expect(leaked.stdout.hasPrefix("before\n"))
            #expect(leaked.text.contains(uiString("output_abandoned", table: .terminal)))
            #expect(taint.cause == .outputAbandoned)
            #expect(try await run("echo next", in: folder).stdout.isEmpty)
        }
    }

    // MARK: Helpers

    private static var refusal: String { uiString("shell_tainted", table: .terminal) }

    /// `body`'s result, or nil when it is still running after `seconds` (left running).
    private func finishes(within seconds: Int,
                          _ body: @escaping @Sendable () async throws -> ShellOutput) async throws -> ShellOutput? {
        let outcome = Outcome()
        Task {
            do { outcome.set(.success(try await body())) } catch { outcome.set(.failure(error)) }
        }
        for _ in 0..<(seconds * 10) {
            if let result = outcome.get() { return try result.get() }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<ShellOutput, Error>?
        func set(_ value: Result<ShellOutput, Error>) { lock.withLock { result = value } }
        func get() -> Result<ShellOutput, Error>? { lock.withLock { result } }
    }

    /// Runs `command` as a typed line (its stdin is the terminal's keyboard, never written)
    /// and presses Ctrl-C `after` it started. The output comes from the events: a typed
    /// line's output is not kept.
    private func interrupted(_ command: String, in folder: URL, after delay: Duration) async throws -> ShellOutput {
        let printed = Printed()
        let request = ShellRequest(command: command, cwd: folder, timeout: 60, input: ShellInput())
        let running = Task { [shell] in try await shell.run(request) { event in printed.add(event) } }
        try await Task.sleep(for: delay)
        shell.interrupt()
        var output = try await running.value
        output.text = printed.text
        return output
    }

    private final class Printed: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ event: ShellEvent) { if case let .output(chunk) = event { lock.withLock { data.append(chunk) } } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    private func run(_ command: String, in folder: URL, timeout: Int = 60) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: timeout))
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}
