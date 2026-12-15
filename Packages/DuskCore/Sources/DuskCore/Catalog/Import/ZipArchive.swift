// The files of a .zip, read from its central directory: stored and deflated entries only,
// no encryption, no ZIP64, no parts on other disks. The archive is untrusted: every offset
// and size is checked against the data, the sizes it declares are bounded before anything
// is inflated, inflating stops at the declared size, and each file must match its CRC-32.
import Compression
import Foundation

enum ZipArchive {
    /// The largest archive read at all.
    static let maxArchiveBytes = 4 * 1024 * 1024
    /// Entries looked at, folders and hidden files included.
    static let maxEntries = 1000

    /// The files (not folders, not hidden) of `data`, by the path the archive gives them,
    /// with their contents. `dusk.node_path` for a path that could leave the folder,
    /// `dusk.node_archive` for an archive this cannot read, `dusk.node_link` for
    /// a symbolic link, `dusk.node_too_many_files` and `dusk.node_too_large` past the caps.
    static func entries(_ data: Data, maxFiles: Int, maxBytes: Int) throws -> [(path: String, data: Data)] {
        let bytes = [UInt8](data)
        guard bytes.count <= maxArchiveBytes, let end = endRecord(bytes) else { throw DuskError.nodeArchive }
        guard u16(bytes, end + 4) == 0, u16(bytes, end + 6) == 0 else { throw DuskError.nodeArchive }
        let count = Int(u16(bytes, end + 10))
        let size = Int(u32(bytes, end + 12)), start = Int(u32(bytes, end + 16))
        guard count < 0xFFFF, count <= maxEntries, start <= end, size <= end - start else { throw DuskError.nodeArchive }
        var files: [(path: String, data: Data)] = []
        var total = 0
        var cursor = start
        for _ in 0..<count {
            guard cursor + 46 <= end, u32(bytes, cursor) == 0x0201_4B50 else { throw DuskError.nodeArchive }
            let flags = u16(bytes, cursor + 8), method = u16(bytes, cursor + 10)
            let crc = u32(bytes, cursor + 16)
            let packed = Int(u32(bytes, cursor + 20)), unpacked = Int(u32(bytes, cursor + 24))
            let nameLength = Int(u16(bytes, cursor + 28))
            let skip = nameLength + Int(u16(bytes, cursor + 30)) + Int(u16(bytes, cursor + 32))
            let mode = u32(bytes, cursor + 38) >> 16
            let local = Int(u32(bytes, cursor + 42))
            guard cursor + 46 + skip <= end,
                  let name = String(bytes: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], encoding: .utf8)
            else { throw DuskError.nodeArchive }
            cursor += 46 + skip
            if name.hasSuffix("/") { continue }
            // Finder's `__MACOSX/` copies and other hidden files are never read.
            if try NodeBundle.parts(name).contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) { continue }
            // Unix mode in the upper half of the external attributes: a link is refused.
            if mode & 0o170000 == 0o120000 { throw DuskError.nodeLink }
            guard flags & 0x41 == 0, method == 0 || method == 8,
                  packed != 0xFFFF_FFFF, unpacked != 0xFFFF_FFFF else { throw DuskError.nodeArchive }
            total += unpacked
            guard files.count < maxFiles else { throw DuskError.nodeTooManyFiles }
            guard unpacked <= maxBytes, total <= maxBytes else { throw DuskError.nodeTooLarge }
            let content = try read(bytes, local: local, packed: packed, unpacked: unpacked, method: method, limit: start)
            guard CRC32.checksum(content) == crc else { throw DuskError.nodeArchive }
            files.append((name, Data(content)))
        }
        return files
    }

    /// The entry whose local header is at `local`; its data must end before `limit`.
    private static func read(_ bytes: [UInt8], local: Int, packed: Int, unpacked: Int, method: UInt16,
                             limit: Int) throws -> [UInt8] {
        guard local + 30 <= limit, u32(bytes, local) == 0x0403_4B50 else { throw DuskError.nodeArchive }
        let offset = local + 30 + Int(u16(bytes, local + 26)) + Int(u16(bytes, local + 28))
        guard offset <= limit, packed <= limit - offset else { throw DuskError.nodeArchive }
        let source = bytes[offset..<(offset + packed)]
        if method == 0 {
            guard packed == unpacked else { throw DuskError.nodeArchive }
            return Array(source)
        }
        guard unpacked > 0, packed > 0 else {
            guard unpacked == 0 else { throw DuskError.nodeArchive }
            return []
        }
        // One byte more than declared: filling it means the entry inflates past its size.
        var output = [UInt8](repeating: 0, count: unpacked + 1)
        let written = source.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { target in
                compression_decode_buffer(target.baseAddress!, target.count, input.baseAddress!, input.count, nil,
                                          COMPRESSION_ZLIB)
            }
        }
        guard written == unpacked else { throw DuskError.nodeArchive }
        return Array(output.prefix(unpacked))
    }

    /// The offset of the end of central directory record, searched backwards over the
    /// longest comment a record may have.
    private static func endRecord(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 0xFFFF)
        for offset in stride(from: bytes.count - 22, through: lowest, by: -1) where u32(bytes, offset) == 0x0605_4B50 {
            return offset
        }
        return nil
    }

    private static func u16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
    }

    private static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
}

/// CRC-32 (IEEE 802.3), as ZIP stores it.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { crc, byte in table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    }
}
