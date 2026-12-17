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

    @Test func outboxKeepsOrderAndWhatTheBoxHeld() {
        var box = Outbox()
        let file = attachment("a")
        let queued = box.enqueue(Draft(text: "a")) && box.enqueue(Draft(text: "b", pastes: ["p"]))
            && box.enqueue(Draft(), attachments: [file])
        let blank = box.enqueue(Draft(text: "  "))
        #expect(queued && !blank)
        #expect(box.items.map(\.draft.text) == ["a", "b", ""] && box.items[2].attachments == [file])
        let last = box.popLast()
        let removed = box.remove(1)
        #expect(last?.attachments == [file] && removed?.draft.text == "a")
        #expect(box.remove(1) == nil && box.items.map(\.id) == [2])
        // Unbounded, as the original's queue.
        for i in 0..<100 { box.enqueue(Draft(text: "\(i)")) }
        #expect(box.items.count == 101)
    }

    /// The turn ended: everything waiting goes as one message, a blank line between, pastes
    /// fenced, files together.
    @Test func outboxReleasesEverythingAsOneMessage() {
        var box = Outbox()
        #expect(box.release() == nil)
        box.enqueue(Draft(text: "run the linter"))
        box.enqueue(Draft(text: "and push", pastes: ["log"]), attachments: [attachment("x")])
        box.enqueue(Draft(), attachments: [attachment("y")])
        let sent = box.release()
        #expect(sent?.text == "run the linter\n\nand push\n\n```\nlog\n```")
        #expect(sent?.attachments.map(\.id) == ["x", "y"] && box.isEmpty)
    }

    /// Files past one message's limit wait for the next turn's end; nothing is dropped.
    @Test func outboxReleaseKeepsFilesWithinOneMessage() {
        var box = Outbox()
        let many = (0..<DuskCore.Attachment.perMessage).map { attachment("f\($0)") }
        box.enqueue(Draft(text: "one"), attachments: Array(many.prefix(4)))
        box.enqueue(Draft(text: "two"), attachments: Array(many.prefix(7)))
        box.enqueue(Draft(text: "three"))
        let first = box.release()
        #expect(first?.text == "one" && first?.attachments.count == 4)
        let second = box.release()
        #expect(second?.text == "two\n\nthree" && second?.attachments.count == 7 && box.isEmpty)
    }

    /// Stop hands everything back as one draft; a box with text keeps it after the message.
    @Test func outboxDrainsIntoTheBox() {
        var box = Outbox()
        box.enqueue(Draft(text: "a", pastes: ["p1"]), attachments: [attachment("x")])
        box.enqueue(Draft(text: "b", pastes: ["p2"]), attachments: [attachment("y")])
        let all = box.drain()
        #expect(all?.draft == Draft(text: "a\n\nb", pastes: ["p1", "p2"]) && box.isEmpty)
        #expect(all?.attachments.map(\.id) == ["x", "y"] && box.drain() == nil)
        let typed = Outbox.Item(id: 0, draft: Draft(text: "typed", pastes: ["p3"]), attachments: [attachment("z")])
        let merged = all?.followed(by: typed)
        #expect(merged?.draft == Draft(text: "a\n\nb\n\ntyped", pastes: ["p1", "p2", "p3"]))
        #expect(merged?.attachments.map(\.id) == ["x", "y", "z"])
    }

    /// Pastes past a draft's limit go into its text instead of being lost.
    @Test func draftsMergeWithoutLosingPastes() {
        let full = Draft(text: "a", pastes: (0..<Draft.maxPastes).map { "p\($0)" })
        let merged = full.followed(by: Draft(text: "", pastes: ["extra"]))
        #expect(merged.pastes == full.pastes && merged.text == "a\n\n```\nextra\n```")
        #expect(Draft().followed(by: Draft(text: "b")) == Draft(text: "b"))
    }

    /// The queue as stored between launches.
    @Test func outboxSurvivesEncoding() throws {
        var box = Outbox()
        box.enqueue(Draft(text: "kept", pastes: ["p"]), attachments: [attachment("x")])
        let data = try JSONEncoder().encode([Int64(3): box])
        var back = try JSONDecoder().decode([Int64: Outbox].self, from: data)[3]
        #expect(back == box)
        back?.enqueue(Draft(text: "next"))
        #expect(back?.items.map(\.id) == [1, 2])
    }

    private func attachment(_ id: String) -> DuskCore.Attachment {
        Attachment(id: id, kind: .file, name: id, folder: "f", file: id, bytes: 1, tokens: 1)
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
