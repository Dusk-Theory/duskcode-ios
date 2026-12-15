// Code colouring: the core's bounded lexer (`SyntaxHighlighter`) painted with the worn
// theme's syntax colours.
import DuskCore
import SwiftUI

/// `code` coloured as `language` (a fence info string; unknown gets the generic lexer).
func highlight(_ code: String, language: String) -> AttributedString {
    let palette = ThemeStore.shared.palette
    var result = AttributedString()
    for segment in SyntaxHighlighter.segments(code, language: language) {
        var piece = AttributedString(segment.text)
        switch segment.token {
        case .plain: break
        case .keyword: piece.foregroundColor = palette.keyword
        case .function: piece.foregroundColor = palette.function
        case .type: piece.foregroundColor = palette.type
        case .string: piece.foregroundColor = palette.string
        case .number: piece.foregroundColor = palette.number
        case .comment: piece.foregroundColor = palette.comment
        case .operator: piece.foregroundColor = palette.operator
        case .added:
            piece.foregroundColor = palette.success
            piece.backgroundColor = palette.success.opacity(0.10)
        case .removed:
            piece.foregroundColor = palette.danger
            piece.backgroundColor = palette.danger.opacity(0.10)
        case .hunk: piece.foregroundColor = palette.info
        }
        result.append(piece)
    }
    return result
}
