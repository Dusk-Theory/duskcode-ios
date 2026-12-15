// A fixed key for tests, and the store as the tests open it.
import Foundation
@testable import DuskCore

extension Sealer {
    /// A fixed key that the store already knows (not adopting).
    static let fixture = Sealer(key: Data(repeating: 7, count: 32), adopting: false)!
    /// The same key, new to the store: what the first launch after an upgrade sees.
    static let adoptingFixture = Sealer(key: Data(repeating: 7, count: 32), adopting: true)!
    /// Another key: a database sealed with `fixture` does not verify under it.
    static let otherKey = Sealer(key: Data(repeating: 9, count: 32), adopting: false)!
}

extension SQLiteStore {
    /// The store with the fixture key, which it knows already.
    convenience init(path: String) throws {
        try self.init(path: path, sealer: .fixture)
    }
}
