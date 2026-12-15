// Files the user attaches (D12): stored in the chat's `sources/` before the message is sent,
// then sent with it (`Request.sendAttached`).
import Foundation

extension Engine {
    /// Attachments need session folders; tests without folders have none.
    var sources: Sources? {
        dependencies.folders.map { Sources(store: SourceStore(folders: $0), tokens: dependencies.tokens) }
    }

    /// Store a picked file in `chat`'s `sources/` folder, making the session folder if the
    /// chat has none yet (a temporary chat's lives in the temporary folder). Pictures are
    /// prepared off the engine's actor. `type` is the uniform type identifier, if known.
    /// Throws `dusk.chat_folder` for a chat that keeps no folder, and the errors of
    /// `ImagePreparer` and `Sources.add`.
    public func addSource(chat: Int64, data: Data, name: String, type: String?) async throws -> Attachment {
        guard let store else { throw DuskError.notOpen }
        guard let sources, let folder = try sessionFolder(chat, store) else { throw DuskError.chatFolder }
        return try await Task.detached(priority: .userInitiated) {
            try sources.add(data, name: name, type: type, folder: folder)
        }.value
    }

    /// Delete the file of an attachment that was never sent (its chip was removed). Files
    /// of sent messages stay.
    public func removeSource(chat: Int64, _ attachment: Attachment) throws {
        guard let store else { throw DuskError.notOpen }
        guard let sources, case let .ready(folder) = try store.folder(chat: chat), attachment.folder == folder,
              try !store.history(chat).contains(where: { $0.attachments.contains { $0.file == attachment.file } })
        else { return }
        sources.store.remove(attachment)
    }

    /// Where an attachment's file lies, for previews; nil when it is gone.
    public nonisolated func sourceURL(_ attachment: Attachment) -> URL? {
        guard let folders = dependencies.folders else { return nil }
        let store = SourceStore(folders: folders)
        return store.exists(attachment) ? try? store.url(attachment) : nil
    }

    /// The attachments of a message being sent belong to the chat's folder and are there.
    func checkSources(_ attachments: [Attachment], folder: String?) throws {
        guard !attachments.isEmpty else { return }
        guard attachments.count <= Attachment.perMessage, Set(attachments.map(\.id)).count == attachments.count,
              let sources, let folder else { throw DuskError.missingSource }
        for attachment in attachments where attachment.folder != folder || !sources.store.exists(attachment) {
            throw DuskError.missingSource
        }
    }
}
