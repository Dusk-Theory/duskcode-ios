import Foundation

/// Saved prompts as files: `<root>/snippets/<name>.md` and `<root>/modes/<name>.md`
/// (decision D8: Application Support/rules, outside the workspace the shell works in). A
/// mode that turns the terminal tool off starts with the line `<!-- tools: off -->`.
/// Files over `Prompt.maxBytes` or with other names are skipped.
public struct PromptLibrary: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private static let toolsOff = "<!-- tools: off -->\n"

    private func folder(_ kind: Prompt.Kind) -> URL {
        root.appending(path: kind == .snippet ? "snippets" : "modes", directoryHint: .isDirectory)
    }

    public func catalog() -> PromptCatalog {
        PromptCatalog(snippets: load(.snippet), modes: Prompt.builtInModes + load(.mode).filter { mode in
            !Prompt.builtInModes.contains { $0.name == mode.name }
        })
    }

    private func load(_ kind: Prompt.Kind) -> [Prompt] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(kind), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return files.compactMap { file -> Prompt? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "md", Prompt.validName(name),
                  let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true, (values.fileSize ?? .max) <= Prompt.maxBytes + Self.toolsOff.utf8.count,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let off = kind == .mode && text.hasPrefix(Self.toolsOff)
            return Prompt(kind: kind, name: name, text: off ? String(text.dropFirst(Self.toolsOff.count)) : text, tools: !off)
        }.sorted { $0.name < $1.name }
    }

    /// Write a prompt atomically, replacing one with the same kind and name.
    public func save(_ prompt: Prompt) throws {
        try prompt.validate()
        let folder = folder(prompt.kind)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = (prompt.kind == .mode && !prompt.tools ? Self.toolsOff : "") + prompt.text
        try Data(text.utf8).write(to: folder.appending(path: prompt.name + ".md"), options: [.atomic])
    }

    /// Remove a saved prompt; nothing happens when it is missing.
    public func delete(_ kind: Prompt.Kind, name: String) throws {
        guard Prompt.validName(name) else { throw DuskError.invalidPrompt }
        let file = folder(kind).appending(path: name + ".md")
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
