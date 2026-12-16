// edit_file and write_file: change files of the chat's folders. Both need a read of an
// existing file in this chat first, refuse protected names, and return the diff the step
// shows (LineDiffer through `ToolContext.differ`).
import Foundation

/// `edit_file`: replace an exact piece of a file the chat has read.
public struct EditFileTool: AgentTool {
    public init() {}

    public var name: String { "edit_file" }
    public var access: ToolAccess { .write }
    public var description: String {
        "Edit a text file you have read with read_file: replace old_text, copied exactly from the file without the line "
            + "numbers, with new_text. old_text must occur once unless replace_all is true. Prefer this to write_file "
            + "for changes to existing files."
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("path", .string(maxBytes: FileScope.maxPathBytes), required: true, about: "Path relative to the project folder."),
            .init("old_text", .string(maxBytes: 256 * 1024), required: true, about: "The exact text to replace."),
            .init("new_text", .string(maxBytes: FileAccess.maxWriteBytes), required: true, about: "The text to put in its place."),
            .init("replace_all", .boolean, about: "Replace every occurrence instead of exactly one."),
            CallDescription.field,
        ])
    }

    public func summary(_ arguments: ToolArguments) -> String { "Edit " + (arguments.string("path") ?? "") }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let target = try context.folders().resolve(arguments.string("path") ?? "", for: .file, writing: true)
        try context.reads.requireRead(chat: context.chat, target)
        let old = arguments.string("old_text") ?? ""
        let new = arguments.string("new_text") ?? ""
        guard !old.isEmpty else { throw ToolFailure("old_text is empty; use write_file to fill a new file") }
        guard old != new else { throw ToolFailure("old_text and new_text are the same; nothing to change") }
        let text = try FileAccess.text(target)
        let count = Self.occurrences(of: old, in: text)
        guard count > 0 else {
            throw ToolFailure("old_text was not found in \(target.display); read the file again and copy the text exactly")
        }
        guard count == 1 || arguments.boolean("replace_all") == true else {
            throw ToolFailure("old_text occurs \(count) times in \(target.display); add surrounding lines to make it unique "
                + "or set replace_all")
        }
        let updated = text.replacingOccurrences(of: old, with: new, options: .literal)
        try FileAccess.write(updated, to: target)
        context.reads.note(chat: context.chat, target.url)
        let changes = context.differ.compare(before: [target.display: text], after: [target.display: updated], partial: false)
        let lines = changes.files.first.map { " (+\($0.added) −\($0.removed) lines)" } ?? ""
        return ToolOutput(text: "Edited \(target.display): replaced \(count) occurrence\(count == 1 ? "" : "s")\(lines).",
                          changes: changes)
    }

    static func occurrences(of needle: String, in text: String) -> Int {
        var count = 0
        var range = text.startIndex..<text.endIndex
        while let found = text.range(of: needle, options: .literal, range: range) {
            count += 1
            range = found.upperBound..<text.endIndex
        }
        return count
    }
}

/// `write_file`: create a file, or overwrite one the chat has read.
public struct WriteFileTool: AgentTool {
    public init() {}

    public var name: String { "write_file" }
    public var access: ToolAccess { .write }
    public var description: String {
        "Create a text file in the project folder (or the chat's folder), making missing folders, or overwrite a file "
            + "you have read with read_file. Writes to .env files and .git are refused outside Full access."
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("path", .string(maxBytes: FileScope.maxPathBytes), required: true, about: "Path relative to the project folder."),
            .init("content", .string(maxBytes: FileAccess.maxWriteBytes), required: true, about: "The whole new text of the file."),
            CallDescription.field,
        ])
    }

    public func summary(_ arguments: ToolArguments) -> String { "Write " + (arguments.string("path") ?? "") }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let scope = try context.folders()
        let target = try scope.resolve(arguments.string("path") ?? "", for: .create)
        let content = arguments.string("content") ?? ""
        var before: [String: String] = [:]
        if target.exists {
            try context.reads.requireRead(chat: context.chat, target)
            before[target.display] = try FileAccess.text(target)
        } else {
            try scope.makeFolders(to: target)
        }
        try FileAccess.write(content, to: target)
        context.reads.note(chat: context.chat, target.url)
        let changes = context.differ.compare(before: before, after: [target.display: content], partial: false)
        let lines = content.isEmpty ? 0 : content.split(separator: "\n", omittingEmptySubsequences: false).count
        return ToolOutput(text: "\(target.exists ? "Wrote" : "Created") \(target.display) (\(lines) lines).", changes: changes)
    }
}
