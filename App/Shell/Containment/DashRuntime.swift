// What the app does around a-Shell's dash binary (the Auxiliary release it pins) that this
// build of dash does not do itself: stopping a running line, and closing the descriptors it
// leaks. dash_iOS has fixed the leak in its source (2026, "Close command descriptors and
// streams on iOS"); a dash built from that source would not need `Leaks`.
import Darwin
import Foundation

enum DashRuntime {
    /// ios_system runs these instances in turn (`dash`, then `dashA`…).
    private static let images = ["dash", "dashA", "dashB", "dashC", "dashD", "dashE"]

    /// dash's SKIPFUNC: what `return` sets to leave the running function or script.
    private static let skipFunction: Int32 = 4

    /// Makes every running dash unwind at its next command, as `return` would. Setting
    /// dash's `intpending` instead runs its onint(), which raises SIGINT and ends the app.
    static func skipRunningLines() {
        forEachLoaded { image in
            dlsym(image, "evalskip")?.assumingMemoryBound(to: Int32.self).pointee = skipFunction
        }
    }

    /// ios_system unloads an instance after its run, so a loaded one is running.
    static var isRunning: Bool {
        var running = false
        forEachLoaded { _ in running = true }
        return running
    }

    private static func forEachLoaded(_ body: (UnsafeMutableRawPointer) -> Void) {
        for name in images {
            let path = Bundle.main.bundleURL.appending(path: "Frameworks/\(name).framework/\(name)")
            guard let image = dlopen(path.path(percentEncoded: false), RTLD_NOLOAD | RTLD_LAZY) else { continue }
            defer { dlclose(image) }
            body(image)
        }
    }
}

extension DashRuntime {
    /// Before a redirection dash saves the standard descriptor it replaces
    /// (`fcntl(fd, F_DUPFD, 10)`) and never closes the copy: each `>` of a line leaks one
    /// descriptor of the app, which ends at its limit. `Leaks` closes those copies once
    /// the line has ended.
    struct Leaks {
        private struct FileID: Hashable { let device: dev_t, inode: ino_t }

        private let open: Set<Int32>
        private let standard: Set<FileID>

        /// Taken before the line: a descriptor open now is never closed.
        init() {
            open = Set(Self.descriptors())
            standard = Set((0...2).compactMap(Self.identity))
        }

        /// Closes what the line opened at 10 or above that is a copy of descriptor 0, 1 or 2
        /// of the app (same device and inode). Nothing while a dash still runs: it could
        /// restore from a copy.
        func close() {
            guard !DashRuntime.isRunning else { return }
            for fd in Self.descriptors() where fd >= 10 && !open.contains(fd) {
                if let id = Self.identity(fd), standard.contains(id) { Darwin.close(fd) }
            }
        }

        private static func descriptors() -> [Int32] {
            (0..<getdtablesize()).filter { fcntl($0, F_GETFD) != -1 }
        }

        private static func identity(_ fd: Int32) -> FileID? {
            var status = stat()
            guard fstat(fd, &status) == 0 else { return nil }
            return FileID(device: status.st_dev, inode: status.st_ino)
        }
    }
}
