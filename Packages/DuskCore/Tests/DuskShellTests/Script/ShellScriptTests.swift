import Testing
@testable import DuskShell

private func step(_ text: String, _ join: ScriptStep.Join = .always) -> ScriptStep {
    ScriptStep(join: join, text: text)
}

/// Word texts of `text` with HOME /home, PWD /work and last status 3.
private func texts(_ text: String) -> [String] {
    ShellScript.words(text, home: "/home", pwd: "/work", status: 3).map(\.text)
}

private func word(_ text: String, bare: Bool = true) -> ScriptWord {
    ScriptWord(text: text, bare: bare)
}

@Suite struct ListSplitting {
    @Test func splitsAtEveryListOperator() {
        #expect(ShellScript.steps("a; b && c || d\ne") == [step("a"), step("b"), step("c", .and), step("d", .or), step("e")])
    }

    @Test func trimsAndSkipsEmptySteps() {
        #expect(ShellScript.steps("  a  ;; ;\n\n  b\t") == [step("a"), step("b")])
        #expect(ShellScript.steps("") == [])
        #expect(ShellScript.steps(" ; \n ;") == [])
    }

    /// Regression: an empty step reset the pending operator, so `a &&` followed by a
    /// newline ran the next command whatever `a` returned.
    @Test func operatorCarriesAcrossANewlineOrComment() {
        #expect(ShellScript.steps("test -f x &&\nrm x") == [step("test -f x"), step("rm x", .and)])
        #expect(ShellScript.steps("a ||\n\n  b") == [step("a"), step("b", .or)])
        #expect(ShellScript.steps("a && # why\nb") == [step("a"), step("b", .and)])
        #expect(ShellScript.steps("a &&\nb\nc") == [step("a"), step("b", .and), step("c")])
        #expect(ShellScript.steps("a && || b") == [step("a"), step("b", .or)])
    }

    @Test func keepsSinglePipesAndAmpersandsInTheStep() {
        #expect(ShellScript.steps("a | b") == [step("a | b")])
        #expect(ShellScript.steps("a & b") == [step("a & b")])
        #expect(ShellScript.steps("a|b&&c") == [step("a|b"), step("c", .and)])
    }

    @Test func quotesAndEscapesProtectOperators() {
        #expect(ShellScript.steps("echo 'a;b && c' ; d") == [step("echo 'a;b && c'"), step("d")])
        #expect(ShellScript.steps("echo \"a\\\";b\"; c") == [step("echo \"a\\\";b\""), step("c")])
        #expect(ShellScript.steps("echo a\\;b") == [step("echo a\\;b")])
        #expect(ShellScript.steps("echo a\\&&b") == [step("echo a\\&&b")])
        #expect(ShellScript.steps("echo 'a\nb'") == [step("echo 'a\nb'")])
        #expect(ShellScript.steps("echo 'it\\'; x") == [step("echo 'it\\'"), step("x")])
    }

    @Test func dropsComments() {
        #expect(ShellScript.steps("echo a # b; c") == [step("echo a")])
        #expect(ShellScript.steps("# note\necho y") == [step("echo y")])
        #expect(ShellScript.steps("a#b; c") == [step("a#b"), step("c")])
        #expect(ShellScript.steps("echo '# not' # yes") == [step("echo '# not'")])
    }

    @Test func unclosedQuoteRunsToTheEnd() {
        #expect(ShellScript.steps("echo 'a; b") == [step("echo 'a; b")])
        #expect(ShellScript.steps("echo \"a; b") == [step("echo \"a; b")])
    }
}

@Suite struct WordSplitting {
    @Test func splitsAtWhitespace() {
        #expect(texts("  a \t b  c ") == ["a", "b", "c"])
        #expect(texts("") == [])
    }

    @Test func removesQuotes() {
        #expect(ShellScript.words("'a b' \"c d\" e", home: "", pwd: "", status: 0)
            == [word("a b", bare: false), word("c d", bare: false), word("e")])
        #expect(texts("a\"b\"'c'd") == ["abcd"])
        #expect(texts("'' \"\"") == ["", ""])
        #expect(texts("'it'\\''s'") == ["it's"])
    }

    @Test func doubleQuotesKeepOnlyFiveEscapes() {
        #expect(texts(#""a\"b" "a\\b" "a\$b" "a\`b" "a\nb""#) == ["a\"b", "a\\b", "a$b", "a`b", "a\\nb"])
        #expect(texts("\"a\\\nb\"") == ["a\nb"])
    }

    @Test func backslashOutsideQuotesTakesTheNextCharacter() {
        #expect(ShellScript.words("\\> a\\ b \\'", home: "", pwd: "", status: 0)
            == [word(">", bare: false), word("a b", bare: false), word("'", bare: false)])
        #expect(texts("a\\") == ["a\\"])
    }

    @Test func expandsVariablesOutsideSingleQuotes() {
        #expect(texts("$HOME ${PWD} $? \"$HOME/x\" '$HOME'") == ["/home", "/work", "3", "/home/x", "$HOME"])
        #expect(texts("a${HOME}b") == ["a/homeb"])
        #expect(texts("$DUSK_SHELL_TEST_UNSET x") == ["", "x"])
        #expect(texts("${DUSK_SHELL_TEST_UNSET}") == [""])
    }

    @Test func leavesOtherDollarsAlone() {
        #expect(texts("$ a$ ${HOME ${} $-") == ["$", "a$", "${HOME", "${}", "$-"])
    }

    @Test func expandsALeadingTilde() {
        #expect(texts("~ ~/x a~ ~user \"~\" '~'") == ["/home", "/home/x", "a~", "~user", "~", "~"])
    }

    @Test func marksQuotedWordsAsNotBare() {
        #expect(ShellScript.words("> '>' \">\" \\> a'>'", home: "", pwd: "", status: 0).map(\.bare)
            == [true, false, false, false, false])
    }

    @Test func unclosedQuoteEndsTheWord() {
        #expect(ShellScript.words("'abc", home: "", pwd: "", status: 0) == [word("abc", bare: false)])
        #expect(texts("\"a b") == ["a b"])
    }
}

@Suite struct PipeDetection {
    @Test func findsOnlyUnquotedPipes() {
        #expect(ShellScript.hasPipe("a | b"))
        #expect(ShellScript.hasPipe("a|b"))
        #expect(!ShellScript.hasPipe("a 'b|c'"))
        #expect(!ShellScript.hasPipe("a \"b|c\""))
        #expect(!ShellScript.hasPipe("a \\| b"))
        #expect(!ShellScript.hasPipe("a \"x\\\"|\""))
        #expect(!ShellScript.hasPipe("echo"))
    }
}

/// `sh FILE` and `sh -c TEXT` run a list of their own; anything else stays with ios_system.
@Suite struct Subshells {
    private func subshell(_ text: String) -> Subshell? {
        ShellScript.subshell(ShellScript.words(text, home: "/home", pwd: "/work", status: 0))
    }

    @Test func findsAScriptFileOrCommandText() {
        #expect(subshell("sh script.sh") == .file("script.sh"))
        #expect(subshell("sh 'my script.sh' arg") == .file("my script.sh"))
        #expect(subshell("sh -c 'echo a; echo b'") == .text("echo a; echo b"))
        #expect(subshell("sh -c 'echo a' name arg") == .text("echo a"))
    }

    @Test func leavesEverythingElseAlone() {
        for text in ["sh", "sh -c", "sh -x script.sh", "sh script.sh > out", "sh script.sh 2>&1", "sh < script.sh",
                     "'sh' script.sh", "bash script.sh", "echo sh script.sh"] {
            #expect(subshell(text) == nil, "\(text)")
        }
    }
}
