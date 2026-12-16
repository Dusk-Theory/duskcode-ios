// A secret the user typed (a password, a passphrase), held as bytes the app can wipe. A Swift
// String cannot be wiped: the sheet's text field turns its text into SecretBytes at once and
// clears itself, and only these bytes travel on to the client.
import Foundation

final class SecretBytes: @unchecked Sendable {
    private let lock = NSLock()
    private let base: UnsafeMutableRawPointer
    private let capacity: Int
    private var length: Int

    /// The UTF-8 bytes of `text`.
    init(_ text: String) {
        var text = text
        let utf8Count = text.utf8.count
        let capacity = max(1, utf8Count)
        let base = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 1)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: capacity)
        self.capacity = capacity
        self.base = base
        length = text.withUTF8 { utf8 in
            utf8.baseAddress.map { base.copyMemory(from: $0, byteCount: utf8.count) }
            return utf8.count
        }
    }

    deinit {
        wipe()
        base.deallocate()
    }

    /// Number of bytes; 0 once wiped.
    var count: Int { lock.withLock { length } }

    /// Whether every byte of the storage is zero.
    var isWiped: Bool {
        lock.withLock { UnsafeRawBufferPointer(start: base, count: capacity).allSatisfy { $0 == 0 } }
    }

    /// Copies the bytes and a NUL into `buffer` of `size` bytes. False, writing nothing, when
    /// they do not fit or hold a NUL (the client would read a shorter answer than was typed).
    func copy(into buffer: UnsafeMutablePointer<CChar>, size: Int) -> Bool {
        lock.withLock {
            let bytes = UnsafeRawBufferPointer(start: base, count: length)
            guard length < size, !bytes.contains(0) else { return false }
            UnsafeMutableRawPointer(buffer).copyMemory(from: base, byteCount: length)
            buffer[length] = 0
            return true
        }
    }

    /// Overwrites the bytes with zeros in a way the compiler keeps (memset_s).
    func wipe() {
        lock.withLock {
            _ = memset_s(base, capacity, 0, capacity)
            length = 0
        }
    }
}
