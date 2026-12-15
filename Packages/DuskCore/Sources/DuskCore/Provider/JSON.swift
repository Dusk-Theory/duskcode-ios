import Foundation

/// JSONSerialization helpers. Strings for token counts use serde_json's compact form
/// (sorted keys, unescaped slashes).
enum JSON {
    static func data(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    static func string(_ value: Any) -> String {
        String(decoding: data(value), as: UTF8.self)
    }

    /// A JSON number (not a boolean) as a Double: serde's `as_f64`.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        return number.doubleValue
    }

    /// A non-negative JSON integer: serde's `as_u64`.
    static func unsigned(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        let type = String(cString: number.objCType)
        if ["f", "d"].contains(type) { return nil }
        if type == "Q" { return number.uint64Value }
        let signed = number.int64Value
        return signed >= 0 ? UInt64(signed) : nil
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
