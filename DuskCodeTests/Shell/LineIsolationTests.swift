// Lines side by side keep their own environment and folder: background jobs that `export`,
// `cd` and `sleep` the whole time, while foreground lines check what they see, and the jobs
// check what they see in turn. Commands get absolute paths here: the working directory under
// the lines is the process' (Packages/IOSSystem/NATIVE.md, Lines side by side).
import DuskCore
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .oneShellTestAtATime)
struct LineIsolationTests {
    private let shell = IOSSystemShell()

    @Test func linesBesideBusyJobsKeepTheirEnvironmentAndFolder() async throws {
        try await withFolder { folder in
            let stop = folder.appending(path: "stop")
            let jobs = try (0..<3).map { try startBusyJob($0, in: folder, until: stop) }
            defer { jobs.forEach { $0.line.cancel() } }
            try await eventually("every job has started its loop") { jobs.allSatisfy { $0.printed.contains("round") } }

            let lib = folder.appending(path: "lib", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
            try "VALUE = 7\n".write(to: lib.appending(path: "dusk_extra.py"), atomically: true, encoding: .utf8)
            for round in 0..<3 {
                try await environmentIsTheLines(in: folder, round: round)
                try await folderIsTheLines(in: folder)
                try await commandsSeeTheLinesVariables(in: folder, lib: lib, round: round)
            }
            #expect(jobs.allSatisfy { !$0.ended }, "a job ended before the foreground lines were done")

            try Data().write(to: stop)
            try await eventually("every job has ended") { jobs.allSatisfy(\.ended) }
            for job in jobs {
                #expect(job.end == .exited(0), "\(job.printed)")
                #expect(!job.printed.contains("moved"), "\(job.printed)")
                #expect(job.printed.hasSuffix("job \(job.index) job /private/var/tmp\n"), "\(job.printed)")
            }
        }
    }

    // MARK: Foreground checks

    /// A new line starts from the process environment: none of the jobs' exports.
    private func environmentIsTheLines(in folder: URL, round: Int) async throws {
        let output = try await run("env", in: folder)
        var variables: [String: String] = [:]
        for line in output.stdout.split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            variables[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        #expect(variables["HOME"] == NSHomeDirectory(), "round \(round)")
        #expect(variables["PATH"] == IOSSystemShell.searchPath, "round \(round)")
        #expect(variables["SSHPASS"] == nil && variables["DUSK_EXPORTED"] == nil && variables["DUSK_ROUND"] == nil,
                "round \(round): \(output.stdout)")
        #expect(variables["PWD"] == folder.path(percentEncoded: false).trimmingSuffix("/"), "round \(round)")

        let exported = try await run("export DUSK_EXPORTED=fg\(round); printenv DUSK_EXPORTED; sh -c 'echo nested=$DUSK_EXPORTED'",
                                     in: folder)
        #expect(exported.stdout == "fg\(round)\nnested=fg\(round)\n", "\(exported.text)")
    }

    /// The line's folder is its own, whatever folder the jobs went to.
    private func folderIsTheLines(in folder: URL) async throws {
        let sub = folder.appending(path: "sub", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let path = folder.path(percentEncoded: false).trimmingSuffix("/")
        let moved = try await run("pwd; cd sub && pwd && echo \"$PWD\"", in: folder)
        #expect(moved.stdout == "\(path)\n\(path)/sub\n\(path)/sub\n", "\(moved.text)")
        let relative = try #require(WorkingFolder.relative(folder, in: IOSSystemShell.workspace))
        #expect(moved.folder == relative + "/sub", "\(String(describing: moved.folder))")
        let back = try await run("cd sub; cd ..; pwd", in: folder)
        #expect(back.stdout == "\(path)\n" && back.folder == relative, "\(back.text)")
    }

    /// ssh-keygen, Python and perl read the variables of their own line.
    private func commandsSeeTheLinesVariables(in folder: URL, lib: URL, round: Int) async throws {
        let key = folder.appending(path: "key\(round)").path(percentEncoded: false)
        let made = try await run("SSHPASS='unit pass' ssh-keygen -q -t ed25519 -C round -f '\(key)'", in: folder)
        #expect(made.code == 0, "\(made.text)")
        let read = try await run("SSHPASS='unit pass' ssh-keygen -y -f '\(key)'", in: folder)
        #expect(read.code == 0 && read.stdout.hasPrefix("ssh-ed25519 "), "\(read.text)")

        let python = try await run("""
            env PYTHONPATH='\(lib.path(percentEncoded: false))' python3 -c 'import dusk_extra; print(dusk_extra.VALUE)'
            """, in: folder)
        #expect(python.stdout == "7\n", "\(python.text)")
        let perl = try await run("DUSK_PERL=p\(round) perl -e 'print \"$ENV{DUSK_PERL} $ENV{HOME}\\n\"'", in: folder)
        #expect(perl.stdout == "p\(round) \(NSHomeDirectory())\n", "\(perl.text)")
    }

    // MARK: Jobs

    /// A job in a folder of its own that exports and changes folder until `stop` exists, says
    /// when its folder is not where it went, and ends with what its environment holds.
    private func startBusyJob(_ index: Int, in folder: URL, until stop: URL) throws -> BusyJob {
        let home = folder.appending(path: "job\(index)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home.appending(path: "a"), withIntermediateDirectories: true)
        let path = home.path(percentEncoded: false).trimmingSuffix("/")
        let script = """
            export HOME=/private/var/tmp SSHPASS=job DUSK_EXPORTED=job PATH="$PATH:\(path)"; i=0
            while [ ! -f '\(stop.path(percentEncoded: false))' ] && [ $i -lt 120 ]; do
              cd a; export DUSK_ROUND=$i; echo round $i; sleep 0.2
              [ "$(pwd)" = '\(path)/a' ] || echo "moved to $(pwd)"; cd ..; i=$((i + 1))
            done
            echo job \(index) "$SSHPASS" "$HOME"
            """
        let job = BusyJob(index: index)
        let line = try shell.background(ShellRequest(command: script, cwd: home, timeout: 120))
        line.adopt(output: { data, _ in job.print(data) }, done: { job.finish($0) })
        job.line = line
        return job
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 60))
    }

    private func eventually(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition() {
            guard Date() < deadline else { throw ShellFailure(message: "not after 20 s: \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-lines-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}

/// A background job's output and end, gathered from its thread.
private final class BusyJob: @unchecked Sendable {
    let index: Int
    var line: (any BackgroundLine)! {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    private let lock = NSLock()
    private var stored: (any BackgroundLine)?
    private var output = Data()
    private var ending: JobEnd?

    init(index: Int) { self.index = index }

    func print(_ data: Data) { lock.withLock { output.append(data) } }
    func finish(_ end: JobEnd) { lock.withLock { ending = end } }
    var printed: String { lock.withLock { String(decoding: output, as: UTF8.self) } }
    var end: JobEnd? { lock.withLock { ending } }
    var ended: Bool { end != nil }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
