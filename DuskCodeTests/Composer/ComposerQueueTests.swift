// The queue as the composer drives it, against a real view model and engine, in a temporary
// chat so nothing reaches the drafts file: what the box holds waits whole, Edit and Stop
// bring it back as the original does, and a message that cannot go is never lost.
import DuskCore
import Foundation
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized)
struct ComposerQueueTests {
    private let key = DatabaseKey(item: KeychainItem(service: "duskcode.queue.test.\(UUID().uuidString)",
                                                     account: "database"))
    private var store: ComposerStore { .shared }

    @Test func holdingTakesTheTextPastesAndFilesOutOfTheBox() async throws {
        try await withChat { vm, queue in
            let file = attachment("x")
            vm.edit("first")
            store.set(Draft(text: "first", pastes: ["long"]), chat: queue.chat)
            vm.putBack([file])
            #expect(queue.hold(Draft(text: vm.draft, pastes: store.pastes(queue.chat))))
            #expect(vm.draft.isEmpty && vm.attachments.isEmpty && store.pastes(queue.chat).isEmpty)
            let item = try #require(store.outbox(queue.chat).items.first)
            #expect(item.draft == Draft(text: "first", pastes: ["long"]) && item.attachments == [file])
            #expect(!queue.hold(Draft(text: "  ")), "an empty box queues nothing")
        }
    }

    /// Edit with text in the box: the message comes back first, what was typed follows (as the
    /// desktop client restores a draft), and the files of both stay.
    @Test func editingPutsTheMessageInFrontOfWhatIsTyped() async throws {
        try await withChat { vm, queue in
            vm.putBack([attachment("x")])
            _ = queue.hold(Draft(text: "queued"))
            vm.edit("typed")
            vm.putBack([attachment("y")])
            let id = try #require(store.outbox(queue.chat).items.first?.id)
            queue.edit(id)
            #expect(vm.draft == "queued\n\ntyped" && vm.attachments.map(\.id) == ["x", "y"])
            #expect(store.outbox(queue.chat).isEmpty && !queue.editLast())
        }
    }

    /// Stop hands everything back only to an empty box; otherwise it waits for the turn's end.
    @Test func stopGivesTheQueueBackToAnEmptyBoxOnly() async throws {
        try await withChat { vm, queue in
            _ = queue.hold(Draft(text: "a"))
            _ = queue.hold(Draft(text: "b"))
            vm.edit("typing")
            queue.unqueueIntoBox()
            #expect(store.outbox(queue.chat).items.count == 2 && vm.draft == "typing")
            vm.edit("")
            queue.unqueueIntoBox()
            #expect(store.outbox(queue.chat).isEmpty && vm.draft == "a\n\nb")
        }
    }

    /// The turn's end sends everything as one message; when it cannot go (no provider here)
    /// it comes back into the box with its files.
    @Test func aReleaseThatFailsComesBackIntoTheBox() async throws {
        try await withChat { vm, queue in
            vm.putBack([attachment("x")])
            _ = queue.hold(Draft(text: "a"))
            _ = queue.hold(Draft(text: "b"))
            queue.release()
            #expect(store.outbox(queue.chat).isEmpty)
            for _ in 0..<500 where vm.error == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(vm.error == DuskError.noProvider.code)
            #expect(vm.draft == "a\n\nb" && vm.attachments.map(\.id) == ["x"])
        }
    }

    @Test func removingDropsTheMessage() async throws {
        try await withChat { _, queue in
            _ = queue.hold(Draft(text: "gone"))
            let id = try #require(store.outbox(queue.chat).items.first?.id)
            queue.remove(id)
            #expect(store.outbox(queue.chat).isEmpty)
        }
    }

    // MARK: Helpers

    private func withChat(_ body: (ChatViewModel, ComposerQueue) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "queue-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? key.item.delete()
        }
        let vm = ChatViewModel(engine: Engine(dependencies: .live(sealer: { [key] in try key.sealer() })),
                               secrets: MemorySecretStore(), preferences: nil,
                               database: folder.appending(path: "dusk.db").path(percentEncoded: false))
        for _ in 0..<500 where vm.state == nil { try await Task.sleep(for: .milliseconds(10)) }
        vm.execute(.start(project: nil, temporary: true))
        for _ in 0..<500 where (vm.state?.active ?? 0) >= 0 { try await Task.sleep(for: .milliseconds(10)) }
        let chat = try #require(vm.state?.active)
        try #require(chat < 0)
        let queue = ComposerQueue(vm: vm, chat: chat)
        try await body(vm, queue)
        store.changeOutbox(chat) { $0 = Outbox() }
        store.clear(chat)
    }

    private func attachment(_ id: String) -> DuskCore.Attachment {
        Attachment(id: id, kind: .file, name: id, folder: "f", file: id, bytes: 1, tokens: 1)
    }
}
