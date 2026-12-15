// Fixtures of the catalog tests: node folders on disk and a small ZIP writer.
import Compression
import Foundation
@testable import DuskCore

/// A temporary folder that is removed when the test drops it.
final class TempFolder: @unchecked Sendable {
    let url = URL.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    /// Write `text` at `path` below the folder, making folders on the way.
    func write(_ path: String, _ text: String) throws {
        try write(path, Data(text.utf8))
    }

    func write(_ path: String, _ data: Data) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
}

func skillText(_ name: String, _ description: String = "Does a thing.", front: String = "", body: String = "Steps.") -> String {
    "---\nname: \(name)\ndescription: \(description)\n\(front)---\n\(body)\n"
}

/// A library with built-in skills and agents under `shipped` and the user's under `own`.
struct CatalogFixture {
    let shipped = TempFolder()
    let own = TempFolder()
    var library: CatalogLibrary { CatalogLibrary(builtIn: shipped.url, user: own.url) }

    func ship(_ kind: CatalogNode.Kind, _ name: String, _ text: String) throws {
        try shipped.write("\(kind.folder)/\(name)/\(kind.file)", text)
    }

    func add(_ kind: CatalogNode.Kind, _ name: String, _ text: String) throws {
        try own.write("\(kind.folder)/\(name)/\(kind.file)", text)
    }
}

/// A ZIP archive written by hand: stored or deflated entries, optional Unix mode and flags.
enum ZipWriter {
    struct Entry {
        var name: String
        var data: Data
        var deflate = false
        var mode: UInt32 = 0o100644
        var flags: UInt16 = 0
        var crc: UInt32?
    }

    static func archive(_ entries: [Entry]) -> Data {
        var body = Data()
        var directory = Data()
        for entry in entries {
            let packed = entry.deflate ? deflated(entry.data) : entry.data
            let crc = entry.crc ?? CRC32.checksum(entry.data)
            let name = Data(entry.name.utf8)
            let offset = UInt32(body.count)
            let method: UInt16 = entry.deflate ? 8 : 0
            let sizes = [le32(crc), le32(UInt32(packed.count)), le32(UInt32(entry.data.count)), le16(UInt16(name.count))]
            var local = [le32(0x0403_4B50), le16(20), le16(entry.flags), le16(method), le16(0), le16(0)]
            local += sizes + [le16(0), name, packed]
            body += join(local)
            var central = [le32(0x0201_4B50), le16(0x031E), le16(20), le16(entry.flags), le16(method), le16(0), le16(0)]
            central += sizes + [le16(0), le16(0), le16(0), le16(0), le32(entry.mode << 16), le32(offset), name]
            directory += join(central)
        }
        let count = le16(UInt16(entries.count))
        let end = join([le32(0x0605_4B50), le16(0), le16(0), count, count, le32(UInt32(directory.count)),
                        le32(UInt32(body.count)), le16(0)])
        return body + directory + end
    }

    static func deflated(_ data: Data) -> Data {
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: input.count + 1024)
        let count = input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                compression_encode_buffer(target.baseAddress!, target.count, source.baseAddress!, source.count, nil,
                                          COMPRESSION_ZLIB)
            }
        }
        return Data(output.prefix(count))
    }

    private static func join(_ parts: [Data]) -> Data { parts.reduce(into: Data()) { $0.append($1) } }
    private static func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}
