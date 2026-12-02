// Pictures on questions: a diagram on a quiz question, a map on a test item.
//
// The picture itself is a file in the media folder (Application Support/DashCards/Media),
// named by the SHA-256 of its bytes ("<64 hex>.jpg" or ".png"), so the same picture added
// twice is stored once and a name always means the same bytes on every device. Questions
// refer to it by name, with its size (paper tests lay out from the size, so a page reads
// the same on a device that doesn't have the file) and optional alt text.
//
// Pictures come in through `MediaImport.prepare`: turned upright, scaled down to at most
// 2400 px on the long side, and re-encoded without metadata (no EXIF, no GPS). Line art
// and diagrams stay PNG; photos become JPEG.

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture on a question or test item.
public struct QuestionImage: Codable, Hashable, Sendable {
    /// The file in the media folder: "<sha256>.jpg" or "<sha256>.png".
    public var name: String
    /// Pixel size of the stored file.
    public var width: Int
    public var height: Int
    /// What the picture shows, for VoiceOver (optional).
    public var alt: String?

    public init(name: String, width: Int, height: Int, alt: String? = nil) {
        self.name = name
        self.width = width
        self.height = height
        self.alt = alt
    }

    /// Width over height (1 if the size is unknown).
    public var aspect: CGFloat { width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : 1 }

    /// Alt text, trimmed; nil if there is none.
    public var altText: String? {
        let t = alt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }
}

public enum MediaName {
    /// "<64 lowercase hex>.jpg" or ".png": nothing else is ever read or written as media.
    public static func isValid(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1] == "jpg" || parts[1] == "png", parts[0].count == 64 else { return false }
        return parts[0].unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// The name for these bytes.
    public static func name(for data: Data, png: Bool) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + (png ? ".png" : ".jpg")
    }

    /// Do these bytes belong under this name? (Files arriving from another device or a shared file are checked.)
    public static func matches(_ data: Data, name: String) -> Bool {
        isValid(name) && Self.name(for: data, png: name.hasSuffix(".png")) == name
    }
}

// MARK: - Bringing pictures in

public enum MediaImport {
    /// Longest side kept, in pixels: sharp on a 4K projector and on paper at 300 dpi across most of a page.
    public static let maxLongSide = 2400

    /// A picture ready to store.
    public struct Prepared: Sendable {
        public var data: Data
        public var name: String
        public var width: Int
        public var height: Int
        public var isPNG: Bool
        public var image: QuestionImage { QuestionImage(name: name, width: width, height: height) }
    }

    /// Image file bytes (PNG, JPEG, HEIC, GIF, TIFF…) or a PDF (its first page), ready to store. nil if it isn't a picture.
    public static func prepare(_ data: Data) -> Prepared? {
        if data.starts(with: Array("%PDF".utf8)) { return preparePDF(data) }
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let long = max(w, h)
        // The thumbnail call turns the picture upright (EXIF orientation) and scales it down in one go.
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: long > 0 ? min(long, maxLongSide) : maxLongSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return prepare(image)
    }

    /// A drawn or pasted picture, ready to store. `png`: keep it PNG (nil: decide from what it looks like).
    public static func prepare(_ image: CGImage, png: Bool? = nil) -> Prepared? {
        var w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let long = max(w, h)
        if long > maxLongSide {
            let k = CGFloat(maxLongSide) / CGFloat(long)
            w = max(1, Int((CGFloat(w) * k).rounded()))
            h = max(1, Int((CGFloat(h) * k).rounded()))
        }
        let lineArt = png ?? isLineArt(image)
        let hasAlpha = lineArt && ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        // Redrawn into plain sRGB: this drops every bit of metadata and flattens photos onto white.
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        if !hasAlpha {
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let flat = ctx.makeImage(), let data = encode(flat, png: lineArt) else { return nil }
        return Prepared(data: data, name: MediaName.name(for: data, png: lineArt), width: w, height: h, isPNG: lineArt)
    }

    /// The first page of a PDF, drawn on white at up to `maxLongSide` pixels, as PNG.
    static func preparePDF(_ data: Data) -> Prepared? {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let k = CGFloat(maxLongSide) / max(size.width, size.height)
        let w = Int((size.width * k).rounded()), h = Int((size.height * k).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(x: 0, y: 0, width: w, height: h), rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { return nil }
        return prepare(image)
    }

    /// Mostly a few flat colours (a diagram, a chart, a screenshot of text): PNG keeps its edges crisp.
    /// In a photo (or a painted gradient) no handful of colours covers much of the picture, and JPEG is far smaller.
    public static func isLineArt(_ image: CGImage) -> Bool {
        let n = 128
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let buf = ctx.data else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = buf.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var counts = [UInt32: Int]()
        for i in 0..<(n * n) {
            let r = UInt32(p[i * 4] >> 3), g = UInt32(p[i * 4 + 1] >> 3), b = UInt32(p[i * 4 + 2] >> 3), a = UInt32(p[i * 4 + 3] >> 5)
            counts[r << 13 | g << 8 | b << 3 | a, default: 0] += 1
        }
        let top = counts.values.sorted(by: >).prefix(12).reduce(0, +)
        return Double(top) / Double(n * n) >= 0.7
    }

    /// PNG, or JPEG at quality 0.9, with no metadata.
    static func encode(_ image: CGImage, png: Bool) -> Data? {
        let out = NSMutableData()
        let type = (png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        let props: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

// MARK: - The media folder

/// Where pictures live, named by their content. Thread-safe; decoded pictures are cached per size.
public final class MediaStore: @unchecked Sendable {
    /// The app's media folder (Application Support/DashCards/Media). Tests may point it elsewhere.
    nonisolated(unsafe) public static var shared = MediaStore(folder: {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("DashCards/Media", isDirectory: true)
    }())

    public let folder: URL
    private let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.totalCostLimit = 256 << 20
        return c
    }()

    /// The folder is made when the first picture is written.
    public init(folder: URL) {
        self.folder = folder
    }

    public func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    public func exists(_ name: String) -> Bool { MediaName.isValid(name) && FileManager.default.fileExists(atPath: url(name).path) }

    /// The bytes of a picture, if it's on this device.
    public func data(_ name: String) -> Data? {
        guard MediaName.isValid(name) else { return nil }
        return try? Data(contentsOf: url(name))
    }

    /// Stores a prepared picture (once: the same picture again is the same file) and returns the reference.
    @discardableResult
    public func save(_ p: MediaImport.Prepared) throws -> QuestionImage {
        try write(p.data, name: p.name)
        return p.image
    }

    /// Stores picture bytes under their name: from another device, a backup or a shared file.
    /// Refuses a name that isn't a media name or bytes that don't match it.
    public func write(_ data: Data, name: String) throws {
        guard MediaName.matches(data, name: name) else { throw CocoaError(.fileWriteInvalidFileName) }
        if exists(name) { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url(name), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url(name), options: .atomic)
        #endif
    }

    /// Pictures here, of those asked about.
    public func present(_ names: Set<String>) -> Set<String> { names.filter(exists) }

    /// A picture decoded to at most `maxPixels` on its long side (whole size if 0), cached.
    public func image(_ name: String, maxPixels: Int = 0) -> CGImage? {
        guard MediaName.isValid(name) else { return nil }
        // Sizes go up in steps, so a window being resized doesn't decode a new copy every frame.
        let step = maxPixels <= 0 ? 0 : min(MediaImport.maxLongSide, max(64, Int(pow(2, ceil(log2(Double(maxPixels)) * 2) / 2))))
        let key = "\(name)@\(step)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url(name) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let image: CGImage?
        if step == 0 {
            image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        } else {
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: step,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
        if let image { cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }
}

// MARK: - What the library refers to

extension Question {
    /// Pictures this question shows.
    public var mediaNames: [String] { image.map { [$0.name] } ?? [] }
}

extension Library {
    /// Every picture the library refers to (quizzes, presentations, tests and the questions kept in history).
    public var mediaNames: Set<String> {
        var names = Set<String>()
        for s in questionSets { for q in s.questions { if let i = q.image { names.insert(i.name) } } }
        for s in sessions { for a in s.asked { if let i = a.question.image { names.insert(i.name) } } }
        for l in lessons { for item in l.items { if let i = item.question?.image { names.insert(i.name) } } }
        for t in tests { for item in t.items { if let i = item.image { names.insert(i.name) } } }
        return names.filter(MediaName.isValid)
    }
}
