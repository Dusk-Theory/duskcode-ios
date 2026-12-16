// read_file and list_dir: look at the chat's folders without changing anything.
import Foundation

/// `read_file`: lines of a text file with their numbers. Records the read, so the file may
/// be edited afterwards.
public struct ReadFileTool: AgentTool {
    /// Lines per call and characters per line.
    static let maxLines = 2000
    static let maxLineCharacters = 2000
    /// Characters of output per call.
    static let maxOutput = 100_000

    public init() {}

    public var name: String { "read_file" }
    public var access: ToolAccess { .read }
    public var description: String {
        "Read a text file in the project folder (or the chat's folder) with line numbers. Read a file before you "
            + "edit or overwrite it. Long files come in parts: pass offset and limit to read on."
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("path", .string(maxBytes: FileScope.maxPathBytes), required: true,
                  about: "Path relative to the project folder."),
            .init("offset", .integer(1...10_000_000), about: "First line to read, counting from 1."),
            .init("limit", .integer(1...Self.maxLines), about: "Lines to read, at most \(Self.maxLines)."),
            CallDescription.field,
        ])
    }

    public func summary(_ arguments: ToolArguments) -> String { "Read " + (arguments.string("path") ?? "") }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let target = try context.folders().resolve(arguments.string("path") ?? "", for: .file)
        let text = try FileAccess.text(target)
        // A key file is not handed out, not even a page of it, and not marked read, so it is
        // not overwritten blind either.
        if KeyRedaction.isKeyFile(text) { return ToolOutput(text: "\(target.display): \(KeyRedaction.placeholder)") }
        context.reads.note(chat: context.chat, target.url)
        guard !text.isEmpty else { return ToolOutput(text: "\(target.display) is empty.") }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if text.hasSuffix("\n") { lines.removeLast() }
        let first = (arguments.integer("offset") ?? 1) - 1
        guard first < lines.count else {
            return ToolOutput(text: "\(target.display) has \(lines.count) lines; offset is past the end.")
        }
        let end = min(lines.count, first + (arguments.integer("limit") ?? Self.maxLines))
        var output = ""
        var last = first
        for index in first..<end {
            var line = String(lines[index])
            if line.count > Self.maxLineCharacters { line = String(line.prefix(Self.maxLineCharacters)) + " …" }
            let row = String(repeating: " ", count: max(0, 6 - String(index + 1).count)) + "\(index + 1)\t\(line)\n"
            if output.count + row.count > Self.maxOutput { break }
            output += row
            last = index + 1
        }
        if last < lines.count {
            output += "(lines \(first + 1)–\(last) of \(lines.count); read on with offset \(last + 1))\n"
        }
        return ToolOutput(text: output)
    }
}

/// `list_dir`: the entries of a folder, folders first. Links are shown, not followed.
public struct ListDirTool: AgentTool {
    static let maxEntries = 500

    public init() {}

    public var name: String { "list_dir" }
    public var access: ToolAccess { .read }
    public var description: String {
        "List a folder of the project (or of the chat's folder): subfolders end with /, files show their size."
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("path", .string(maxBytes: FileScope.maxPathBytes), about: "Folder relative to the project folder; default \".\"."),
            CallDescription.field,
        ])
    }

    public func summary(_ arguments: ToolArguments) -> String { "List " + (arguments.string("path") ?? ".") }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let target = try context.folders().resolve(arguments.string("path") ?? ".", for: .folder)
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: target.url.path(percentEncoded: false))
        } catch {
            throw ToolFailure("\(target.display) cannot be listed")
        }
        var folders: [String] = []
        var files: [String] = []
        for name in names.sorted() {
            let url = target.url.appending(path: name, directoryHint: .notDirectory)
            switch FileScope.kind(url) {
            case .directory: folders.append(name + "/")
            case .file: files.append("\(name)  \(Self.size(url))")
            case .link: files.append("\(name)@  (link, not followed)")
            case .other, .missing: continue
            }
        }
        let entries = folders + files
        guard !entries.isEmpty else { return ToolOutput(text: "\(target.display) is empty.") }
        var output = "\(target.display):\n" + entries.prefix(Self.maxEntries).joined(separator: "\n")
        if entries.count > Self.maxEntries { output += "\n… and \(entries.count - Self.maxEntries) more" }
        return ToolOutput(text: output)
    }

    static func size(_ url: URL) -> String {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(info.st_size), countStyle: .file)
    }
}
