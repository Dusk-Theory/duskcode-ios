// Pictures as a model receives them: at most 1568 px on the long side, at most 4 MiB, JPEG
// at 0.85, without metadata (MASVS-PRIVACY: EXIF, GPS, maker notes and XMP never leave the
// device). The header is read before any pixel is decoded, so a small file that claims a huge
// canvas is refused without allocating it (decompression bomb, CWE-409).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns picked image data into the JPEG that is stored and sent.
public enum ImagePreparer {
    /// Long side of the result, the largest size vision models take without scaling.
    public static let maxEdge = 1568
    /// Largest result.
    public static let maxBytes = 4 * 1024 * 1024
    /// Largest input file.
    public static let maxInputBytes = 50 * 1024 * 1024
    /// Largest canvas the header may state: about a 48 MP camera, with room for panoramas.
    public static let maxPixels = 60_000_000
    /// Longest side the header may state.
    public static let maxSide = 20_000
    public static let quality = 0.85

    public struct Prepared: Sendable, Equatable {
        public var jpeg: Data
        public var width: Int
        public var height: Int
    }

    /// `dusk.image_too_large` for a file or canvas past the limits, `dusk.unreadable_image`
    /// for data ImageIO cannot read as a picture.
    public static func prepare(_ data: Data) throws -> Prepared {
        guard data.count <= maxInputBytes else { throw DuskError.imageTooLarge }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image)
        else { throw DuskError.unreadableImage }
        let (width, height) = try canvas(source)
        var edge = min(maxEdge, max(width, height))
        var quality = quality
        // Each pass is smaller than the last; a 1568 px JPEG at 0.85 is well under 4 MiB in
        // practice, so this loop ends after one or two passes.
        for _ in 0..<6 {
            let image = try flattened(try thumbnail(source, edge: edge))
            let jpeg = try encode(image, quality: quality)
            if jpeg.count <= maxBytes { return Prepared(jpeg: jpeg, width: image.width, height: image.height) }
            quality = max(0.5, quality - 0.15)
            edge = edge * 3 / 4
        }
        throw DuskError.imageTooLarge
    }

    /// Rough tokens of a picture `width`×`height` (one token per 750 pixels, as Anthropic
    /// documents; OpenAI's tiles cost less, so this errs high).
    public static func tokens(width: Int, height: Int) -> Int {
        max(1, (width * height + 749) / 750)
    }

    /// The pixel size the header states, checked against the limits before decoding.
    static func canvas(_ source: CGImageSource) throws -> (width: Int, height: Int) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw DuskError.unreadableImage }
        guard allows(width: width, height: height) else { throw DuskError.imageTooLarge }
        return (width, height)
    }

    /// A canvas this size may be decoded. ImageIO itself states no size for some huge
    /// canvases; those fail as unreadable, also before any pixel is decoded.
    static func allows(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maxSide && height <= maxSide && width * height <= maxPixels
    }

    /// Decoded at `edge` px on the long side (ImageIO subsamples while decoding), turned
    /// upright by its orientation tag.
    private static func thumbnail(_ source: CGImageSource, edge: Int) throws -> CGImage {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw DuskError.unreadableImage }
        return image
    }

    /// Redrawn into a fresh opaque sRGB bitmap: transparency over white, and nothing of the
    /// source but its pixels.
    private static func flattened(_ image: CGImage) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw DuskError.unreadableImage }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let flat = context.makeImage() else { throw DuskError.unreadableImage }
        return flat
    }

    /// JPEG with no properties but the quality: no EXIF, GPS, TIFF or XMP block is copied.
    private static func encode(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DuskError.unreadableImage
        }
        let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw DuskError.unreadableImage }
        return data as Data
    }
}
