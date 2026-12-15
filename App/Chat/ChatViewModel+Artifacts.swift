// The Artifacts screen's requests. They change no snapshot, so they bypass the request queue.
import DuskCore
import Foundation

extension ChatViewModel {
    /// The files of a chat's folder and project.
    func artifacts(chat: Int64) async throws -> ArtifactList {
        try await engine.artifacts(chat: chat)
    }

    /// Delete one of them; failures land in `error`.
    func deleteArtifact(_ artifact: Artifact, chat: Int64) async -> Bool {
        do {
            try await engine.deleteArtifact(chat: chat, artifact)
            return true
        } catch {
            self.error = (error as? DuskError)?.code ?? error.localizedDescription
            return false
        }
    }
}
