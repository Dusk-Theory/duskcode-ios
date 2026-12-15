// The files in a chat's `sources/` folder. The shell and the Files app can write the same
// folder, so every open refuses links (O_NOFOLLOW) and anything but a regular file, and a new
// file is created exclusively (CWE-59, CWE-367).
import Foundation

/// Reads and writes attachment files of session folders.
public struct SourceStore: Sendable {
    let folders: ChatFolders

    public init(folders: ChatFolders) {
        self.folders = folders
    }

    /// Keep `data` as a new file of `folder`'s `sources/` named `file` (a plain name).
    /// `dusk.chat_folder` when the folder cannot be reached or the name is taken.
    func write(_ data: Data, file: String, folder: String) throws {
        guard SourceNames.isPlain(file) else { throw DuskError.chatFolder }
        let url = try folders.sources(folder).appending(path: file, directoryHint: .notDirectory)
        let fd = open(url.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw DuskError.chatFolder }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
            unlink(url.path(percentEncoded: false))
            throw DuskError.chatFolder
        }
    }

    /// The bytes of an attachment, at most `limit`. `dusk.missing_source` when the file is
    /// gone, is a link or not a regular file, or is larger than `limit`.
    public func read(_ attachment: Attachment, limit: Int) throws -> Data {
        let url = try self.url(attachment)
        let fd = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw DuskError.missingSource }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= limit else {
            throw DuskError.missingSource
        }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { throw DuskError.missingSource }
        return data
    }

    /// The file is there as a regular file.
    public func exists(_ attachment: Attachment) -> Bool {
        guard let url = try? url(attachment) else { return false }
        var info = stat()
        return lstat(url.path(percentEncoded: false), &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// Delete an attachment's file (a chip removed before sending); links are left alone.
    public func remove(_ attachment: Attachment) {
        guard exists(attachment), let url = try? url(attachment) else { return }
        unlink(url.path(percentEncoded: false))
    }

    /// Where the file lies. Only a valid payload names a file.
    public func url(_ attachment: Attachment) throws -> URL {
        guard attachment.isValid else { throw DuskError.missingSource }
        return try folders.sources(attachment.folder).appending(path: attachment.file, directoryHint: .notDirectory)
    }
}
