// Where saved prompts live and how a project's instructions file is read. The engine
// decides what the model reads from them (`TurnSettings`).
import DuskCore
import DuskShell
import Foundation

enum PromptFiles {
    /// Application Support/rules (D8): outside Documents, so neither Files nor a-Shell show
    /// it, and the command guard (`AccessPolicy`) refuses commands that name `Library/`.
    static var library: PromptLibrary {
        PromptLibrary(root: URL.applicationSupportDirectory.appending(path: "rules", directoryHint: .isDirectory))
    }

    /// AGENTS.md, else CLAUDE.md, of a built-in shell project: opened without following
    /// links at any level, a regular file, at most `TurnSettings.maxBytes` read.
    static func instructions(_ project: Project) -> (file: String, text: String)? {
        guard !project.termux, let folder = projectFolder(project.path, in: IOSSystemShell.workspace) else { return nil }
        for name in ["AGENTS.md", "CLAUDE.md"] {
            if let text = read(folder.appending(path: name, directoryHint: .notDirectory)) { return (name, text) }
        }
        return nil
    }

    private static func read(_ file: URL) -> String? {
        let descriptor = open(file.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              let data = try? handle.read(upToCount: TurnSettings.maxBytes + 4) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.isBlank ? nil : text
    }
}
