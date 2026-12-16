import Foundation
import Testing
@testable import DuskCore

@Suite struct ComposerTests {
    @Test func slashCommandsParseAndUnknownWordsStayMessages() {
        #expect(SlashCommand.parse("/new") == .new)
        #expect(SlashCommand.parse("  /model gpt-5 ") == .model("gpt-5"))
        #expect(SlashCommand.parse("/model") == .model(nil))
        #expect(SlashCommand.parse("/effort HIGH") == .effort("high"))
        for message in ["/usr/bin is a path", "/new chat please", "hello /new", "/", "/new\n", "/nope",
                        "/new\nmore", String(repeating: "/", count: 200)] {
            #expect(SlashCommand.parse(message) == nil || message == "/new\n", "\(message)")
        }
        #expect(SlashCommand.matches("/mo") == ["/model"])
        #expect(SlashCommand.matches("/model") == [])
        #expect(SlashCommand.matches("/m x").isEmpty)
    }

    /// Pseudo-random text never crashes the parser and only command names parse.
    @Test func slashParsingFuzz() {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        let pieces = ["/", "new", "model", " ", "\n", "x", "é", "👩‍💻", "\t", "/effort", "high", "\u{0}"]
        for _ in 0..<2_000 {
            var text = ""
            for _ in 0..<Int(seed % 6) {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                text += pieces[Int(seed >> 33) % pieces.count]
            }
            if let command = SlashCommand.parse(text) {
                #expect(text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/"), "\(command)")
            }
            _ = SlashCommand.matches(text)
        }
    }

    @Test func mentionWordsRespectUnicodeBoundaries() {
        let text = "ask @Проект"
        let word = Mention.word(in: text, cursor: text.utf16.count)
        #expect(word?.typed == "Проект")
        #expect(Mention.word(in: "mail a@b", cursor: 8) == nil)
        #expect(Mention.word(in: "👩‍💻 @a", cursor: "👩‍💻 @a".utf16.count)?.typed == "a")
        #expect(Mention.word(in: "x", cursor: 99) == nil)
        #expect(Mention.matches("pr", names: ["Project", "prompt", "project", "other"]) == ["Project", "prompt"])
        let done = Mention.complete(text, range: word!.range, name: "Проект")
        #expect(done.text == "ask @Проект " && done.cursor == done.text.utf16.count)
    }

    @Test func outboxKeepsOrder() {
        var box = Outbox()
        let queued = box.enqueue("a") && box.enqueue("b") && box.enqueue("c")
        let blank = box.enqueue("  ")
        #expect(queued && !blank)
        box.promote(3)
        #expect(box.items.map(\.text) == ["c", "a", "b"])
        let first = box.pop()?.text
        let last = box.popLast()?.text
        let removed = box.remove(1)?.text
        #expect(first == "c" && last == "b" && removed == "a" && box.isEmpty)
        for i in 0..<Outbox.capacity { box.enqueue("\(i)") }
        let over = box.enqueue("over")
        #expect(!over)
    }

    @Test func draftsFlattenPastesInSafeFences() {
        let draft = Draft(text: "look", pastes: ["a ``` b"])
        #expect(draft.flat() == "look\n\n````\na ``` b\n````")
        #expect(Draft(text: "  ").isEmpty)
        #expect(Draft().takesAsChip(String(repeating: "x", count: 1_501)))
        #expect(!Draft().takesAsChip(String(repeating: "x", count: 1_500)))
        var drafts = Drafts()
        drafts.set(Draft(text: "one"), for: 1)
        drafts.set(Draft(text: ""), for: 1)
        #expect(drafts.byChat.isEmpty)
        for chat in 0..<Int64(Drafts.maxChats + 5) { drafts.set(Draft(text: "t"), for: chat) }
        #expect(drafts.byChat.count == Drafts.maxChats && drafts[0].text.isEmpty)
        let data = try? JSONEncoder().encode(drafts)
        #expect(data.flatMap { try? JSONDecoder().decode(Drafts.self, from: $0) } == drafts)
    }

    @Test func ringFillsQuartersAndChangesColour() {
        let meter = ContextMeter(used: 50, limit: 100)
        #expect(meter.quarters == [1, 1, 0, 0] && meter.level == .normal && meter.label == "50")
        #expect(ContextMeter(used: 80, limit: 100).level == .warning)
        #expect(ContextMeter(used: 95, limit: 100).level == .danger)
        #expect(ContextMeter(used: 200, limit: 100).quarters == [1, 1, 1, 1])
        #expect(ContextMeter(used: 10, limit: 0).label == "0")
        #expect(ContextMeter(used: 1, limit: 1_000).label == "1")
        #expect(ContextMeter(used: 30, limit: 100).quarters[1] > 0.19)
    }

    /// 60 % is two full quarters and 0.4 of the third: the ring and its label agree.
    @Test func sixtyPercentFillsTwoQuartersAndFortyPercentOfTheThird() {
        let meter = ContextMeter(used: 60_000, limit: 100_000)
        let expected = [1, 1, 0.4, 0]
        #expect(zip(meter.quarters, expected).allSatisfy { abs($0 - $1) < 1e-9 } && meter.label == "60")
        #expect(abs(meter.quarters.reduce(0, +) / 4 - meter.share) < 1e-9)
    }
}
