// dash runs as a thread of the app: what it does to descriptors, limits and signals is done
// to the whole app. These tests check that the shell's descriptors 3-9 are its own
// (dash-*-private-descriptors.patch) and that ulimit and traps leave the app's limits and
// signal handlers alone (dash-*-script-only-builtins.patch).
import Darwin
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .oneShellTestAtATime)
struct DashContainmentTests {
    private let shell = IOSSystemShell()

    /// `exec N>&-` and `exec N>file` leave the app's descriptors 3-9 as they were: open, and
    /// still the same file.
    @Test func redirectionsLeaveTheAppsDescriptorsAlone() async throws {
        // Make sure the app holds at least one descriptor in 3-9 (open takes the lowest free).
        var held: [Int32] = []
        defer { held.forEach { close($0) } }
        while Self.identities().isEmpty {
            let fd = open("/dev/null", O_RDONLY)
            try #require(fd >= 0 && fd < 10)
            held.append(fd)
        }
        let before = Self.identities()
        try await withFolder { folder in
            let closing = try await run("exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; echo closed", in: folder)
            #expect(closing.stdout == "closed\n", "\(closing.text)")
            let pointing = try await run("exec 3>a 4>a 5>a 6>a 7>a 8>a 9>a; echo pointed", in: folder)
            #expect(pointing.stdout == "pointed\n", "\(pointing.text)")
            let swapping = try await run("echo x 5>b; echo y 7<b", in: folder)
            #expect(swapping.stdout == "x\ny\n", "\(swapping.text)")
        }
        #expect(Self.identities() == before)
    }

    /// The shell's own 3-9 work as in any shell within a line.
    @Test func theShellsDescriptorsWorkWithinALine() async throws {
        try await withFolder { folder in
            let swapped = try await run("sh -c 'echo out; echo err >&2' 3>&1 1>&2 2>&3", in: folder)
            #expect(swapped.stdout == "err\n", "\(swapped.text)")
            #expect(swapped.stderr == "out\n", "\(swapped.text)")
            let kept = try await run("exec 4>f; echo one >&4; echo two >&4; exec 4>&-; cat f", in: folder)
            #expect(kept.stdout == "one\ntwo\n", "\(kept.text)")
            let read = try await run("printf 'a\\nb\\n' > g; exec 6<g; read x <&6; read y <&6; echo \"$y$x\"", in: folder)
            #expect(read.stdout == "ba\n", "\(read.text)")
        }
    }

    /// A descriptor the shell did not open is refused, and one past 9 (the app's) is not a
    /// descriptor dash takes at all.
    @Test func otherDescriptorsAreRefused() async throws {
        try await withFolder { folder in
            for line in ["echo hi >&5", "echo hi >&12", "cat <&12", "exec 3>&20"] {
                let ran = try await run(line + "; echo \"status $?\"", in: folder)
                #expect(!ran.stdout.contains("hi"), "\(line): \(ran.text)")
                #expect(ran.stderr.contains(line.contains("5") ? "Bad file descriptor" : "Bad fd number"),
                        "\(line): \(ran.stderr)")
            }
        }
    }

    /// ulimit shows the limit and never sets it: `ulimit -t 1` ended the app.
    @Test func ulimitShowsAndSetsNothing() async throws {
        var limit = rlimit()
        getrlimit(RLIMIT_CPU, &limit)
        try await withFolder { folder in
            let shown = try await run("ulimit -t", in: folder)
            let ran = try await run("ulimit -t 1; echo \"status $?\"; ulimit -t", in: folder)
            #expect(ran.stdout == shown.stdout + "status 0\n" + shown.stdout, "\(ran.text)")
        }
        var after = rlimit()
        getrlimit(RLIMIT_CPU, &after)
        #expect(after.rlim_cur == limit.rlim_cur)
        #expect(after.rlim_max == limit.rlim_max)
    }

    /// A trap is the script's: `trap` lists it and EXIT runs it, but the app's handlers stay
    /// as they were (`trap '' INT` ignored every Ctrl-C; clearing a trap left SIGINT at its
    /// default, which ends the app).
    @Test func trapsLeaveTheAppsSignalHandlersAlone() async throws {
        try await withFolder { folder in
            _ = try await run("true", in: folder)
            let before = Self.handlers()
            let set = try await run("trap 'echo caught' INT HUP TERM; trap '' QUIT; trap", in: folder)
            #expect(set.code == 0, "\(set.text)")
            #expect(set.stdout.contains("trap -- 'echo caught' INT"), "\(set.text)")
            #expect(Self.handlers() == before)
            let cleared = try await run("trap 'echo caught' INT; trap - INT; echo \"status $?\"", in: folder)
            #expect(cleared.stdout == "status 0\n", "\(cleared.text)")
            #expect(Self.handlers() == before)
            let exit = try await run("trap 'echo bye' EXIT; echo hi", in: folder)
            #expect(exit.stdout == "hi\nbye\n", "\(exit.text)")
        }
    }

    // MARK: Helpers

    /// The process' handlers of the signals a script may trap.
    private static func handlers() -> [Int32: UInt] {
        var result: [Int32: UInt] = [:]
        for signal in [SIGINT, SIGHUP, SIGTERM, SIGQUIT, SIGCHLD] {
            var action = sigaction()
            sigaction(signal, nil, &action)
            result[signal] = unsafeBitCast(action.__sigaction_u.__sa_handler, to: UInt.self)
        }
        return result
    }

    /// The open descriptors 3-9 of the process and the file each one is (device, inode).
    private static func identities() -> [Int32: [UInt64]] {
        var result: [Int32: [UInt64]] = [:]
        for fd: Int32 in 3...9 {
            var info = stat()
            if fstat(fd, &info) == 0 { result[fd] = [UInt64(UInt32(bitPattern: info.st_dev)), info.st_ino] }
        }
        return result
    }

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30))
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-fds-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}
