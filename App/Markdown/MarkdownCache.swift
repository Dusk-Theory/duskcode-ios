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

    /// Coloured code, keyed by the worn theme and the language as well as the text.
    func highlighted(_ code: String, language: String) -> AttributedString {
        let key = ThemeStore.shared.theme.id + "\u{1}" + language + "\u{1}" + code as NSString
        if let hit = colored.object(forKey: key) { return hit.text }
        let text = highlight(code, language: language)
        colored.setObject(Colored(text), forKey: key, cost: code.utf16.count + 1)
        return text
    }
}
