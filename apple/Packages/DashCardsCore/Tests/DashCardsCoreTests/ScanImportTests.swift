import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import DashCardsCore

/// A class's stack printed to a vector PDF (as the app prints it), then imported the way a
/// copier's scan comes in: every page rendered to pixels and read.
final class ScanImportTests: XCTestCase {
    let test = TestLayoutTests.sampleTest()

    func tempURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ScanImportTests-\(UUID().uuidString)-\(name)")
    }

    /// Writes copies back to back, with an optional blank page after each (double-sided padding).
    func writePDF(copies: [(card: Int, layout: TestLayout)], period: Int, testNumber: Int, padBlank: Bool, marks: Bool = true) throws -> URL {
        _ = TestLayoutTests.registerFonts
        let url = tempURL("stack.pdf")
        var box = CGRect(origin: .zero, size: TestLayout.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for copy in copies {
            for page in copy.layout.pages {
                ctx.beginPDFPage(nil)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: TestLayout.pageSize.height)
                ctx.scaleBy(x: 1, y: -1)
                try TestPageArt.draw(page: page, of: copy.layout, testNumber: testNumber, card: copy.card, period: period,
                                     studentName: "Student \(copy.card)", className: "3rd Period", in: ctx)
                if marks {
                    // Fill one bubble of each bubbled item: option (card + item) mod options.
                    for (i, region) in page.regions.enumerated() where region.kind.isBubbled {
                        let b = region.bubbles[(copy.card + i) % region.bubbles.count]
                        ctx.setFillColor(gray: 0.1, alpha: 1)
                        ctx.fillEllipse(in: b.rect.insetBy(dx: b.radius * 0.15, dy: b.radius * 0.15))
                    }
                }
                ctx.restoreGState()
                ctx.endPDFPage()
            }
            if padBlank && copy.layout.pageCount % 2 == 1 {
                ctx.beginPDFPage(nil)
                TestPageArt.drawBlankPage(in: ctx)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return url
    }

    func testReadsEveryPageOfAPrintedStackAt200DPI() throws {
        let standard = TestLayout(test: test)
        let large = TestLayout(test: test, style: StudentPrintStyle(largePrint: true))
        let copies = [(card: 3, layout: standard), (card: 17, layout: large), (card: 22, layout: standard)]
        let url = try writePDF(copies: copies, period: 3, testNumber: 4, padBlank: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let byCard = Dictionary(uniqueKeysWithValues: copies.map { ($0.card, $0.layout) })

        let count = ScannedPages.pageCount(of: url)
        let expectedPages = copies.reduce(0) { $0 + $1.layout.pageCount + ($1.layout.pageCount % 2) }
        XCTAssertEqual(count, expectedPages)

        var seen = [TestPageID]()
        var blanks = 0
        var times = [Double]()
        for i in 0..<count {
            let start = Date()
            let image = try XCTUnwrap(ScannedPages.image(of: url, page: i, dpi: 200))
            XCTAssertEqual(image.width, 1700)
            XCTAssertEqual(image.height, 2200)
            let result = PaperPageReader.read(image, layout: { id in id.testNumber == 4 && id.period == 3 ? byCard[id.card] : nil }, withImages: true)
            times.append(Date().timeIntervalSince(start))
            switch result {
            case .success(let r):
                seen.append(r.id)
                let layout = byCard[r.card]!
                let page = layout.page(r.page)!
                for (k, region) in page.regions.enumerated() where region.kind.isBubbled {
                    XCTAssertEqual(r.choices[region.itemId]?.choice, (r.card + k) % region.bubbles.count, "card \(r.card) page \(r.page) item \(k)")
                }
                XCTAssertEqual(r.images.count, page.regions.filter { !$0.kind.isBubbled && $0.answerRect != nil }.count)
            case .failure(.noCodes):
                blanks += 1
            case .failure(let f):
                XCTFail("PDF page \(i + 1): \(f)")
            }
        }
        let expected = copies.flatMap { c in (1...c.layout.pageCount).map { TestPageID(testNumber: 4, card: c.card, period: 3, page: $0) } }
        XCTAssertEqual(seen, expected)
        XCTAssertEqual(blanks, copies.filter { $0.layout.pageCount % 2 == 1 }.count)
        let ms = times.map { Int($0 * 1000) }
        print("ScanImport: \(count) pages at 200 dpi, render + read (with images) ms per page: \(ms), mean \(ms.reduce(0, +) / max(1, ms.count))")
    }

    func testReadsImageFilesAndTurnsThemUpright() throws {
        let layout = TestLayout(test: test)
        let page = try XCTUnwrap(TestPageArt.render(page: layout.page(1)!, of: layout, testNumber: 2, card: 9, period: 1,
                                                    studentName: "Ada", scale: 2.5))
        // Saved sideways with an orientation tag, as a phone does.
        let url = tempURL("photo.jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        let turned = try XCTUnwrap(rotate(page))
        CGImageDestinationAddImage(dest, turned, [kCGImagePropertyOrientation: 6] as CFDictionary) // display rotated 90° clockwise
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        XCTAssertEqual(ScannedPages.pageCount(of: url), 1)
        let image = try XCTUnwrap(ScannedPages.image(of: url, page: 0))
        XCTAssertGreaterThan(image.height, image.width, "turned upright")
        let r = try PaperPageReader.read(image, layout: { _ in layout }, withImages: false).get()
        XCTAssertEqual(r.id, TestPageID(testNumber: 2, card: 9, period: 1, page: 1))
    }

    /// What a copier's scanner makes: each page a JPEG picture inside the PDF, a little crooked and shifted.
    func testReadsAScannedPicturePDF() throws {
        _ = TestLayoutTests.registerFonts
        let layout = TestLayout(test: test)
        let url = tempURL("copier.pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(origin: .zero, size: TestLayout.pageSize)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for (i, page) in layout.pages.enumerated() {
            let bitmap = try XCTUnwrap(TestPageArt.render(page: page, of: layout, testNumber: 1, card: 5, period: 2, studentName: "Grace", scale: 200 / 72))
            // Through JPEG, as scanners save it.
            let data = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, bitmap, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            let jpeg = try XCTUnwrap(CGImageSourceCreateWithData(data, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            ctx.beginPDFPage(nil)
            ctx.setFillColor(gray: 0.97, alpha: 1)
            ctx.fill(box)
            ctx.translateBy(x: box.midX + CGFloat(i * 4), y: box.midY - 6)
            ctx.rotate(by: (i % 2 == 0 ? 1.5 : -2) * .pi / 180)
            ctx.scaleBy(x: 0.97, y: 0.97)
            ctx.draw(jpeg, in: CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        for i in 0..<layout.pageCount {
            let image = try XCTUnwrap(ScannedPages.image(of: url, page: i))
            let r = try PaperPageReader.read(image, layout: { _ in layout }, withImages: true).get()
            XCTAssertEqual(r.id, TestPageID(testNumber: 1, card: 5, period: 2, page: i + 1))
        }
    }

    func testUnreadableFiles() {
        let url = tempURL("nothing.pdf")
        XCTAssertEqual(ScannedPages.pageCount(of: url), 0)
        XCTAssertNil(ScannedPages.image(of: url, page: 0))
    }

    /// Rotates an image 90° counter-clockwise (so orientation 6 shows it upright).
    func rotate(_ img: CGImage) -> CGImage? {
        let ctx = CGContext(data: nil, width: img.height, height: img.width, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        ctx?.translateBy(x: 0, y: CGFloat(img.width))
        ctx?.rotate(by: -.pi / 2)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx?.makeImage()
    }

    func testMissingPages() throws {
        var lib = Library()
        let (course, cls) = lib.addCourse(name: "Latin II", firstClassName: "3rd Period", pastedNames: "Ada Lovelace\nWill Grannis\nGrace Hopper")
        var t = PaperTest(courseId: course.id, name: "Chapter 4 Test")
        t.items = test.items
        lib.save(t)
        let roster = lib.roster(cls.id)
        XCTAssertEqual(roster.count, 3)
        for p in 1...4 { lib.recordScan(test: t, enrollmentId: roster[0].id, classId: cls.id, page: p, choices: [:], images: [:]) }
        for p in [1, 2] { lib.recordScan(test: t, enrollmentId: roster[1].id, classId: cls.id, page: p, choices: [:], images: [:]) }
        let progress = lib.scanProgress(test: t.id, classId: cls.id) { $0.id == roster[1].id ? 5 : 4 }
        XCTAssertEqual(progress.complete.map(\.id), [roster[0].id])
        XCTAssertEqual(progress.partial.map(\.id), [roster[1].id])
        XCTAssertEqual(progress.partial.first?.missing, [3, 4, 5])
        XCTAssertEqual(progress.notHandedIn.map(\.id), [roster[2].id])
        XCTAssertEqual(progress.missingPages, 3 + 4)
        XCTAssertEqual(describePages([4]), "page 4")
        XCTAssertEqual(describePages([2, 4]), "pages 2 and 4")
        XCTAssertEqual(describePages([3, 4, 5]), "pages 3, 4 and 5")
    }
}
