import DuskCore
import SwiftUI

/// Parsed answers and coloured code kept while scrolling, bounded in size. Stream partials
/// are not kept, except the newest one: the finished answer usually equals it.
@MainActor
final class MarkdownCache {
    static let shared = MarkdownCache()

    private final class Parsed {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private final class Colored {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }

    private let parsed = NSCache<NSString, Parsed>()
    private let colored = NSCache<NSString, Colored>()
    private var live: (text: String, blocks: [MarkdownBlock])?

    private init() {
        parsed.totalCostLimit = 720_000
        colored.totalCostLimit = 360_000
    }

    func blocks(_ text: String) -> [MarkdownBlock]? {
        if let live, live.text == text { return live.blocks }
        return parsed.object(forKey: text as NSString)?.blocks
    }

    func keep(_ text: String, _ blocks: [MarkdownBlock], streaming: Bool) {
        if streaming {
            live = (text, blocks)
        } else {
            parsed.setObject(Parsed(blocks), forKey: text as NSString, cost: text.utf16.count + blocks.count * 32 + 1)
        }
    }

    func highlighted(_ code: String) -> AttributedString {
        if let hit = colored.object(forKey: code as NSString) { return hit.text }
        let text = highlight(code)
        colored.setObject(Colored(text), forKey: code as NSString, cost: code.utf16.count + 1)
        return text
    }
}
