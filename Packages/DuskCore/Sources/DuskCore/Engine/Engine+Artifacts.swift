// The Artifacts screen: the files of a chat's session folder and of its project.
import Foundation

extension Engine {
    /// The files of `chat`: its session folder, then the folder of its project when the
    /// built-in shell runs there (an a-Shell project's folder is not the app's to read).
    /// The walk runs off the engine's actor; see `ArtifactIndex.scan` for the limits.
    public func artifacts(chat: Int64) async throws -> ArtifactList {
        let roots = try artifactRoots(chat)
        return await Task.detached(priority: .userInitiated) { ArtifactIndex.scan(roots) }.value
    }

    /// Delete one artifact of `chat`. The folder is found again from the chat, never taken
    /// from the artifact, and the path must lead to a regular file inside it without links.
    /// Throws `dusk.missing_artifact` otherwise.
    public func deleteArtifact(chat: Int64, _ artifact: Artifact) throws {
        guard let root = try artifactRoots(chat).first(where: { $0.root == artifact.root }) else {
            throw DuskError.missingArtifact
        }
        try ArtifactIndex.delete(artifact.path, under: root.url)
    }

    private func artifactRoots(_ chat: Int64) throws -> [(root: Artifact.Root, url: URL)] {
        guard let store else { throw DuskError.notOpen }
        guard let folders = dependencies.folders else { return [] }
        var roots: [(root: Artifact.Root, url: URL)] = []
        if case let .ready(folder) = try store.folder(chat: chat), let url = try? folders.location(folder) {
            roots.append((.chat, url))
        }
        if let id = try store.projectID(chat: chat), let project = try store.projects().first(where: { $0.id == id }),
           !project.termux, let url = folders.project(project.path) {
            roots.append((.project, url))
        }
        return roots
    }
}
