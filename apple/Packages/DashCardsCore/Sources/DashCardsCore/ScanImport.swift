// Scans that arrive as files (a stack run through a copier's scanner, photos
// of pages) and what's still missing once a stack has been scanned.
//
// ScannedPages turns PDFs and images into one picture per page for
// PaperPageReader; ScanProgress says which pages of a class's copies have
// been scanned and which haven't.

import CoreGraphics
import Foundation
import ImageIO

public enum ScannedPages {
    /// Pixels per inch for PDF pages. Codes and bubbles read reliably from 150 up; 200 keeps it quick.
    public static let defaultDPI: CGFloat = 200
    /// The longest side of a page picture, so a huge photo or poster-sized PDF page stays manageable.
    public static let maxPixels = 4200

    public static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// How many pages a file holds: a PDF's pages, an image's frames (usually 1; TIFF and HEIC can hold more).
    /// 0 if it can't be opened.
    public static func pageCount(of url: URL) -> Int {
        if isPDF(url) { return CGPDFDocument(url as CFURL)?.numberOfPages ?? 0 }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        return CGImageSourceGetCount(src)
    }

    /// Page `index` (0-based) of a file as a picture: PDF pages rendered on white at `dpi`,
    /// images turned upright by their orientation.
    public static func image(of url: URL, page index: Int, dpi: CGFloat = defaultDPI) -> CGImage? {
        if isPDF(url) {
            guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: index + 1) else { return nil }
            return render(page, dpi: dpi)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), index < CGImageSourceGetCount(src) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary)
    }

    /// A PDF page drawn on white at `dpi` (honouring the page's rotation and crop box).
    public static func render(_ page: CGPDFPage, dpi: CGFloat = defaultDPI) -> CGImage? {
        let box = page.getBoxRect(.cropBox)
        let turned = abs(page.rotationAngle) % 180 == 90
        let points = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard points.width > 1, points.height > 1 else { return nil }
        var k = dpi / 72
        k = min(k, CGFloat(maxPixels) / max(points.width, points.height))
        let w = Int((points.width * k).rounded()), h = Int((points.height * k).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: k, y: k)
        // The drawing transform maps the (rotated) crop box onto a rect of the same size in points;
        // it never scales up, so the scale to pixels is applied separately above.
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: points), rotate: 0, preserveAspectRatio: true))
        ctx.addRect(box)
        ctx.clip()
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// A small copy of a picture (for showing which page couldn't be read).
    public static func thumbnail(_ image: CGImage, maxSide: Int = 240) -> CGImage? {
        let k = min(1, CGFloat(maxSide) / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// Which pages of one class's copies of a test have been scanned.
public struct ScanProgress: Sendable {
    public struct Student: Sendable, Identifiable {
        public var enrollment: Enrollment
        public var pageCount: Int
        public var scanned: Set<Int>
        public var id: UUID { enrollment.id }
        /// Pages of their copy not scanned yet, in order.
        public var missing: [Int] { (1...max(1, pageCount)).filter { !scanned.contains($0) } }
        public var isComplete: Bool { missing.isEmpty }
        public var handedIn: Bool { !scanned.isEmpty }
    }

    public var testId: UUID
    public var classId: UUID
    /// Every student on the roster, in roster order.
    public var students: [Student]

    /// Everyone with every page scanned.
    public var complete: [Student] { students.filter(\.isComplete) }
    /// Some pages scanned, some not.
    public var partial: [Student] { students.filter { $0.handedIn && !$0.isComplete } }
    /// No pages at all.
    public var notHandedIn: [Student] { students.filter { !$0.handedIn } }
    /// Pages still to scan across the class.
    public var missingPages: Int { students.reduce(0) { $0 + $1.missing.count } }
}

extension Library {
    /// Which pages of each student's copy have been scanned. `pageCount` gives the length of a student's
    /// copy (it differs with large print and the like).
    public func scanProgress(test testId: UUID, classId: UUID, pageCount: (Enrollment) -> Int) -> ScanProgress {
        let subs = Dictionary(submissions(for: testId, in: classId).map { ($0.enrollmentId, $0) }, uniquingKeysWith: { a, _ in a })
        let students = roster(classId).map { e in
            ScanProgress.Student(enrollment: e, pageCount: pageCount(e), scanned: subs[e.id]?.pagesScanned ?? [])
        }
        return ScanProgress(testId: testId, classId: classId, students: students)
    }
}

/// Words for "Will Grannis — pages 2 and 4 not scanned".
public func describePages(_ pages: [Int]) -> String {
    switch pages.count {
    case 0: return ""
    case 1: return "page \(pages[0])"
    case 2: return "pages \(pages[0]) and \(pages[1])"
    default: return "pages " + pages.dropLast().map(String.init).joined(separator: ", ") + " and \(pages.last!)"
    }
}
