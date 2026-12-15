// The search across chats (D15): what the user and the model said in saved chats.
import Foundation

extension Engine {
    /// Messages holding `text` (trimmed; case and diacritics folded, `TextFold`), newest
    /// first, at most `SearchHit.limit`. Fewer than `SearchHit.minQuery` characters find
    /// nothing; more than `SearchHit.maxQuery` throw `dusk.too_large`. Temporary chats are
    /// never searched.
    public func search(_ text: String) throws -> [SearchHit] {
        guard let store else { throw DuskError.notOpen }
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= SearchHit.minQuery else { return [] }
        guard query.count <= SearchHit.maxQuery else { throw DuskError.tooLarge }
        return try store.search(query, limit: SearchHit.limit)
    }
}
