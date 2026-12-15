// Tab completion at the terminal prompt: the last word of the line completes to a command
// name (first word) or to a file name in the working folder. Only folders inside the
// workspace are listed.
import Foundation

public struct Completion: Equatable, Sendable {
    /// The line after completion; equal to the input when nothing was added.
    public let line: String
    /// The names that still match when the completion is ambiguous (at most `shown`).
    public let candidates: [String]

    /// Most candidates returned.
    public static let shown = 200

    /// Complete the last word of `line`. `folder` is the working folder, `workspace` the
    /// shell's HOME (`~`), `commands` the names the first word completes to.
    public static func complete(_ line: String, folder: URL, workspace: URL, commands: Set<String>) -> Completion {
        let start = wordStart(line)
        let word = String(line[start...])
        let head = String(line[..<start])
        let isCommand = head.trimmingCharacters(in: .whitespaces).isEmpty || head.hasSuffix("| ")
            || head.hasSuffix("; ") || head.hasSuffix("&& ") || head.hasSuffix("|| ")
        let names: [(name: String, directory: Bool)]
        let prefix: String
        let base: String
        if isCommand, !word.contains("/") {
            base = ""
            prefix = word
            names = commands.map { ($0, false) }
        } else {
            let slash = word.lastIndex(of: "/")
            base = slash.map { String(word[...$0]) } ?? ""
            prefix = slash.map { String(word[word.index(after: $0)...]) } ?? word
            guard let directory = resolve(base, folder: folder, workspace: workspace) else {
                return Completion(line: line, candidates: [])
            }
            names = list(directory)
        }
        let unescaped = prefix.replacingOccurrences(of: "\\ ", with: " ")
        let matches = names.filter { $0.name.hasPrefix(unescaped) && (unescaped.hasPrefix(".") || !$0.name.hasPrefix(".")) }
            .sorted { $0.name < $1.name }
        guard let first = matches.first else { return Completion(line: line, candidates: []) }
        if matches.count == 1 {
            let suffix = first.directory ? "/" : " "
            return Completion(line: head + base + escape(first.name) + suffix, candidates: [])
        }
        let common = matches.dropFirst().reduce(first.name) { commonPrefix($0, $1.name) }
        let shownNames = matches.prefix(shown).map { $0.directory ? $0.name + "/" : $0.name }
        return Completion(line: head + base + escape(common), candidates: common.count > unescaped.count ? [] : shownNames)
    }

    /// Start of the last word: after the last unescaped blank.
    private static func wordStart(_ line: String) -> String.Index {
        var index = line.endIndex
        while index > line.startIndex {
            let before = line.index(before: index)
            if line[before] == " " || line[before] == "\t" {
                let escaped = before > line.startIndex && line[line.index(before: before)] == "\\"
                if !escaped { return index }
            }
            index = before
        }
        return line.startIndex
    }

    /// The folder a word's directory part names, if it lies inside the workspace.
    private static func resolve(_ base: String, folder: URL, workspace: URL) -> URL? {
        let path = base.replacingOccurrences(of: "\\ ", with: " ")
        let url: URL
        if path == "~/" || path.hasPrefix("~/") {
            url = workspace.appending(path: String(path.dropFirst(2)), directoryHint: .isDirectory)
        } else if path.hasPrefix("/") {
            url = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            url = folder.appending(path: path, directoryHint: .isDirectory)
        }
        guard WorkingFolder.relative(url, in: workspace) != nil else { return nil }
        return url
    }

    private static func list(_ directory: URL) -> [(name: String, directory: Bool)] {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items.map { item in
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return (item.lastPathComponent, isDirectory == true)
        }
    }

    private static func escape(_ name: String) -> String {
        name.replacingOccurrences(of: " ", with: "\\ ")
    }

    private static func commonPrefix(_ a: String, _ b: String) -> String {
        String(zip(a, b).prefix { $0 == $1 }.map(\.0))
    }
}
