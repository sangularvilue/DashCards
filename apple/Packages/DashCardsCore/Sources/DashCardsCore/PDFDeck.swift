// Slides from a PDF (any app's "Export as PDF": PowerPoint, Keynote, Google
// Slides). The PDF is kept as it is, so slides stay vector and are drawn at
// whatever resolution the projector, thumbnail or presenter view needs.

import Foundation
import CoreGraphics
import PDFKit

public struct PDFDeck: @unchecked Sendable {
    public let document: CGPDFDocument
    public let data: Data

    public init(data: Data) throws {
        self.data = data
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider), doc.numberOfPages > 0 else {
            throw DeckError.notAPresentation
        }
        if doc.isEncrypted && !doc.isUnlocked { throw ZipError.unsupported("a password") }
        document = doc
    }

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public var pageCount: Int { document.numberOfPages }

    /// The page's visible size in points, after its rotation.
    public func pageSize(_ index: Int) -> CGSize {
        guard let page = document.page(at: index + 1) else { return CGSize(width: 16, height: 9) }
        let box = page.getBoxRect(.cropBox)
        let r = ((page.rotationAngle % 360) + 360) % 360
        return r == 90 || r == 270 ? CGSize(width: box.height, height: box.width) : box.size
    }

    public func aspect(_ index: Int = 0) -> Double {
        let s = pageSize(index)
        return s.height > 0 ? Double(s.width / s.height) : 16 / 9
    }

    /// The pixel size that fits a page inside `bounds` pixels without cropping or stretching.
    public func fittedSize(_ index: Int, in bounds: CGSize) -> CGSize {
        let s = pageSize(index)
        guard s.width > 0, s.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let k = min(bounds.width / s.width, bounds.height / s.height)
        return CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }

    /// Draws a page to fit `bounds` pixels (aspect kept), on white, at full quality.
    public func render(_ index: Int, fitting bounds: CGSize) -> CGImage? {
        guard let page = document.page(at: index + 1) else { return nil }
        let size = fittedSize(index, in: bounds)
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0, w <= 16_384, h <= 16_384,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(false)
        // getDrawingTransform only scales down, so scale the page up to the target ourselves.
        let pageSize = pageSize(index)
        let k = CGFloat(w) / pageSize.width
        ctx.scaleBy(x: k, y: k)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: pageSize), rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// Each page's first line of text (a stand-in for its title), from the PDF's own text.
    public func titles() -> [String?] {
        guard let doc = PDFDocument(data: data) else { return Array(repeating: nil, count: pageCount) }
        return (0..<pageCount).map { i in
            guard let text = doc.page(at: i)?.string else { return nil }
            return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }.map { String($0.prefix(120)) }
        }
    }

    /// Each page's text (for a slide with no picture yet, and for search).
    public func texts() -> [String?] {
        guard let doc = PDFDocument(data: data) else { return Array(repeating: nil, count: pageCount) }
        return (0..<pageCount).map { i in
            let t = doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            return t?.isEmpty == false ? t : nil
        }
    }
}
