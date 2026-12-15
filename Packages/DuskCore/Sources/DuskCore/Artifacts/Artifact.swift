// What a chat made or received: the files in its session folder and in its project, as the
// Artifacts screen lists them.
import Foundation
import UniformTypeIdentifiers

/// One file of a chat's folder or project.
public struct Artifact: Sendable, Equatable, Hashable, Identifiable {
    /// Which folder the file is in.
    public enum Root: String, Sendable {
        /// The chat's session folder (attachments live in its `sources/`).
        case chat
        /// The folder of the chat's project.
        case project
    }

    /// What the file is, for the screen's filter.
    public enum Kind: String, Sendable, CaseIterable {
        case image, document, code, web, archive, media, other
    }

    public var root: Root
    /// Relative to the root folder, "/"-separated.
    public var path: String
    /// Where the file lies now, for previews and sharing.
    public var url: URL
    public var kind: Kind
    public var bytes: Int64
    public var modified: Date?

    public init(root: Root, path: String, url: URL, kind: Kind, bytes: Int64, modified: Date?) {
        self.root = root
        self.path = path
        self.url = url
        self.kind = kind
        self.bytes = bytes
        self.modified = modified
    }

    public var id: String { "\(root.rawValue):\(path)" }
    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// The kind of a file named `name`, from its uniform type.
    public static func kind(of name: String) -> Kind {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return .other }
        if type.conforms(to: .html) || type.conforms(to: .xml) && type.identifier.contains("xhtml") { return .web }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) || type.conforms(to: .json)
            || type.conforms(to: .xml) || type.conforms(to: .yaml) || type.conforms(to: .propertyList) { return .code }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
            || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent) { return .document }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .audiovisualContent) { return .media }
        return .other
    }
}

/// The files of a chat, newest first; `truncated` when the walk stopped at a limit.
public struct ArtifactList: Sendable, Equatable {
    public var items: [Artifact]
    public var truncated: Bool

    public init(items: [Artifact] = [], truncated: Bool = false) {
        self.items = items
        self.truncated = truncated
    }
}
