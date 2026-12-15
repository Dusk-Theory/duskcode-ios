import Testing
@testable import DuskShell

@Test func splitsAList() {
    #expect(ShellScript.steps("a; b && c || d") == [
        ScriptStep(join: .always, text: "a"), ScriptStep(join: .always, text: "b"),
        ScriptStep(join: .and, text: "c"), ScriptStep(join: .or, text: "d"),
    ])
}
