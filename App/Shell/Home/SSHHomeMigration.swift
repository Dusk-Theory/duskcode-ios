// HOME of the built-in shell was Documents/workspace until it became the app container, as in
// a-Shell. ssh, scp, sftp and ssh-keygen read `~/.ssh`, so the keys, known_hosts and config
// made before that move there once, at launch.
import DuskCore
import Foundation

enum SSHHomeMigration {
    /// Where earlier versions kept them: `.ssh` in Documents/workspace.
    static var legacy: URL { IOSSystemShell.workspace.appending(path: ".ssh", directoryHint: .isDirectory) }
    /// Where ssh looks now: `.ssh` in HOME, the app container.
    static var current: URL { URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).appending(path: ".ssh", directoryHint: .isDirectory) }

    private static let doneKey = "shell.sshMovedToHome"

    /// Moves what `legacy` holds into `current` the first time it runs, never again: a later
    /// file in the workspace's `.ssh` (the workspace is the model's) must not become a key or a
    /// config of the user's. A file `current` already has is never replaced; it stays in
    /// `legacy`. Files end up 0600, folders 0700. Returns the names moved.
    @discardableResult
    static func runOnce(from legacy: URL = legacy, to current: URL = current, defaults: UserDefaults = .standard) -> [String] {
        guard !defaults.bool(forKey: doneKey) else { return [] }
        defaults.set(true, forKey: doneKey)
        do {
            return try move(from: legacy, to: current)
        } catch {
            AppLog.log(.error, .shell, "moving .ssh to HOME failed: \(error.localizedDescription)")
            return []
        }
    }

    static func move(from legacy: URL, to current: URL) throws -> [String] {
        let files = FileManager.default
        guard isFolder(legacy) else { return [] }
        if !isFolder(current) {
            // A file or a link named .ssh is not ours to replace.
            guard (try? files.attributesOfItem(atPath: current.path(percentEncoded: false))) == nil else { return [] }
            try files.createDirectory(at: current, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: current.path(percentEncoded: false))
        var moved: [String] = []
        for item in try files.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) {
            let name = item.lastPathComponent
            let target = current.appending(path: name)
            guard (try? files.attributesOfItem(atPath: target.path(percentEncoded: false))) == nil else { continue }
            try files.moveItem(at: item, to: target)
            try restrict(target)
            moved.append(name)
        }
        if try files.contentsOfDirectory(atPath: legacy.path(percentEncoded: false)).isEmpty {
            try files.removeItem(at: legacy)
        }
        return moved
    }

    /// 0600 for a file, 0700 for a folder and what it holds; a link is left as it is.
    private static func restrict(_ url: URL) throws {
        let files = FileManager.default
        let path = url.path(percentEncoded: false)
        let type = try files.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        switch type {
        case .typeDirectory?:
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
            for child in try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try restrict(child)
            }
        case .typeRegular?:
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        default:
            break
        }
    }

    /// A real folder, not a link to one.
    private static func isFolder(_ url: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.type] as? FileAttributeType
        return type == .typeDirectory
    }
}
