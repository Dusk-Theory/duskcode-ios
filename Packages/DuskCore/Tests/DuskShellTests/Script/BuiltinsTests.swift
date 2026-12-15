import Foundation
import Testing
@testable import DuskShell

/// Words as the parser gives them for an unquoted command line.
private func bare(_ texts: String...) -> [ScriptWord] {
    texts.map { ScriptWord(text: $0, bare: true) }
}

private let root = URL(filePath: "/", directoryHint: .isDirectory)

private func run(_ args: String..., cwd: URL = root, home: URL = root, last: Int32 = 0) -> BuiltinResult {
    Builtins.run(args, cwd: cwd, home: home, last: last)
}

@Suite struct Redirections {
    private func redirect(_ words: [ScriptWord]) -> BuiltinRedirect? {
        Builtins.redirections(words)?.redirect
    }

    @Test func separatesTargetsFromArguments() throws {
        let parsed = try #require(Builtins.redirections(bare("printf", "x", ">f", "y")))
        #expect(parsed.args == ["printf", "x", "y"])
        #expect(parsed.redirect == BuiltinRedirect(out: .file("f", append: false), err: .stderr))
    }

    @Test func readsEveryOperator() {
        #expect(redirect(bare("a", ">", "f")) == BuiltinRedirect(out: .file("f", append: false)))
        #expect(redirect(bare("a", ">>f")) == BuiltinRedirect(out: .file("f", append: true)))
        #expect(redirect(bare("a", "1>f")) == BuiltinRedirect(out: .file("f", append: false)))
        #expect(redirect(bare("a", "1>>f")) == BuiltinRedirect(out: .file("f", append: true)))
        #expect(redirect(bare("a", "2>f")) == BuiltinRedirect(err: .file("f", append: false)))
        #expect(redirect(bare("a", "2>>", "f")) == BuiltinRedirect(err: .file("f", append: true)))
        #expect(redirect(bare("a", "&>f")) == BuiltinRedirect(out: .file("f", append: false), err: .file("f", append: false)))
        #expect(redirect(bare("a", "&>>f")) == BuiltinRedirect(out: .file("f", append: true), err: .file("f", append: true)))
        #expect(redirect(bare("a", ">&2")) == BuiltinRedirect(out: .stderr, err: .stderr))
        #expect(redirect(bare("a", "1>&2")) == BuiltinRedirect(out: .stderr, err: .stderr))
        #expect(redirect(bare("a", "2>&1")) == BuiltinRedirect(out: .stdout, err: .stdout))
    }

    @Test func appliesDuplicationsInOrder() {
        #expect(redirect(bare("a", ">f", "2>&1")) == BuiltinRedirect(out: .file("f", append: false), err: .file("f", append: false)))
        #expect(redirect(bare("a", "2>&1", ">f")) == BuiltinRedirect(out: .file("f", append: false), err: .stdout))
    }

    @Test func takesTheTargetAsWrittenAndQuotedOperatorsAsArguments() throws {
        let quoted = [ScriptWord(text: "a", bare: true), ScriptWord(text: ">", bare: false), ScriptWord(text: "b", bare: true)]
        #expect(Builtins.redirections(quoted)?.args == ["a", ">", "b"])
        let target = [ScriptWord(text: ">", bare: true), ScriptWord(text: "my file", bare: false)]
        #expect(redirect(target) == BuiltinRedirect(out: .file("my file", append: false)))
    }

    @Test func failsWithoutATarget() {
        #expect(Builtins.redirections(bare("a", ">")) == nil)
        #expect(Builtins.redirections(bare("a", "2>>")) == nil)
    }
}

@Suite struct SimpleBuiltins {
    @Test func trueFalseAndColon() {
        #expect(run("true") == BuiltinResult(status: 0))
        #expect(run(":", "ignored") == BuiltinResult(status: 0))
        #expect(run("false") == BuiltinResult(status: 1))
    }

    @Test func exitStopsWithTheGivenOrLastStatus() {
        #expect(run("exit", last: 4) == BuiltinResult(status: 4, exit: true))
        #expect(run("exit", "7") == BuiltinResult(status: 7, exit: true))
        #expect(run("exit", "256").status == 0)
        #expect(run("exit", "-1").status == 255)
        #expect(run("exit", "x") == BuiltinResult(status: 2, stderr: "exit: x: numeric argument required\n", exit: true))
        #expect(run("exit", "99999999999").status == 2)
    }

    @Test func unknownNameIsNotFound() {
        #expect(run("nope") == BuiltinResult(status: 127, stderr: "nope: command not found\n"))
        #expect(Builtins.names == ["cd", "exit", "true", "false", ":", "test", "[", "printf", "umask"])
    }
}

@Suite(.serialized) struct Umask {
    @Test func printsAndSetsTheMask() {
        let saved = umask(0o022)
        defer { umask(saved) }
        #expect(run("umask") == BuiltinResult(status: 0, stdout: "0022\n"))
        #expect(run("umask", "027") == BuiltinResult(status: 0))
        #expect(run("umask").stdout == "0027\n")
        #expect(run("umask", "9") == BuiltinResult(status: 1, stderr: "umask: 9: invalid mask\n"))
        #expect(run("umask").stdout == "0027\n")
    }
}

@Suite struct ChangeDirectory {
    @Test func entersRelativeAndAbsoluteFolders() throws {
        let folder = try TemporaryFolder()
        try folder.make("a/b")
        let base = folder.url
        #expect(run("cd", "a", cwd: base).cwd == base.appending(path: "a/").standardizedFileURL)
        #expect(run("cd", "a/b/..", cwd: base).cwd == base.appending(path: "a/").standardizedFileURL)
        #expect(run("cd", base.appending(path: "a/b").path, cwd: root).cwd == base.appending(path: "a/b/").standardizedFileURL)
        #expect(run("cd", "-P", "a", cwd: base).cwd == base.appending(path: "a/").standardizedFileURL)
    }

    @Test func goesHomeWithoutAnArgument() throws {
        let folder = try TemporaryFolder()
        let result = run("cd", cwd: root, home: folder.url)
        #expect(result.status == 0 && result.cwd?.path == folder.url.standardizedFileURL.path)
    }

    @Test func refusesMissingFoldersAndFiles() throws {
        let folder = try TemporaryFolder()
        try folder.write("file", "x")
        #expect(run("cd", "missing", cwd: folder.url) == BuiltinResult(status: 1, stderr: "cd: missing: No such file or directory\n"))
        #expect(run("cd", "file", cwd: folder.url).status == 1)
    }
}

@Suite struct TestBuiltin {
    private func check(_ args: String..., cwd: URL = root) -> Int32 {
        Builtins.run(["test"] + args, cwd: cwd, home: root, last: 0).status
    }

    @Test func stringForms() {
        #expect(check() == 1)
        #expect(check("x") == 0 && check("") == 1)
        #expect(check("-n", "x") == 0 && check("-n", "") == 1 && check("-n") == 0)
        #expect(check("-z", "") == 0 && check("-z", "x") == 1)
        #expect(check("a", "=", "a") == 0 && check("a", "==", "b") == 1 && check("a", "!=", "b") == 0)
        #expect(check("!", "x") == 1 && check("!", "a", "=", "b") == 0 && check("!", "!", "x") == 0)
    }

    @Test func integerComparisons() {
        #expect(check("1", "-eq", " 1") == 0 && check("1", "-ne", "1") == 1)
        #expect(check("1", "-lt", "2") == 0 && check("2", "-le", "2") == 0)
        #expect(check("3", "-gt", "2") == 0 && check("2", "-ge", "3") == 1)
        #expect(check("a", "-eq", "1") == 2)
    }

    @Test func andOrBindOrLoosest() {
        #expect(check("x", "-a", "") == 1 && check("x", "-o", "") == 0)
        #expect(check("", "-a", "x", "-o", "x") == 0)
        #expect(check("x", "-o", "a", "-zz", "b") == 2)
    }

    @Test func fileTests() throws {
        let folder = try TemporaryFolder()
        try folder.make("dir")
        try folder.write("full", "data")
        try folder.write("empty", "")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appending(path: "link").path, withDestinationPath: "full")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.appending(path: "full").path)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: folder.url.appending(path: "empty").path)
        let cwd = folder.url
        #expect(check("-e", "full", cwd: cwd) == 0 && check("-e", "missing", cwd: cwd) == 1)
        #expect(check("-f", "full", cwd: cwd) == 0 && check("-f", "dir", cwd: cwd) == 1)
        #expect(check("-d", "dir", cwd: cwd) == 0 && check("-d", "full", cwd: cwd) == 1)
        #expect(check("-s", "full", cwd: cwd) == 0 && check("-s", "empty", cwd: cwd) == 1)
        #expect(check("-L", "link", cwd: cwd) == 0 && check("-h", "full", cwd: cwd) == 1)
        #expect(check("-f", "link", cwd: cwd) == 0)
        #expect(check("-r", "empty", cwd: cwd) == 0 && check("-w", "empty", cwd: cwd) == 1)
        #expect(check("-x", "full", cwd: cwd) == 0 && check("-x", "empty", cwd: cwd) == 1)
        #expect(check("-e", cwd.appending(path: "full").path, cwd: root) == 0)
        #expect(check("-q", "full", cwd: cwd) == 2)
    }

    @Test func bracketNeedsItsClose() {
        #expect(Builtins.run(["[", "x", "]"], cwd: root, home: root, last: 0) == BuiltinResult(status: 0))
        #expect(Builtins.run(["[", "]"], cwd: root, home: root, last: 0).status == 1)
        #expect(Builtins.run(["[", "x"], cwd: root, home: root, last: 0) == BuiltinResult(status: 2, stderr: "[: missing ]\n"))
        #expect(Builtins.run(["[", "a", "b", "c", "d", "]"], cwd: root, home: root, last: 0)
            == BuiltinResult(status: 2, stderr: "[: unsupported expression\n"))
    }
}

@Suite struct Printf {
    private func printf(_ format: String, _ args: String...) -> String {
        Builtins.run(["printf", format] + args, cwd: root, home: root, last: 0).stdout
    }

    @Test func needsAFormat() {
        #expect(run("printf") == BuiltinResult(status: 2, stderr: "usage: printf format [arguments]\n"))
    }

    @Test func escapes() {
        #expect(printf("a\\nb\\tc\\\\d\\r\\a\\b\\f\\v") == "a\nb\tc\\d\r\u{07}\u{08}\u{0C}\u{0B}")
        #expect(printf("\\101\\0101\\7") == "AA\u{07}")
        #expect(printf("\\q") == "\\q")
        #expect(printf("end\\") == "end\\")
    }

    @Test func conversions() {
        #expect(printf("%s-%s", "a", "b") == "a-b")
        #expect(printf("%b", "x\\ty") == "x\ty")
        #expect(printf("%c", "hello") == "h")
        #expect(printf("%d %i %u", "42", " 7", "3") == "42 7 3")
        #expect(printf("%o %x %X", "8", "255", "255") == "10 ff FF")
        #expect(printf("%d", "'A") == "65")
        #expect(printf("%d", "x") == "0")
        #expect(printf("100%%") == "100%")
        #expect(printf("%q") == "%q")
        #expect(printf("50%") == "50%")
        #expect(printf("%5") == "%5")
    }

    @Test func widthPrecisionAndFlags() {
        #expect(printf("[%5s]", "ab") == "[   ab]")
        #expect(printf("[%-5s]", "ab") == "[ab   ]")
        #expect(printf("[%.2s]", "abcd") == "[ab]")
        #expect(printf("[%05d]", "42") == "[00042]")
        #expect(printf("[%-4d]", "7") == "[7   ]")
        #expect(printf("[%+d]", "7") == "[+7]")
    }

    /// Regression: the output is built in memory, so a huge width crashed the app.
    @Test func refusesHugeFieldsWithoutBuildingThem() {
        let limit = Builtins.fieldLimit
        #expect(printf("%\(limit)s", "x").count == limit)
        for format in ["%\(limit + 1)s", "%.\(limit + 1)s", "%999999999999999999999d", "%1.99999999b", "ok %9999999x"] {
            #expect(run("printf", format, "1") == BuiltinResult(status: 1, stderr: "printf: field width or precision over \(limit)\n"),
                    "\(format)")
        }
        #expect(printf("%%%99999999999") == "%%99999999999")
    }

    @Test func reusesTheFormatAndFillsMissingArguments() {
        #expect(printf("%s\\n", "a", "b", "c") == "a\nb\nc\n")
        #expect(printf("%s=%s;", "a") == "a=;")
        #expect(printf("%s %d|") == " 0|")
        #expect(printf("plain", "extra") == "plain")
    }
}
