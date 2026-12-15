import SwiftUI

/// Light syntax colouring for code blocks.
func highlight(_ code: String) -> AttributedString {
    let keywords: Set<String> = ["val", "var", "by", "fun", "let", "return", "if", "else", "class", "fn", "import"]
    let pattern = #"("[^"\n]*"|\b(?:val|var|by|fun|let|return|if|else|class|fn|import)\b|\b\w+(?=\s*[(\{])|\b\d+\b)"#
    guard let syntax = try? NSRegularExpression(pattern: pattern) else { return AttributedString(code) }
    let text = code as NSString
    var result = AttributedString()
    var position = 0
    for match in syntax.matches(in: code, range: NSRange(location: 0, length: text.length)) {
        let range = match.range
        if range.location > position {
            result.append(AttributedString(text.substring(with: NSRange(location: position, length: range.location - position))))
        }
        let word = text.substring(with: range)
        let color: Color = if word.hasPrefix("\"") {
            Dusk.mint
        } else if word.first?.isNumber == true {
            Dusk.amber
        } else if keywords.contains(word) {
            Dusk.iris
        } else {
            Color(hex: 0x9CB7E6)
        }
        var piece = AttributedString(word)
        piece.foregroundColor = color
        result.append(piece)
        position = range.location + range.length
    }
    if position < text.length { result.append(AttributedString(text.substring(from: position))) }
    return result
}
