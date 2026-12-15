// Untrusted image bytes into a bounded picture. The type is sniffed from the bytes against
// an allowlist (a server's Content-Type is not believed: an SVG sent as image/png is
// refused), the size is read from the header before anything is decoded (a small file that
// claims a huge canvas is a decompression bomb), and only a downsampled copy is ever made.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The raster formats taken from the web. No SVG, PDF or anything with scripts or fonts.
public enum ImageKind: String, Sendable, Codable, CaseIterable {
    case png, jpeg, gif, webp

    public static let mediaTypes: Set<String> = Set(allCases.map(\.mediaType))

    public var mediaType: String { "image/\(rawValue)" }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    var typeIdentifier: String {
        switch self {
        case .png: UTType.png.identifier
        case .jpeg: UTType.jpeg.identifier
        case .gif: UTType.gif.identifier
        case .webp: UTType.webP.identifier
        }
    }

    /// The format the bytes start with; nil for anything outside the allowlist.
    public static func sniff(_ data: Data) -> ImageKind? {
        let head = [UInt8](data.prefix(12))
        func starts(_ bytes: [UInt8]) -> Bool { head.count >= bytes.count && Array(head.prefix(bytes.count)) == bytes }
        if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8)) { return .gif }
        if head.count == 12, starts(Array("RIFF".utf8)), Array(head[8..<12]) == Array("WEBP".utf8) { return .webp }
        return nil
    }
}

public enum ImageError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Not one of `ImageKind`, whatever the server called it.
    case unsupported
    /// The header claims more pixels than `ImageDecoder` decodes.
    case tooLarge(width: Int, height: Int)
    case invalid

    public var description: String {
        switch self {
        case .unsupported: "Only PNG, JPEG, GIF and WebP images are supported."
        case let .tooLarge(width, height): "The image is too large (\(width)×\(height))."
        case .invalid: "The image could not be read."
        }
    }
}

/// An image checked and downsampled: the original bytes and a smaller copy to draw.
public struct DecodedImage: Sendable, Equatable {
    public var kind: ImageKind
    /// Of the original.
    public var width: Int
    public var height: Int
    public var original: Data
    /// JPEG, or PNG when the image has transparency; at most the requested edge.
    public var preview: Data
    public var previewIsPNG: Bool
}

public enum ImageDecoder {
    public static let maxDimension = 12_000
    /// 24 MP: up to about 96 MB as RGBA if a decoder ever expands it all.
    public static let maxPixels = 24_000_000

    /// The format and size from the header alone; nothing is decoded. The size is read from
    /// the bytes first, then as ImageIO sees it, and both must be within the limits.
    public static func header(_ data: Data) throws -> (kind: ImageKind, width: Int, height: Int) {
        guard let kind = ImageKind.sniff(data) else { throw ImageError.unsupported }
        guard let (width, height) = kind.dimensions(data), width > 0, height > 0 else { throw ImageError.invalid }
        try check(width, height)
        guard let source = source(data, kind),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
                as? [CFString: Any],
              let seenWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let seenHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { throw ImageError.invalid }
        try check(seenWidth, seenHeight)
        return (kind, width, height)
    }

    private static func check(_ width: Int, _ height: Int) throws {
        guard width <= maxDimension, height <= maxDimension, width * height <= maxPixels else {
            throw ImageError.tooLarge(width: width, height: height)
        }
    }

    /// The checked image with a preview whose longer edge is at most `edge` pixels.
    public static func decode(_ data: Data, edge: Int) throws -> DecodedImage {
        let (kind, width, height) = try header(data)
        guard let source = source(data, kind) else { throw ImageError.invalid }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, min(edge, max(width, height))),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageError.invalid
        }
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let preview = encode(image, png: alpha) else { throw ImageError.invalid }
        return DecodedImage(kind: kind, width: width, height: height, original: data, preview: preview, previewIsPNG: alpha)
    }

    /// A source that reads the bytes as the sniffed format only.
    private static func source(_ data: Data, _ kind: ImageKind) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false, kCGImageSourceTypeIdentifierHint: kind.typeIdentifier] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetType(source) as String? == kind.typeIdentifier,
              CGImageSourceGetCount(source) >= 1 else { return nil }
        return source
    }

    private static func encode(_ image: CGImage, png: Bool) -> Data? {
        let output = NSMutableData()
        let type = (png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, png ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
