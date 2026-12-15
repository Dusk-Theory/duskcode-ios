// The original's key tests, ported, and fuzzing: any text masks without trapping, spans stay
// in order and in bounds, and a key planted in random text never comes out whole.
// Made-up keys only: none of these was ever issued. "\u{6b}" breaks the literals up so a
// secret scanner does not take this file for a leak.
import Foundation
import Testing
@testable import DuskCore

private func found(_ text: String) -> [String] {
    let bytes = Array(text.utf8)
    return KeyMask.find(text).map { String(decoding: bytes[$0.start..<$0.end], as: UTF8.self) }
}

private let dots = KeyMask.dots

private let keys = [
    "s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy4z",
    "s\u{6b}-proj-Q1w2E3r4T5y6U7i8O9p0A1s2D3f4G5h6_J7k8-L9z",
    "s\u{6b}-ant-api03-Zx9Cv8Bn7Mm6Qw5Er4Ty3Ui2Op1As0DfGhJk",
    "s\u{6b}-or-v1-3f9a1c7e5b2d8046a1b3c5d7e9f0a2b4c6d8e0f1",
    "g\u{68}p_aB3cD4eF5gH6iJ7kL8mN9oP0qR1sT2uV3wX4",
    "g\u{68}o_Zy9Xw8Vu7Ts6Rq5Po4Nm3Lk2Ji1Hg0FeDcBa",
    "g\u{69}thub_pat_11ABCDEFG0123456789_abcdefGHIJKLmnopQRSTuv",
    "g\u{6c}pat-Xy7Zq2Wm9Rt4Lp6Kn1Vb",
    "x\u{6f}xb-123456789012-1234567890123-AbCd3fGh1jKlMn0pQrStUvWx",
    "A\u{4b}IAZ7QW3ERT5YU2IO4P",
    "A\u{49}zaSyD4fG7hJ2kL9mN3pQ6rS8tU1vW5xY0zA3b",
    "h\u{66}_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789",
    "s\u{6b}_live_51Hx9AbCdEfGhIjKlMn",
    "s\u{6b}_test_4eC39HqLyjWDarjtT1zdp7dc",
    "p\u{6b}_live_9Zy8Xw7Vu6Ts5Rq4Po3N",
    "n\u{76}api-Ab1Cd2Ef3Gh4Ij5Kl6Mn7Op8",
    "g\u{73}k_Q9w8E7r6T5y4U3i2O1p0Asdf",
    "r\u{38}_Mn4Bv7Cx1Za9Sd3Fg6Hj2Kl5",
    "e\u{79}JhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r",
]

@Test func wellKnownPrefixesAreFound() {
    for key in keys {
        #expect(found("here: \(key) ok") == [key], "\(key)")
    }
}

@Test func aHiddenKeyKeepsItsPrefixAndAFixedRunOfDots() {
    #expect(KeyMask.mask("use s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8t now") == "use sk-Ab3\(dots) now")
    #expect(KeyMask.mask("use s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy4zAb3dEf6hIj9kLm2nOp5q now") == "use sk-Ab3\(dots) now")
    #expect(KeyMask.mask("k=s\u{6b}-proj-Q1w2E3r4T5y6U7i8O9p0A1s2D3") == "k=sk-proj-Q1w\(dots)")
}

@Test func namedValuesAreFoundWhenTheyLookRandom() {
    #expect(found("OPENAI_API_KEY=Zx81Cv7Bn6Mm5Qw4Er3T") == ["Zx81Cv7Bn6Mm5Qw4Er3T"])
    #expect(found(#"{"api_key": "q7W2e9R4t1Y6u3I8o5P0"}"#) == ["q7W2e9R4t1Y6u3I8o5P0"])
    #expect(found("password: 'Hunter2Hunter2Xy9Z'") == ["Hunter2Hunter2Xy9Z"])
    #expect(KeyMask.mask("export OPENAI_API_KEY=s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8tUv") == "export OPENAI_API_KEY=sk-Ab3\(dots)")
}

@Test func bearerTokensAndPrivateKeyBlocksAreFound() {
    #expect(found("Authorization: Bearer A1b2C3d4E5f6G7h8I9j0K") == ["A1b2C3d4E5f6G7h8I9j0K"])
    let block = "-----B\u{45}GIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\nQyNTUxOQAAACD\n-----END OPENSSH PRIVATE KEY-----"
    let text = "key:\n\(block)\ndone"
    #expect(found(text) == [block])
    #expect(KeyMask.mask(text) == "key:\n-----B\u{45}GIN OPENSSH PRIVATE KEY-----\(dots)\ndone")
    let cut = "-----B\u{45}GIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\nqhkiG9w0BAQEFAAOC\n\nafter"
    #expect(found(cut) == ["-----B\u{45}GIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\nqhkiG9w0BAQEFAAOC"])
    #expect(found("-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkq\n-----END PUBLIC KEY-----").isEmpty)
}

@Test func ordinaryTextIsLeftAlone() {
    let texts = [
        "commit 9fceb02d0ae598e95dc970b74767f19372d61af8\nAuthor: someone",
        "a1b2c3d (HEAD -> sk-fix-login-bug-2024) merge 3f9a1c7e5b2d8046a1b3c5d7e9f0a2b4c6d8e0f1",
        "s\u{6b}-implementation-plan-v2-for-the-new-release",
        "id 123e4567-e89b-12d3-a456-426614174000 and request_id: 123e4567-e89b-12d3-a456-426614174000",
        "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgA\u{4b}IAZ7QW3ERT5YU2IO4P+eyJhbGciOiJIUzI1NiJ9AAAA",
        "/home/me/s\u{6b}-proj-Q1w2E3r4T5y6U7i8O9p0A1s2D3f4/notes.md",
        "C:\\keys\\g\u{68}p_aB3cD4eF5gH6iJ7kL8mN9oP0qR1sT2uV3wX4.txt",
        "./src/text/keys/find.rs:42: fn random",
        "the task-list and ask-me-anything and desk-lamp",
        "risk-averse, mask-keys, flask-app",
        "sk-abc", "sk-learn is a library", "max_tokens = 4096", "token_count: 123456789012345678",
        "primary_key: user_id_and_timestamp_2024", "password: hunter2",
        "api_key: ${{ secrets.OPENAI_API_KEY }}", "keyboard: https://example.com/layouts/international",
        "ASIAPACIFICREGIONS are listed", "Bearer token", "== key == value",
        "Привет, мир: ключ не найден", "",
    ]
    for text in texts {
        #expect(found(text).isEmpty, "\(text)")
        #expect(KeyMask.mask(text) == text)
    }
}

@Test func severalKeysAreHiddenApartAndTextAroundThemStays() {
    let text = "é first s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8tUv, then g\u{68}p_aB3cD4eF5gH6iJ7kL8mN9oP0qR1sT2uV3wX4."
    #expect(KeyMask.mask(text) == "é first sk-Ab3\(dots), then ghp_aB3\(dots).")
}

@Test func aGrowingKeyIsHeldHidden() {
    let key = "s\u{6b}-Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy4z"
    let full = Array("key \(key) and more".utf8)
    for end in 4...full.count {
        let text = String(decoding: full[..<end], as: UTF8.self)
        let spans = KeyMask.find(text, growing: true)
        // Whatever of the key is written so far lies inside a span past its first 6 bytes.
        if end > 4 + 6, end <= 4 + key.utf8.count { #expect(spans.contains { $0.start == 4 }, "\(end)") }
    }
    #expect(KeyMask.find("use sk-learn now", growing: true).isEmpty)
    #expect(KeyMask.find("API_KEY=Zx81", growing: true).count == 1)
}

// MARK: Fuzzing

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Pieces that matter to the rules: prefixes, separators, names, PEM lines, other scripts.
private let pieces = ["sk-", "ghp_", "AKIA", "eyJ", "Bearer ", "bearer\t", "API_KEY=", "\"token\": \"", "password:",
                      "-----BEGIN RSA PRIVATE KEY-----\n", "-----END ", "-----", "\n", "\r\n", " ", "=", ":", ".",
                      "/", "_", "-", "'", "\"", "Ab3dEf6h", "Ij9kLm2n", "0123", "zzzz", "é", "ключ", "日本", "🔑",
                      "\u{0}", "\u{301}", "+", "~"]

private func randomText(_ rng: inout Seeded, length: Int) -> String {
    var text = ""
    for _ in 0..<Int.random(in: 0...length, using: &rng) {
        if Bool.random(using: &rng) {
            text += pieces[Int.random(in: 0..<pieces.count, using: &rng)]
        } else {
            text.unicodeScalars.append(Unicode.Scalar(UInt8.random(in: 0x20...0x7E, using: &rng)))
        }
    }
    return text
}

@Test func anyTextMasksWithSpansInOrderAndInBounds() {
    for seed: UInt64 in [0x5EED_0001, 0xD05C_C0DE, 0x0BAD_F00D] {
        var rng = Seeded(state: seed)
        for index in 0..<400 {
            let text = randomText(&rng, length: 40)
            let count = text.utf8.count
            for growing in [false, true] {
                var last = 0
                for span in KeyMask.find(text, growing: growing) {
                    #expect(span.start >= last && span.start < span.end && span.end <= count, "\(seed) \(index)")
                    #expect(span.keep <= span.end - span.start, "\(seed) \(index)")
                    last = span.end
                }
            }
            #expect(KeyMask.mask(text).utf8.count <= count + KeyMask.find(text).count * dots.utf8.count, "\(seed) \(index)")
        }
    }
}

@Test func aKeyPlantedInRandomTextNeverComesOutWhole() {
    for seed: UInt64 in [0x5EED_0002, 0xFACE_FEED, 0x1234_5678] {
        var rng = Seeded(state: seed)
        for index in 0..<400 {
            let key = keys[Int.random(in: 0..<keys.count, using: &rng)]
            let text = randomText(&rng, length: 12) + " " + key + " " + randomText(&rng, length: 12)
            let masked = KeyMask.mask(text)
            // The part after what a hidden key shows (at most prefix + 3) never survives.
            #expect(!masked.contains(String(key.suffix(10))), "\(seed) \(index): \(masked)")
        }
    }
}
