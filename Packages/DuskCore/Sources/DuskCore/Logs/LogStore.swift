// The log on the device: `<directory>/dusk.jsonl`, one JSON object per line, rotated to
// `dusk.1.jsonl` past 2 MiB. Every message is masked (`KeyMask`) and cut before it is
// queued, so a key pasted into an error never reaches the file or the unified log; the
// unified-log mirror marks the message private. Nothing leaves the device (D18).
//
// Files: the folder is excluded from backups; on iOS each file is protected until the
// first unlock after a restart, like the chat database, so a turn that ends while the
// device is locked is still logged. A link planted at a log path is not followed.
import Foundation
import os

public actor LogStore: IncidentSink {
    public static let maxBytes = 2 * 1024 * 1024
    /// Characters kept of one message.
    public static let maxMessage = 8 * 1024
    public static let fileName = "dusk.jsonl"
    public static let olderName = "dusk.1.jsonl"

    public nonisolated let directory: URL
    private let maxBytes: Int
    private nonisolated let now: @Sendable () -> Date
    private nonisolated let mirror: Logger?
    private nonisolated let queue = Queue()

    /// `mirror` also sends each entry to the unified log (`os.Logger`), message private.
    public init(directory: URL, enabled: Bool = true, maxBytes: Int = LogStore.maxBytes, mirror: Bool = true,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.now = now
        self.mirror = mirror ? Logger(subsystem: "dev.duskcode.ios", category: "dusk") : nil
        queue.setEnabled(enabled)
    }

    private var file: URL { directory.appending(path: Self.fileName) }
    private var older: URL { directory.appending(path: Self.olderName) }

    // MARK: Writing

    /// Logging is on: off, `log` drops everything at once, a running process included.
    public nonisolated var isEnabled: Bool { queue.enabled }

    public nonisolated func setEnabled(_ enabled: Bool) { queue.setEnabled(enabled) }

    /// Queue an entry and write it soon, in order. Returns at once; safe from any thread.
    public nonisolated func log(_ level: LogLevel, _ category: LogCategory, _ message: String) {
        guard queue.enabled else { return }
        let masked = Self.prepare(message)
        mirror?.log(level: level.osType, "[\(category.rawValue, privacy: .public)] \(masked, privacy: .private)")
        let time = Int64((now().timeIntervalSince1970 * 1000).rounded())
        queue.push(LogEntry(time: time, level: level, category: category, message: masked))
        Task { await self.flush() }
    }

    public nonisolated func record(_ incident: Incident) {
        log(incident.level, incident.category, incident.message)
    }

    /// The message as stored: keys hidden, at most `maxMessage` characters.
    static func prepare(_ message: String) -> String {
        let masked = KeyMask.mask(message)
        return masked.count > maxMessage ? String(masked.prefix(maxMessage)) + "\u{2026}" : masked
    }

    /// Write everything queued so far.
    public func flush() {
        let batch = queue.take()
        guard !batch.isEmpty else { return }
        do {
            try append(batch)
        } catch {
            // The log cannot report its own failure to itself.
            mirror?.error("log write failed: \(String(describing: error), privacy: .private)")
        }
    }

    private func append(_ entries: [LogEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        try prepareDirectory()
        var size = Self.regularSize(file) ?? 0
        var data = Data()
        for entry in entries {
            var line = try encoder.encode(entry)
            line.append(0x0A)
            if size + data.count > 0, size + data.count + line.count > maxBytes {
                try write(data)
                try rotate()
                size = 0
                data = Data()
            }
            data.append(line)
        }
        try write(data)
    }

    private func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try Self.protect(file)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private func prepareDirectory() throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = directory
        try folder.setResourceValues(values)
    }

    private func rotate() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: older.path(percentEncoded: false)) { try manager.removeItem(at: older) }
        try manager.moveItem(at: file, to: older)
    }

    private static func protect(_ url: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: url.path(percentEncoded: false))
        #endif
    }

    /// The size of a regular file at `url`; nil when there is none or it is a link.
    private static func regularSize(_ url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (attributes[.size] as? NSNumber)?.intValue
    }

    // MARK: Reading

    /// The newest `limit` entries, oldest first, after writing what is queued. Lines that
    /// do not decode are skipped.
    public func entries(limit: Int = 5_000) -> [LogEntry] {
        flush()
        let decoder = JSONDecoder()
        let lines = [older, file].flatMap { url -> [Substring] in
            guard Self.regularSize(url) != nil, let data = try? Data(contentsOf: url) else { return [] }
            return String(decoding: data, as: UTF8.self).split(separator: "\n")
        }
        return lines.suffix(limit).compactMap { try? decoder.decode(LogEntry.self, from: Data($0.utf8)) }
    }

    /// Forget every entry, queued and written.
    public func clear() throws {
        _ = queue.take()
        let manager = FileManager.default
        for url in [file, older] where manager.fileExists(atPath: url.path(percentEncoded: false)) {
            try manager.removeItem(at: url)
        }
    }

    // MARK: Queue

    /// Entries waiting to be written and the switch, shared by every thread that logs.
    private final class Queue: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: [LogEntry] = []
        private var on = true

        var enabled: Bool { lock.withLock { on } }

        func setEnabled(_ enabled: Bool) {
            lock.withLock {
                on = enabled
                if !enabled { pending.removeAll() }
            }
        }

        func push(_ entry: LogEntry) { lock.withLock { pending.append(entry) } }

        func take() -> [LogEntry] {
            lock.withLock {
                defer { pending.removeAll() }
                return pending
            }
        }
    }
}

private extension LogLevel {
    var osType: OSLogType {
        switch self {
        case .debug: .debug
        case .info: .info
        case .warning: .default
        case .error: .error
        case .fault: .fault
        }
    }
}
