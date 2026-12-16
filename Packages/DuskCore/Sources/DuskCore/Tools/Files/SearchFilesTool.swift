// search_files: literal text in the files of a folder, bounded in files, bytes and results.
// Literal on purpose: no regular expressions, so no catastrophic backtracking on model input.
import Foundation

public struct SearchFilesTool: AgentTool {
    static let maxResults = 200
    static let maxFiles = 5000
    static let maxDepth = 16
    static let maxFileBytes = 1024 * 1024
    static let maxTotalBytes = 64 * 1024 * 1024
    static let maxLineCharacters = 200
    /// Folders of tools and dependencies nobody searches by hand.
    static let skipped: Set<String> = [".git", "node_modules", ".build", "DerivedData", "Pods", ".swiftpm", "target"]

    public init() {}

    public var name: String { "search_files" }
    public var access: ToolAccess { .read }
    public var description: String {
        "Find text in the files of the project (or of the chat's folder). The query is matched literally, ignoring case; "
            + "results are path:line: text. Narrow with path (a folder) and name (a file name pattern such as *.swift)."
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("query", .string(maxBytes: 256), required: true, about: "Text to find, matched literally."),
            .init("path", .string(maxBytes: FileScope.maxPathBytes), about: "Folder to search; default the project folder."),
            .init("name", .string(maxBytes: 128), about: "Only files whose name matches this pattern, e.g. *.swift."),
            CallDescription.field,
        ])
    }

    public func summary(_ arguments: ToolArguments) -> String {
        "Search \"\(arguments.string("query") ?? "")\"" + (arguments.string("path").map { " in \($0)" } ?? "")
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let query = arguments.string("query") ?? ""
        guard !query.isEmpty, !query.contains("\n") else { throw ToolFailure("query must be one line of text") }
        let pattern = arguments.string("name")
        let start = try context.folders().resolve(arguments.string("path") ?? ".", for: .folder)
        var queue: [(url: URL, display: String, depth: Int)] = [(start.url, start.display == "." ? "" : start.display, 0)]
        var results: [String] = []
        var files = 0
        var bytes = 0
        var cut = false
        search: while !queue.isEmpty {
            try Task.checkCancellation()
            let folder = queue.removeFirst()
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)) else {
                continue
            }
            for name in names.sorted() {
                let url = folder.url.appending(path: name, directoryHint: .notDirectory)
                let display = folder.display.isEmpty ? name : folder.display + "/" + name
                switch FileScope.kind(url) {
                case .directory:
                    if folder.depth < Self.maxDepth, !Self.skipped.contains(name), !FileScope.isSSH(name) {
                        queue.append((url, display, folder.depth + 1))
                    }
                case .file:
                    if let pattern, fnmatch(pattern, name, 0) != 0 { continue }
                    files += 1
                    guard files <= Self.maxFiles, bytes <= Self.maxTotalBytes else {
                        cut = true
                        break search
                    }
                    let found = Self.matches(url, display: display, query: query, bytes: &bytes)
                    results += found.prefix(Self.maxResults - results.count)
                    if results.count >= Self.maxResults {
                        cut = true
                        break search
                    }
                default:
                    continue
                }
            }
        }
        guard !results.isEmpty else { return ToolOutput(text: "No matches for \"\(query)\" in \(start.display).") }
        var output = results.joined(separator: "\n")
        if cut { output += "\n(search stopped at its limits; narrow it with path or name)" }
        return ToolOutput(text: output)
    }

    /// Lines of one text file that contain `query`; binary, large and unreadable files have none.
    private static func matches(_ url: URL, display: String, query: String, bytes: inout Int) -> [String] {
        let fd = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxFileBytes,
              let data = try? handle.read(upToCount: maxFileBytes) else { return [] }
        bytes += data.count
        guard !data.prefix(8192).contains(0), let text = String(data: data, encoding: .utf8) else { return [] }
        if KeyRedaction.isKeyFile(text) {
            return text.range(of: query, options: .caseInsensitive) == nil ? [] : ["\(display): \(KeyRedaction.placeholder)"]
        }
        var found: [String] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
        where line.range(of: query, options: [.caseInsensitive]) != nil {
            let shown = line.count > maxLineCharacters ? line.prefix(maxLineCharacters) + " …" : line
            found.append("\(display):\(index + 1): \(shown.trimmingCharacters(in: .whitespaces))")
            if found.count >= maxResults { break }
        }
        return found
    }
}
