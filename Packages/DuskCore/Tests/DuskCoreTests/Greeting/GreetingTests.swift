import Foundation
import Testing
@testable import DuskCore

@Suite struct GreetingTests {
    @Test func partsOfTheDayCoverTheClock() {
        #expect(DayPart(hour: 4) == .night)
        #expect(DayPart(hour: 5) == .morning)
        #expect(DayPart(hour: 10) == .morning)
        #expect(DayPart(hour: 11) == .afternoon)
        #expect(DayPart(hour: 16) == .afternoon)
        #expect(DayPart(hour: 17) == .evening)
        #expect(DayPart(hour: 21) == .evening)
        #expect(DayPart(hour: 22) == .night)
        #expect(DayPart(hour: 0) == .night)
    }

    @Test func everyHourHasEnoughLinesAndOnlyItsOwn() {
        for hour in 0..<24 {
            let lines = Greeting.eligible(hour: hour)
            #expect(lines.count >= 4, "hour \(hour)")
            #expect(lines.allSatisfy { $0.part == nil || $0.part == DayPart(hour: hour) }, "hour \(hour)")
            #expect(lines.contains { $0.part == DayPart(hour: hour) }, "hour \(hour) has a line of its own")
        }
        #expect(Greeting.eligible(hour: 8).map(\.key).contains("greeting_coffee"))
        #expect(!Greeting.eligible(hour: 23).map(\.key).contains("greeting_coffee"))
    }

    @Test func poolIsLargeAndKeysAreUnique() {
        #expect(Greeting.pool.count >= 10)
        #expect(Greeting.pool.filter { $0.part == nil }.count >= 8)
        #expect(Set(Greeting.pool.map(\.key)).count == Greeting.pool.count)
    }

    @Test func pickNeverRepeatsThePreviousLine() {
        var generator = Seeded(state: 7)
        var previous: String?
        var seen = Set<String>()
        for round in 0..<500 {
            let hour = round % 24
            let line = Greeting.pick(hour: hour, after: previous, using: &generator)
            #expect(line.key != previous)
            #expect(Greeting.eligible(hour: hour).contains(line))
            seen.insert(line.key)
            previous = line.key
        }
        #expect(seen.count == Greeting.pool.count, "every line comes up")
    }

    @Test func pickerKeepsTheLineOfTheChatOnScreen() {
        var generator = Seeded(state: 1)
        var picker = GreetingPicker()
        let first = picker.key(for: 1, hour: 9, using: &generator)
        for hour in 0..<24 {
            #expect(picker.key(for: 1, hour: hour, using: &generator) == first)
        }
        var last = first
        for chat in Int64(2)...Int64(200) {
            let key = picker.key(for: chat, hour: 9, using: &generator)
            #expect(key != last)
            last = key
        }
    }

    /// Every key has English and Russian text in the app's Chat strings.
    @Test func everyKeyIsTranslated() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../../../../App/Resources/Strings/Chat.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: Any])
        for greeting in Greeting.pool {
            let entry = strings[greeting.key] as? [String: Any]
            let languages = entry?["localizations"] as? [String: Any]
            for language in ["en", "ru"] {
                let unit = (languages?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String ?? ""
                #expect(!value.isEmpty, "\(greeting.key) \(language)")
                #expect(value.split(separator: "\n").count <= 2, "\(greeting.key) \(language): two lines at most")
            }
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
