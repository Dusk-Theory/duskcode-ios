// Importing a skill or agent from Files: folders and .zip archives are checked against the
// caps, paths that could leave the folder are refused, links are never followed.
import Foundation
import Testing
@testable import DuskCore

private func entries(_ pairs: [(String, String)]) -> [(path: String, data: Data)] {
    pairs.map { ($0.0, Data($0.1.utf8)) }
}

@Test func aBundleSitsAtTheTopOrInOneFolder() throws {
    let flat = try NodeBundle(kind: .skill, entries: entries([("SKILL.md", skillText("notes")), ("refs/a.md", "A"),
                                                             (".DS_Store", "x"), ("__MACOSX/._SKILL.md", "x")]))
    #expect(flat.node.name == "notes" && flat.files.keys.sorted() == ["SKILL.md", "refs/a.md"])
    let nested = try NodeBundle(kind: .skill, entries: entries([("tidy/SKILL.md", skillText("tidy").replacingOccurrences(of: "name: tidy\n", with: "")),
                                                               ("tidy/run.sh", "echo")]))
    #expect(nested.node.name == "tidy" && nested.files.keys.sorted() == ["SKILL.md", "run.sh"])
    let hinted = try NodeBundle(kind: .skill, entries: entries([("SKILL.md", "---\ndescription: d\n---\nx")]), hint: "picked")
    #expect(hinted.node.name == "picked")

    #expect(throws: DuskError.nodeMissing) { try NodeBundle(kind: .agent, entries: entries([("SKILL.md", skillText("x"))])) }
    #expect(throws: DuskError.nodeMissing) {
        try NodeBundle(kind: .skill, entries: entries([("a/SKILL.md", skillText("a")), ("b/SKILL.md", skillText("b"))]))
    }
    #expect(throws: DuskError.nodeName) {
        try NodeBundle(kind: .skill, entries: entries([("SKILL.md", "---\ndescription: d\n---\nx")]), hint: "My Skill")
    }
    #expect(throws: DuskError.nodeNotText) {
        try NodeBundle(kind: .skill, entries: [("SKILL.md", Data(skillText("n").utf8)), ("notes.md", Data([0xFF, 0xFE, 0x00]))])
    }
}

@Test func aBundleRefusesPathsThatLeaveItsFolder() {
    for path in ["../SKILL.md", "/etc/SKILL.md", "a/../../SKILL.md", "a//b", "a\\b", "./SKILL.md", "a/\u{7}b"] {
        #expect(throws: DuskError.nodePath, "\(path)") {
            try NodeBundle(kind: .skill, entries: entries([("SKILL.md", skillText("n")), (path, "x")]))
        }
    }
    let deep = (0..<10).map { "d\($0)" }.joined(separator: "/") + "/f.txt"
    #expect(throws: DuskError.nodePath) { try NodeBundle(kind: .skill, entries: entries([("SKILL.md", skillText("n")), (deep, "x")])) }
}

@Test func aBundleIsCappedInFilesAndBytes() {
    let many = (0...NodeBundle.maxFiles).map { ("f\($0).txt", "x") }
    #expect(throws: DuskError.nodeTooManyFiles) { try NodeBundle(kind: .skill, entries: entries([("SKILL.md", skillText("n"))] + many)) }
    let big = Data(count: NodeBundle.maxBytes)
    #expect(throws: DuskError.nodeTooLarge) {
        try NodeBundle(kind: .skill, entries: [("SKILL.md", Data(skillText("n").utf8)), ("blob.bin", big)])
    }
}

@Test func aPickedFolderIsReadWithoutFollowingLinks() throws {
    let folder = TempFolder()
    try folder.write("skill/SKILL.md", skillText("skill"))
    try folder.write("skill/references/api.md", "API")
    try folder.write("skill/.git/HEAD", "ref")
    let bundle = try NodeBundle.read(folder: folder.url.appending(path: "skill"), kind: .skill)
    #expect(bundle.files.keys.sorted() == ["SKILL.md", "references/api.md"])

    let outside = TempFolder()
    try outside.write("secret.txt", "secret")
    try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "skill/link"), withDestinationURL: outside.url)
    #expect(throws: DuskError.nodeLink) { try NodeBundle.read(folder: folder.url.appending(path: "skill"), kind: .skill) }
}

@Test func zipArchivesAreReadStoredOrDeflated() throws {
    let text = skillText("zipped", body: String(repeating: "Steps to follow. ", count: 200))
    let data = ZipWriter.archive([
        .init(name: "zipped/", data: Data(), mode: 0o040755),
        .init(name: "zipped/SKILL.md", data: Data(text.utf8), deflate: true),
        .init(name: "zipped/notes.txt", data: Data("plain".utf8)),
        .init(name: "__MACOSX/zipped/._SKILL.md", data: Data([0, 1, 2])),
    ])
    let folder = TempFolder()
    try folder.write("zipped.zip", data)
    let bundle = try NodeBundle.read(zip: folder.url.appending(path: "zipped.zip"), kind: .skill)
    #expect(bundle.node.name == "zipped" && bundle.files["SKILL.md"] == Data(text.utf8))
    #expect(bundle.files["notes.txt"] == Data("plain".utf8) && bundle.files.count == 2)
}

@Test func zipArchivesThatCannotBeTrustedAreRefused() throws {
    let skill = Data(skillText("z").utf8)
    func read(_ entries: [ZipWriter.Entry]) throws {
        _ = try ZipArchive.entries(ZipWriter.archive(entries), maxFiles: NodeBundle.maxFiles, maxBytes: NodeBundle.maxBytes)
    }
    #expect(throws: DuskError.nodeLink) { try read([.init(name: "SKILL.md", data: skill), .init(name: "l", data: Data("/etc".utf8), mode: 0o120777)]) }
    #expect(throws: DuskError.nodeArchive) { try read([.init(name: "SKILL.md", data: skill, flags: 1)]) }
    #expect(throws: DuskError.nodeArchive) { try read([.init(name: "SKILL.md", data: skill, crc: 7)]) }
    #expect(throws: DuskError.nodePath) { try read([.init(name: "../SKILL.md", data: skill)]) }
    #expect(throws: DuskError.nodeTooLarge) { try read([.init(name: "big", data: Data(count: NodeBundle.maxBytes + 1), deflate: true)]) }
    #expect(throws: DuskError.nodeArchive) { _ = try ZipArchive.entries(Data("not a zip".utf8), maxFiles: 5, maxBytes: 100) }
    // A deflated entry that inflates past the size it declares.
    var lying = ZipWriter.archive([.init(name: "SKILL.md", data: Data(count: 4000), deflate: true)])
    let header = lying.range(of: Data([0x50, 0x4B, 0x01, 0x02]))!.lowerBound
    lying.replaceSubrange((header + 24)..<(header + 28), with: Data([0x10, 0, 0, 0]))
    #expect(throws: DuskError.nodeArchive) { _ = try ZipArchive.entries(lying, maxFiles: 5, maxBytes: 100_000) }
}

/// Random bytes flipped in a valid archive: it is read or refused, never more than the caps.
@Test func zipArchivesSurviveRandomDamage() throws {
    let valid = ZipWriter.archive([
        .init(name: "s/SKILL.md", data: Data(skillText("s").utf8), deflate: true),
        .init(name: "s/a.txt", data: Data("text".utf8)),
    ])
    var generator = SystemRandomNumberGenerator()
    for _ in 0..<3000 {
        var bytes = [UInt8](valid)
        for _ in 0..<Int.random(in: 1...6, using: &generator) {
            bytes[Int.random(in: 0..<bytes.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
        }
        if Bool.random(using: &generator) { bytes.removeLast(Int.random(in: 0...20, using: &generator)) }
        do {
            let files = try ZipArchive.entries(Data(bytes), maxFiles: 10, maxBytes: 4096)
            #expect(files.count <= 10 && files.reduce(0) { $0 + $1.data.count } <= 4096)
        } catch let error as DuskError {
            #expect(error.code.hasPrefix("dusk.node_"))
        }
    }
}
