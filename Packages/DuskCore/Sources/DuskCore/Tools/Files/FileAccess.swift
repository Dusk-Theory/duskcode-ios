// Reading and writing one file of a resolved path without following links, and the record
// of what a chat has read, which edits and writes of existing files require.
import Foundation

/// What the file tools may read and write at once. Memory bounds, the same in every mode:
/// `read_file` still hands a large file out in parts.
enum FileAccess {
    /// Larger files are refused: read them in the terminal.
    static let maxFileBytes = 16 * 1024 * 1024
    /// The most bytes `write_file` and `edit_file` leave in a file.
    static let maxWriteBytes = 16 * 1024 * 1024

    /// The bytes of a regular file, opened with O_NOFOLLOW so a link swapped in after the
    /// path was resolved is refused.
    static func read(_ target: FileScope.Target) throws -> Data {
        let fd = open(target.url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ToolFailure("\(target.display) cannot be opened") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw ToolFailure("\(target.display) is not a regular file") }
        guard info.st_size <= maxFileBytes else {
            throw ToolFailure("\(target.display) is larger than \(maxFileBytes / 1024 / 1024) MiB")
        }
        do {
            return try handle.read(upToCount: maxFileBytes + 1) ?? Data()
        } catch {
            throw ToolFailure("\(target.display) cannot be read")
        }
    }

    /// The text of a file: UTF-8 without NUL bytes, else a failure.
    static func text(_ target: FileScope.Target) throws -> String {
        let data = try read(target)
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw ToolFailure("\(target.display) is not a UTF-8 text file")
        }
        return text
    }

    /// Replace the file with `text` atomically: a new file next to it (O_EXCL, O_NOFOLLOW),
    /// then rename, which replaces a link put there meanwhile instead of following it. An
    /// existing file keeps its permissions; a new one gets 0644.
    static func write(_ text: String, to target: FileScope.Target) throws {
        let data = Data(text.utf8)
        guard data.count <= maxWriteBytes else { throw ToolFailure("the new text is larger than \(maxWriteBytes / 1024 / 1024) MiB") }
        let path = target.url.path(percentEncoded: false)
        var mode: mode_t = 0o644
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG else { throw ToolFailure("\(target.display) is not a regular file") }
            mode = info.st_mode & 0o777
        }
        let temporary = target.url.deletingLastPathComponent()
            .appending(path: ".dusk-\(UUID().uuidString).tmp", directoryHint: .notDirectory).path(percentEncoded: false)
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else { throw ToolFailure("\(target.display) cannot be written") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            unlink(temporary)
            throw ToolFailure("\(target.display) cannot be written")
        }
        guard rename(temporary, path) == 0 else {
            unlink(temporary)
            throw ToolFailure("\(target.display) cannot be written")
        }
    }
}

/// The files each chat has read through `read_file`, with what they looked like then.
/// `edit_file` and `write_file` change an existing file only after a read in the same
/// chat, and only while it is unchanged since; their own writes count as a fresh read.
/// Memory only: after a relaunch the model reads again.
public final class ReadLedger: @unchecked Sendable {
    /// Size, modification time and inode: enough to see that a file changed.
    public struct Fingerprint: Sendable, Equatable {
        let size: Int64
        let modified: Int64
        let inode: UInt64
    }

    private let lock = NSLock()
    private var seen: [Int64: [String: Fingerprint]] = [:]

    public init() {}

    func note(chat: Int64, _ url: URL) {
        guard let print = Self.fingerprint(url) else { return }
        lock.withLock { seen[chat, default: [:]][url.path(percentEncoded: false)] = print }
    }

    /// Throws unless `url` was read in `chat` and is unchanged since.
    func requireRead(chat: Int64, _ target: FileScope.Target) throws {
        let path = target.url.path(percentEncoded: false)
        guard let known = lock.withLock({ seen[chat]?[path] }) else {
            throw ToolFailure("read \(target.display) with read_file before changing it")
        }
        guard Self.fingerprint(target.url) == known else {
            throw ToolFailure("\(target.display) changed since you read it; read it again first")
        }
    }

    /// Forget a chat's reads (the chat is gone).
    public func forget(chat: Int64) {
        lock.withLock { seen[chat] = nil }
    }

    static func fingerprint(_ url: URL) -> Fingerprint? {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { return nil }
        let modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        return Fingerprint(size: Int64(info.st_size), modified: modified, inode: UInt64(info.st_ino))
    }
}
