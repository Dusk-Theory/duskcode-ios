// The character count shown under a message: the number of Unicode scalar values, the
// count Android stores, so both read the same `dusk.stats:` detail.
import Foundation

public enum TextStats {
    public static func count(_ text: String) -> Int64 {
        Int64(text.unicodeScalars.count)
    }
}
