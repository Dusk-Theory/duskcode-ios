// Session folders: where a chat keeps the files it receives and makes, as in the original
// (runtime/thread/start.rs `new_chat_folder`). Every walk checks each component with lstat
// and never follows a symlink, because the shell and the Files app can write the workspace
// (CWE-22, CWE-59).
import Foundation

/// The session folders of chats.
///
/// A saved chat's folder is `chats/<dd_MM_yyyy>[-n]/` under the workspace, so the shell can
/// enter it and Files shows it. A temporary chat's is `<temporary>/<UUID>/`, outside the
/// workspace, which the app protects and sweeps at launch. Both get a `sources/` subfolder
/// for attachments.
public struct ChatFolders: Sendable {
    /// The workspace folder that holds the saved chats' folders. Project paths may not start
    /// with it.
    public static let root = "chats"
    /// The subfolder for files attached to messages.
    public static let sources = "sources"
    /// Bounds the "-n" suffix of one day's folders.
    private static let perDay = 10_000

    let workspace: URL
    let temporary: URL
    /// The app's container: what the file tools may reach in Full access. nil keeps them in
    /// the project and the chat's folder in every mode.
    let sandbox: URL?
    let protect: @Sendable (URL) throws -> Void

    /// `protect` runs on every new temporary folder (the app sets its data protection class
    /// and excludes it from backup).
    public init(workspace: URL, temporary: URL, sandbox: URL? = nil, protect: @escaping @Sendable (URL) throws -> Void = { _ in }) {
        self.workspace = workspace
        self.temporary = temporary
        self.sandbox = sandbox
        self.protect = protect
    }

    // MARK: Names

    /// A project path inside `chats/` would share the chats' folders. Compared without case,
    /// as the file system may.
    public static func reserves(_ path: String) -> Bool {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).first
            .map { String(String.UnicodeScalarView($0)).lowercased() == root } ?? false
    }

    /// A saved chat's folder as stored: `chats/<plain name>`. Anything else in the database
    /// is never used as a path.
    public static func isFolder(_ folder: String) -> Bool {
        let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == Substring(root) && isPlain(parts[1])
    }

    /// ASCII letters, digits, "-" and "_" (`is_plain_folder_name`).
    static func isPlain(_ name: Substring) -> Bool {
        !name.isEmpty && name.utf8.count <= 64
            && name.utf8.allSatisfy { $0.isASCIIAlphanumeric || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }
    }

    /// "15_12_2026" for a day in `calendar`'s time zone.
    static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        return String(format: "%02d_%02d_%04d", parts.day ?? 1, parts.month ?? 1, parts.year ?? 1970)
    }

    // MARK: Saved chats

    /// Make a new folder for a chat started on `date` and return it relative to the
    /// workspace: `chats/15_12_2026`, then `-1`, `-2`… for later chats that day. Made with
    /// mkdir, so two chats never take one name. `dusk.chat_folder` when it cannot be made.
    public func create(on date: Date, calendar: Calendar = .current) throws -> String {
        let chats = try walk(workspace, [Self.root])
        let day = Self.day(date, calendar: calendar)
        for number in 0..<Self.perDay {
            let name = number == 0 ? day : "\(day)-\(number)"
            if try make(chats.appending(path: name, directoryHint: .isDirectory)) {
                try make(chats.appending(path: "\(name)/\(Self.sources)", directoryHint: .isDirectory))
                return "\(Self.root)/\(name)"
            }
        }
        throw DuskError.chatFolder
    }

    /// Make whatever of an existing folder is missing again (the user may have deleted it in
    /// Files). `dusk.chat_folder` when a component is not a plain folder.
    public func restore(_ folder: String) throws {
        guard Self.isFolder(folder) else { throw DuskError.chatFolder }
        _ = try walk(workspace, folder.split(separator: "/").map(String.init) + [Self.sources])
    }

    /// Delete a saved chat's folder with everything in it. Links inside are removed, not
    /// followed; a folder that is a link, or not a `chats/<name>` folder, is left alone.
    public func remove(_ folder: String) throws {
        guard Self.isFolder(folder) else { throw DuskError.chatFolder }
        let chats = workspace.appending(path: Self.root, directoryHint: .notDirectory)
        let target = workspace.appending(path: folder, directoryHint: .notDirectory)
        guard try kind(chats) == .directory else { throw DuskError.chatFolder }
        switch try kind(target) {
        case .missing: return
        case .directory: try FileManager.default.removeItem(at: target)
        case .other: throw DuskError.chatFolder
        }
    }

    // MARK: Temporary chats

    /// Make a fresh folder for a temporary chat and return its absolute path.
    public func createTemporary() throws -> String {
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        guard try kind(temporary) == .directory else { throw DuskError.chatFolder }
        let folder = temporary.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        guard try make(folder) else { throw DuskError.chatFolder }
        try protect(folder)
        try make(folder.appending(path: Self.sources, directoryHint: .isDirectory))
        return folder.path(percentEncoded: false)
    }

    /// Delete a temporary chat's folder; anything not directly inside `temporary` is left alone.
    public func removeTemporary(_ path: String) {
        let url = URL(filePath: path, directoryHint: .notDirectory)
        guard url.deletingLastPathComponent().standardizedFileURL == temporary.standardizedFileURL,
              UUID(uuidString: url.lastPathComponent) != nil else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Delete every temporary chat's folder: at launch nothing can use them any more.
    public func sweepTemporary() {
        let manager = FileManager.default
        guard (try? kind(temporary)) == .directory,
              let entries = try? manager.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil) else { return }
        for entry in entries { try? manager.removeItem(at: entry) }
    }

    // MARK: Locations

    /// The absolute URL of a session folder as `chats.folder` stores it: `chats/<name>` in
    /// the workspace, or a temporary chat's `<temporary>/<UUID>`. Missing folders on the way
    /// are made again; `dusk.chat_folder` for any other value or a component that is not a
    /// plain folder.
    public func location(_ folder: String) throws -> URL {
        if Self.isFolder(folder) { return try walk(workspace, folder.split(separator: "/").map(String.init)) }
        let url = URL(filePath: folder, directoryHint: .isDirectory)
        guard folder.hasPrefix("/"), url.deletingLastPathComponent().standardizedFileURL == temporary.standardizedFileURL,
              UUID(uuidString: url.lastPathComponent) != nil, try kind(temporary) == .directory else {
            throw DuskError.chatFolder
        }
        switch try kind(url) {
        case .directory: return url
        default: throw DuskError.chatFolder
        }
    }

    /// The `sources/` folder of a session folder, made when missing.
    public func sources(_ folder: String) throws -> URL {
        let base = try location(folder)
        return try walk(base, [Self.sources])
    }

    /// The workspace folder of a project of the built-in shell, when it is a plain folder
    /// reached without links. nil for anything else.
    public func project(_ path: String) -> URL? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        var folder = workspace
        for part in parts {
            folder = folder.appending(path: part, directoryHint: .notDirectory)
            guard (try? kind(folder)) == .directory else { return nil }
        }
        return folder
    }

    // MARK: File system

    private enum Kind { case missing, directory, other }

    /// What is at `url`, without following a link.
    private func kind(_ url: URL) throws -> Kind {
        var info = stat()
        if lstat(url.path(percentEncoded: false), &info) != 0 {
            guard errno == ENOENT else { throw DuskError.chatFolder }
            return .missing
        }
        return (info.st_mode & S_IFMT) == S_IFDIR ? .directory : .other
    }

    /// mkdir with mode 0700: true when made, false when something already has the name.
    @discardableResult
    private func make(_ url: URL) throws -> Bool {
        if mkdir(url.path(percentEncoded: false), 0o700) == 0 { return true }
        guard errno == EEXIST else { throw DuskError.chatFolder }
        return false
    }

    /// Walk from `base` (made when missing) through `components`, making missing folders and
    /// refusing anything that is not a plain folder.
    private func walk(_ base: URL, _ components: [String]) throws -> URL {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var folder = base
        for component in components {
            folder = folder.appending(path: component, directoryHint: .notDirectory)
            switch try kind(folder) {
            case .directory: break
            case .missing: if try !make(folder), try kind(folder) != .directory { throw DuskError.chatFolder }
            case .other: throw DuskError.chatFolder
            }
        }
        return folder
    }
}

private extension UInt8 {
    var isASCIIAlphanumeric: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }
}
