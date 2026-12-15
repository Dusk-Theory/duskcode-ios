import Testing
@testable import DuskCore

@Suite struct TextStatsTests {
    @Test func countsScalars() {
        #expect(TextStats.count("Я🧑") == 2)
        #expect(TextStats.count("") == 0)
        #expect(TextStats.count("e\u{301}") == 2)
        #expect(TextStats.count("🧑‍💻") == 3)
    }

    @Test func blankIsEmptyOrWhitespace() {
        #expect("".isBlank)
        #expect(" \t\n\r\n\u{00A0}".isBlank)
        #expect(!" a ".isBlank)
    }
}
