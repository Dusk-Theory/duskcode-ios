import Foundation
import Testing
@testable import DuskShell

/// Exact equality by Unicode scalar: `String ==` treats canonically equivalent strings as
/// equal, and the parser must not change a single scalar.
private func same(_ a: String, _ b: String) -> Bool {
    a.unicodeScalars.elementsEqual(b.unicodeScalars)
}

private func words(_ text: String) -> [ScriptWord] {
    ShellScript.words(text, home: "/home", pwd: "/work", status: 0)
}

@Suite struct ShellScriptRegressions {
    /// A quote or operator followed by a combining mark is one Character; read by
    /// Character, `'́; rm x` was an unquoted list of two commands, while sh sees one.
    @Test func quotesAndOperatorsJoinedToTheNextScalarStillCount() {
        #expect(ShellScript.steps("echo '\u{301}; rm x'") == [ScriptStep(join: .always, text: "echo '\u{301}; rm x'")])
        #expect(ShellScript.steps("a;\u{301}b").map(\.text) == ["a", "\u{301}b"])
        #expect(ShellScript.steps("a &&\u{FE0F} b").map(\.join) == [.always, .and])
        #expect(words("'a\u{301}' \"\u{301}\"").map(\.text) == ["a\u{301}", "\u{301}"])
        #expect(words("a\\'\u{301}").map(\.text) == ["a'\u{301}"])
        #expect(ShellScript.hasPipe("a |\u{301} b"))
        #expect(!ShellScript.hasPipe("a '|\u{301}'"))
    }
}

/// Properties over generated input: 3 fixed seeds × 400 cases each (`Property`).
@Suite struct ShellScriptProperties {
    /// `x` in single quotes, `'` written as `'\''`, by Unicode scalar as sh reads it.
    private func singleQuoted(_ text: String) -> String {
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in text.unicodeScalars {
            if scalar == "'" { quoted.append(contentsOf: "'\\''".unicodeScalars) } else { quoted.append(scalar) }
        }
        quoted.append("'")
        return String(quoted)
    }

    /// `x` single-quoted and read back by the parser is x, as one quoted word, for any
    /// string, also as an argument inside a list.
    @Test func singleQuotedWordsRoundTripThroughTheParser() {
        Property.check { rng, seed, index in
            let text = rng.string(maxLength: 40)
            let quoted = singleQuoted(text)
            let label = "seed \(seed) case \(index): \(text.debugDescription)"
            let word = words(quoted)
            #expect(word.count == 1 && word.first.map { same($0.text, text) && !$0.bare } == true, "\(label)")
            let steps = ShellScript.steps("true; cmd " + quoted + " && x")
            #expect(steps.count == 3 && steps.map(\.join) == [.always, .always, .and], "\(label)")
            if steps.count == 3 {
                #expect(same(steps[1].text, "cmd " + quoted), "\(label)")
                let parsed = words(steps[1].text)
                #expect(parsed.count == 2 && same(parsed[1].text, text), "\(label)")
            }
        }
    }

    /// The parser is total: every input gives steps that are trimmed and not empty, and
    /// words, pipes and redirections can be read from each step.
    @Test func parserIsTotal() {
        Property.check { rng, seed, index in
            let line = rng.string(maxLength: 120)
            for step in ShellScript.steps(line) {
                #expect(!step.text.isEmpty && step.text == step.text.trimmingCharacters(in: .whitespaces),
                        "seed \(seed) case \(index): \(line.debugDescription)")
                let parsed = words(step.text)
                _ = ShellScript.hasPipe(step.text)
                _ = Builtins.redirections(parsed)
            }
        }
    }

    /// Without quotes, escapes, `$`, `~`, `#` or list operators the parser only splits:
    /// one step, words at whitespace.
    @Test func plainTextOnlySplitsAtWhitespace() {
        let special: Set<Unicode.Scalar> = ["'", "\"", "\\", "$", "~", "#", ";", "\n", "&", "|"]
        Property.check { rng, seed, index in
            let line = String(String.UnicodeScalarView(rng.string(maxLength: 60).unicodeScalars.filter { !special.contains($0) }))
            let expected = line.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace })
                .map { String(String.UnicodeScalarView($0)) }
            let label = "seed \(seed) case \(index): \(line.debugDescription)"
            let parsed = words(line)
            #expect(parsed.count == expected.count && zip(parsed, expected).allSatisfy { same($0.text, $1) && $0.bare }, "\(label)")
            #expect(ShellScript.steps(line).count <= 1, "\(label)")
        }
    }
}

/// Command lines built from shell tokens, mixed quotes, operators, control characters and
/// joining scalars, through the whole path IOSSystemShell takes before running anything.
@Suite struct ShellScriptFuzz {
    private static let tokens = ["echo", "test", "[", "]", "printf", "cd", "exit", "true", "x", "-f", "%s", "\\n",
                                 "'", "\"", "\\", "$", "${", "}", "$?", "$HOME", "${PWD}", "~", "~/", "#",
                                 ";", "&&", "||", "|", "&", ">", ">>", "2>", "2>&1", ">&2", "&>", "<",
                                 " ", "  ", "\t", "\n", "\r\n", "\0", "\u{1B}[0m", "\u{7F}", "\u{301}", "\u{200D}",
                                 "\u{FE0F}", "\u{202E}", "é", "日本", "👩‍💻"]

    private static func line(_ rng: inout SplitMix64) -> String {
        var line = ""
        for _ in 0..<rng.int(0...40) {
            line += rng.int(0...7) == 0 ? rng.string(maxLength: 6) : rng.pick(tokens)
        }
        return line
    }

    /// 3 seeds × 2000 lines; no crash, and the whole run stays within a time bound (each
    /// line is at most a few hundred scalars).
    @Test func randomCommandLinesParseInBoundedTime() {
        let clock = ContinuousClock()
        var slowest = Duration.zero
        let total = clock.measure {
            for seed in Property.seeds {
                var rng = SplitMix64(seed: seed)
                for _ in 0..<2000 {
                    let line = Self.line(&rng)
                    let elapsed = Property.time(within: .milliseconds(50)) {
                        for step in ShellScript.steps(line) {
                            let parsed = words(step.text)
                            if let first = parsed.first, first.bare, Builtins.names.contains(first.text),
                               !ShellScript.hasPipe(step.text) {
                                _ = Builtins.redirections(parsed)
                            }
                        }
                    }
                    slowest = max(slowest, elapsed)
                }
            }
        }
        #expect(slowest < .milliseconds(50))
        #expect(total < .seconds(10))
    }

    /// 3 seeds × 2000 lines that start with a builtin, run as IOSSystemShell runs them
    /// (umask aside: it changes the process). No crash, a status sh could return.
    @Test func randomBuiltinCallsRunInBoundedTime() throws {
        let folder = try TemporaryFolder()
        try folder.write("file", "x")
        let builtins = Builtins.names.subtracting(["umask"]).sorted()
        var slowest = Duration.zero
        for seed in Property.seeds {
            var rng = SplitMix64(seed: seed)
            for index in 0..<2000 {
                let line = rng.pick(builtins) + " " + Self.line(&rng)
                var results: [BuiltinResult] = []
                let elapsed = Property.time(within: .milliseconds(50)) {
                    results = []
                    for step in ShellScript.steps(line) {
                        let parsed = words(step.text)
                        guard let first = parsed.first, first.bare, builtins.contains(first.text),
                              !ShellScript.hasPipe(step.text), let call = Builtins.redirections(parsed) else { continue }
                        results.append(Builtins.run(call.args, cwd: folder.url, home: folder.url, last: 0))
                    }
                }
                for result in results {
                    #expect((0...255).contains(result.status), "seed \(seed) case \(index): \(line.debugDescription)")
                    _ = try #require(result.stdout.utf8.count <= 1 << 20)
                }
                slowest = max(slowest, elapsed)
            }
        }
        #expect(slowest < .milliseconds(50))
    }

    /// Long input: the parser is linear, so 200 000 scalars of operators and quotes take
    /// well under a second.
    @Test func longLinesStayLinear() {
        let clock = ContinuousClock()
        let line = String(repeating: "a 'b' \"c\" && d || e; ", count: 10_000)
        let elapsed = clock.measure {
            #expect(ShellScript.steps(line).count == 30_000)
            #expect(words(String(repeating: "'x' ", count: 50_000)).count == 50_000)
        }
        #expect(elapsed < .seconds(2))
    }
}
