// Untrusted image bytes: sniffed, measured from the header before decoding, downsampled;
// cached so a loaded image shows offline; stored as cards in a session folder.
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DuskCore

/// A real PNG of `width`×`height`.
func pngImage(_ width: Int, _ height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

/// A PNG whose header claims `width`×`height` but carries one tiny compressed row: a
/// decompression bomb as far as any decoder that trusts the header is concerned.
func bombPNG(_ width: UInt32, _ height: UInt32) -> Data {
    func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let typed = Array(type.utf8) + body
        return be(UInt32(body.count)) + typed + be(crc32(typed))
    }
    func be(_ value: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
    let header = be(width) + be(height) + [8, 0, 0, 0, 0]
    // A stored zlib stream of a few zero bytes.
    let idat: [UInt8] = [0x78, 0x01, 0x01, 0x04, 0x00, 0xFB, 0xFF, 0, 0, 0, 0, 0x00, 0x00, 0x00, 0x01]
    return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + chunk("IHDR", header) + chunk("IDAT", idat) + chunk("IEND", []))
}

private func crc32(_ bytes: [UInt8]) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
    }
    return ~crc
}

@Test func onlyAllowlistedFormatsAreSniffed() {
    #expect(ImageKind.sniff(pngImage(2, 2)) == .png)
    #expect(ImageKind.sniff(Data([0xFF, 0xD8, 0xFF, 0xE0])) == .jpeg)
    #expect(ImageKind.sniff(Data("GIF89a......".utf8)) == .gif)
    #expect(ImageKind.sniff(Data("RIFF\0\0\0\0WEBP".utf8)) == .webp)
    #expect(ImageKind.sniff(Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)) == nil)
    #expect(ImageKind.sniff(Data("%PDF-1.7".utf8)) == nil)
}

@Test func aDecompressionBombIsRefusedFromItsHeader() {
    #expect(throws: ImageError.tooLarge(width: 50_000, height: 50_000)) { try ImageDecoder.decode(bombPNG(50_000, 50_000), edge: 512) }
    #expect(throws: ImageError.tooLarge(width: 6000, height: 6000)) { try ImageDecoder.header(bombPNG(6000, 6000)) }
}

@Test func imagesAreDownsampled() throws {
    let image = try ImageDecoder.decode(pngImage(1200, 600), edge: 300)
    #expect(image.kind == .png && image.width == 1200 && image.height == 600 && !image.previewIsPNG)
    let preview = CGImageSourceCreateWithData(image.preview as CFData, nil)!
    let size = CGImageSourceCopyPropertiesAtIndex(preview, 0, nil) as! [CFString: Any]
    #expect(size[kCGImagePropertyPixelWidth] as? Int == 300)
}

@Test func svgServedAsPNGIsRefused() async throws {
    let svg = "<svg xmlns='http://www.w3.org/2000/svg'><script>alert(1)</script></svg>"
    let server = try await FixtureServer { _, _ in FixtureReply(mime: "image/png", chunks: [svg]) }
    defer { server.stop() }
    let loader = ImageLoader(client: WebClient(resolver: StubResolver(answers: [:])), cache: ImageCache(directory: nil),
                             policy: .fixture(.images, port: server.port))
    await #expect(throws: ImageError.unsupported) {
        try await loader.load(URL(string: "http://127.0.0.1:\(server.port)/logo.png")!)
    }
}

@Test func aLoadedImageWorksOffline() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "dusk-images-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let png = pngImage(64, 32)
    let server = try await FixtureServer { _, _ in FixtureReply(mime: "image/png", chunks: [], bytes: png) }
    let url = URL(string: "http://127.0.0.1:\(server.port)/p.png")!
    let loader = ImageLoader(client: WebClient(resolver: StubResolver(answers: [:])), cache: ImageCache(directory: folder),
                             policy: .fixture(.images, port: server.port))
    let loaded = try await loader.load(url)
    #expect(loaded.width == 64 && loaded.original == png)
    server.stop()
    // A new cache over the same folder, with the server gone.
    let offline = ImageLoader(client: WebClient(resolver: StubResolver(answers: [:])), cache: ImageCache(directory: folder))
    let again = await offline.cached(url)
    #expect(again?.width == 64 && again?.original == png)
}

@Test func memoryCacheIsCapped() async throws {
    let image = try ImageDecoder.decode(pngImage(40, 40), edge: 40)
    let cache = ImageCache(directory: nil, memoryLimit: image.preview.count * 2)
    for index in 0..<5 { await cache.store(image, for: URL(string: "https://e.example/\(index)")!) }
    #expect(await cache.image(for: URL(string: "https://e.example/0")!) == nil)
    #expect(await cache.image(for: URL(string: "https://e.example/4")!) != nil)
}

@Test func cardsAreStoredWithAThumbnailAndReadBack() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "dusk-chat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ImageStore(sessionFolder: folder)
    let image = try ImageDecoder.decode(pngImage(1600, 800), edge: 512)
    let card = try store.save(image, title: "Sky", caption: "CC0", host: "upload.wikimedia.org")
    #expect(store.card(card.id) == card)
    #expect(try store.data(card.file) == image.original)
    let thumbnail = try ImageDecoder.header(try store.data(card.thumbnail))
    #expect(thumbnail.width == 512 && thumbnail.height == 256)
    #expect(store.card("../../etc") == nil)
    #expect(throws: ImageError.invalid) { try store.data("images/../secret") }
    #expect(throws: ImageError.invalid) { try store.data("other/\(card.id).png") }
}

@Test func aLinkedImagesFolderIsNotWrittenThrough() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "dusk-chat-\(UUID().uuidString)")
    let elsewhere = FileManager.default.temporaryDirectory.appending(path: "dusk-else-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: elsewhere)
    }
    try FileManager.default.createSymbolicLink(at: folder.appending(path: "images"), withDestinationURL: elsewhere)
    let image = try ImageDecoder.decode(pngImage(8, 8), edge: 8)
    #expect(throws: DuskError.chatFolder) { try ImageStore(sessionFolder: folder).save(image, title: nil, caption: nil, host: nil) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
}
