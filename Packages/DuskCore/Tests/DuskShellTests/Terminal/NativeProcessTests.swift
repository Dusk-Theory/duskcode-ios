#if os(macOS)
import DuskShell
import Foundation
import Testing

struct NativeProcessTests {
    private let env = ["PATH": "/usr/bin:/bin", "DUSK_TEST": "a b"]

    @Test func streamsStatusAndDirectory() throws {
        let cwd = FileManager.default.temporaryDirectory.appending(path: "dusk '$(x) " + UUID().uuidString)
        try FileManager.default.createDirectory(at: cwd.appending(path: "nested"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cwd) }
        var stdout = Data(), stderr = Data()
        let result = try NativeProcess().run(executable: "/bin/sh",
            command: #"cd nested && printf '%s' "$DUSK_TEST"; printf oops >&2; exit 9"#,
            cwd: cwd, environment: env, timeout: 3) { data, error in
            if error { stderr += data } else { stdout += data }
        }
        #expect(stdout == Data("a b".utf8))
        #expect(stderr == Data("oops".utf8))
        #expect(result.status == 9)
        #expect(result.directory?.lastPathComponent == "nested")
    }

    @Test func acceptsInteractiveInput() throws {
        let process = NativeProcess()
        let keyboard = Pipe()
        try keyboard.fileHandleForWriting.write(contentsOf: Data("sample\n".utf8))
        var bytes = Data()
        let result = try process.run(executable: "/bin/sh", command: #"test -t 0 && read word && printf 'got-%s' "$word""#,
            cwd: .temporaryDirectory, environment: env, input: keyboard.fileHandleForReading.fileDescriptor,
            timeout: 3) { data, _ in bytes += data }
        #expect(result.status == 0)
        #expect(String(decoding: bytes, as: UTF8.self).contains("got-sample"))
    }

    @Test func deadlineStopsProcessGroup() throws {
        #expect(throws: POSIXError(.ETIMEDOUT)) {
            try NativeProcess().run(executable: "/bin/sh", command: "sleep 15 | cat", cwd: .temporaryDirectory,
                                    environment: env, timeout: 1) { _, _ in }
        }
    }

    @Test func interruptionAndCancellationAreScopedToOneGroup() throws {
        for cancel in [false, true] {
            let process = NativeProcess()
            let result = try process.run(executable: "/bin/sh", command: "printf ready; exec sleep 15",
                cwd: .temporaryDirectory, environment: env, timeout: 3) { _, _ in
                    if cancel { process.stop() } else { process.interrupt() }
                }
            #expect(result.status == (cancel ? 137 : 130))
        }
    }

    @Test func largeOutputAndNonInteractiveInput() throws {
        var count = 0
        let result = try NativeProcess().run(executable: "/bin/sh",
            command: "if read line; then exit 1; fi; head -c 262144 /dev/zero",
            cwd: .temporaryDirectory, environment: env, timeout: 3) { data, _ in count += data.count }
        #expect(result.status == 0)
        #expect(count == 262144)
    }

    @Test func unavailableExecutableDoesNotRunTheCommand() {
        #expect(throws: POSIXError(.ENOENT)) {
            try NativeProcess().run(executable: "/missing-dusk-shell", command: "true", cwd: .temporaryDirectory,
                                    environment: env, timeout: 1) { _, _ in }
        }
    }
}
#endif
