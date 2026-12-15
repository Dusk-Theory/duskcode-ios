// `python3` in the built-in shell: CPython runs in the app process, one sub-interpreter per
// command (scripts/python/python3_ios.c). These tests run real commands through
// IOSSystemShell and ios_system and check output, exit status, and that nothing of one
// command reaches the next.
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized)
struct PythonCommandTests {
    private let shell = IOSSystemShell()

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

    @Test func userSiteAndPythonPathComeFromTheEnvironment() async throws {
        try await withFolder { folder in
            let lib = folder.appending(path: "lib", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
            try "VALUE = 7\n".write(to: lib.appending(path: "dusk_extra.py"), atomically: true, encoding: .utf8)
            let found = try await run("PYTHONPATH=lib python3 -c 'import dusk_extra; print(dusk_extra.VALUE)'", in: folder)
            #expect(found.stdout == "7\n")
            let isolated = try await run("PYTHONPATH=lib python3 -I -c 'import dusk_extra'", in: folder)
            #expect(isolated.code == 1, "-I ignores PYTHONPATH")
            let user = try await run("python3 -c 'import site; print(site.ENABLE_USER_SITE, site.getuserbase())'", in: folder)
            #expect(user.stdout == "True \(PythonCommands.userBase.path(percentEncoded: false))\n")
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

    // MARK: Helpers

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
