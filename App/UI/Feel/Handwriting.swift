// Text that writes itself: the outlines of its glyphs, built once with CoreText, stroked from
// the first letter to the last as `progress` goes from 0 to 1. It is drawn over a centred
// `Text` of the same font, which it traces line for line, so the real text can fade in
// beneath it and take over.
import CoreText
import SwiftUI
import UIKit

/// The outline of `text`, traced up to `progress` (0 to 1) in reading order, in the current
/// foreground style. Fills the frame it is given and lays the text out as a centred `Text`
/// with `font` and `lineSpacing` would in that frame; meant as the overlay of that `Text`.
struct HandwrittenText: View {
    let text: String
    let font: UIFont
    var lineSpacing: CGFloat = 0
    var progress: CGFloat
    var lineWidth: CGFloat = 1

    init(_ text: String, font: UIFont, lineSpacing: CGFloat = 0, progress: CGFloat, lineWidth: CGFloat = 1) {
        self.text = text
        self.font = font
        self.lineSpacing = lineSpacing
        self.progress = progress
        self.lineWidth = lineWidth
    }

    var body: some View {
        GlyphOutline(text: text, font: font, lineSpacing: lineSpacing)
            .trim(from: 0, to: progress)
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
    }
}

extension UIFont {
    /// The UIKit face of `Dusk.serifItalic(size)`: New York italic.
    static func serifItalic(_ size: CGFloat) -> UIFont {
        let system = UIFont.systemFont(ofSize: size).fontDescriptor
        let serif = system.withDesign(.serif) ?? system
        let italic = serif.withSymbolicTraits(.traitItalic) ?? serif
        return UIFont(descriptor: italic, size: size)
    }
}

/// The glyph outlines of a text laid out in a frame, as one path.
private struct GlyphOutline: Shape {
    let text: String
    let font: UIFont
    let lineSpacing: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(GlyphPaths.path(text, font: font, lineSpacing: lineSpacing, width: rect.width))
    }
}

/// Builds the outlines and keeps the last few, so an animation does not lay the text out
/// again on every frame.
private enum GlyphPaths {
    /// NSCache locks itself, so sharing it across threads is safe.
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGPath> = {
        let cache = NSCache<NSString, CGPath>()
        cache.countLimit = 8
        return cache
    }()

    static func path(_ text: String, font: UIFont, lineSpacing: CGFloat, width: CGFloat) -> CGPath {
        let key = "\(font.fontName) \(font.pointSize) \(lineSpacing) \(width)\n\(text)" as NSString
        if let path = cache.object(forKey: key) { return path }
        let path = layOut(text, font: font, lineSpacing: lineSpacing, width: width)
        cache.setObject(path, forKey: key)
        return path
    }

    /// Lines broken as `Text` breaks them, each centred in `width`, glyph by glyph in
    /// reading order, with y growing down from the top of the first line.
    private static func layOut(_ text: String, font: UIFont, lineSpacing: CGFloat, width: CGFloat) -> CGPath {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let path = CGMutablePath()
        // A hair of slack: `width` is the widest line `Text` measured, which must not wrap.
        let limit = Double(width) + 1
        var start = 0
        var baseline = font.ascender
        while start < attributed.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, limit)
            guard count > 0 else { break }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let used = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            let x = (width - CGFloat(used)) / 2
            append(line, to: path, at: CGPoint(x: x, y: baseline), fallback: font)
            start += count
            baseline += font.lineHeight + lineSpacing
        }
        return path
    }

    private static func append(_ line: CTLine, to path: CGMutablePath, at origin: CGPoint, fallback: UIFont) {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let font = runFont(run) ?? fallback as CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                guard let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                // Glyphs are drawn y-up from the baseline; the view's y grows down.
                let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                              tx: origin.x + position.x, ty: origin.y - position.y)
                path.addPath(outline, transform: place)
            }
        }
    }

    /// The font CoreText chose for a run: the text's own, or a fallback for a missing glyph.
    private static func runFont(_ run: CTRun) -> CTFont? {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let value = attributes[kCTFontAttributeName],
              CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { return nil }
        return (value as! CTFont)
    }
}
