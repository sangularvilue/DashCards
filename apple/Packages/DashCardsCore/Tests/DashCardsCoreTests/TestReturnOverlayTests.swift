import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DashCardsCore

final class TestReturnOverlayTests: XCTestCase {
    /// The mark sheet sample, with a transcript and the teacher's notes on the short answer.
    static func sample() -> (PaperTest, TestSubmission) {
        var (test, s) = TestMarkSheetTests.sample()
        test.items[3].acceptedAnswers = ["Paris"]
        test.items[4].modelAnswer = "Alliances, militarism, imperialism, nationalism (MAIN); the assassination of Franz Ferdinand as the spark."
        let t = "The alliances between the big powers, and nationalism in the Balkans."
        var r = s.responses[test.items[4].id]!
        r.transcript = t
        let ns = t as NSString
        r.notes = [
            AnswerNote(kind: .comment, location: ns.range(of: "alliances").location, length: 9, text: "Yes: name them (Triple Entente, Triple Alliance)."),
            AnswerNote(kind: .correction, location: ns.range(of: "big powers").location, length: 10, text: "great powers"),
        ]
        s.responses[test.items[4].id] = r
        return (test, s)
    }

    func testStackMatchesThePrintedOrderAndPadding() throws {
        let (test, s) = Self.sample()
        let layout = TestLayout(test: test, settings: .standard, style: .standard)
        let copies = [TestReturnOverlay(test: test, layout: layout, submission: s), TestReturnOverlay(test: test, layout: layout, submission: nil)]
        let n = layout.pageCount
        XCTAssertEqual(TestReturnOverlay.pageCount(copies, doubleSided: false), 2 * n)
        XCTAssertEqual(TestReturnOverlay.pageCount(copies, doubleSided: true), 2 * (n + n % 2))
        // One copy is never padded (TestPDF.make doesn't either).
        XCTAssertEqual(TestReturnOverlay.pageCount([copies[0]], doubleSided: true), n)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try TestReturnOverlay.write(copies, doubleSided: true, title: "t", to: url)
        XCTAssertEqual(CGPDFDocument(url as CFURL)?.numberOfPages, TestReturnOverlay.pageCount(copies, doubleSided: true))
        try TestReturnOverlay.write(copies, doubleSided: true, firstPageOnly: true, title: "t", to: url)
        XCTAssertEqual(CGPDFDocument(url as CFURL)?.numberOfPages, 1)
    }

    /// Marks stay off the questions and out of the corner codes: everything drawn is in the side margins
    /// (or ringing a bubble, or the score above the questions).
    func testMarksStayInTheMargins() throws {
        _ = TestLayoutTests.registerFonts
        let (test, s) = Self.sample()
        let layout = TestLayout(test: test, settings: .standard, style: .standard)
        let overlay = TestReturnOverlay(test: test, layout: layout, submission: s, gradeLine: "B+")
        for i in 0..<overlay.pageCount {
            let img = try XCTUnwrap(Self.render(overlay, page: i, scale: 1, background: false))
            let data = try XCTUnwrap(img.dataProvider?.data as Data?)
            let bpr = img.bytesPerRow
            let bubbles = layout.pages[i].regions.flatMap(\.bubbles).map { $0.rect.insetBy(dx: -$0.radius, dy: -$0.radius) }
            let code = TestLayout.Corner.allCases.map { TestLayout.codeRect($0).insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone) }
            var inside = 0
            for y in 0..<img.height {
                for x in 0..<img.width where data[y * bpr + x * 4 + 3] > 0 {
                    let p = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                    XCTAssertFalse(code.contains { $0.contains(p) }, "mark on a corner code at \(p), page \(i + 1)")
                    let inQuestions = TestLayout.contentRect.insetBy(dx: 2, dy: 0).contains(p)
                    if inQuestions && !bubbles.contains(where: { $0.contains(p) }) { inside += 1 }
                }
            }
            XCTAssertEqual(inside, 0, "page \(i + 1): marks over the questions")
        }
    }

    func testNothingForAStudentWithoutAScan() throws {
        let (test, _) = Self.sample()
        let overlay = TestReturnOverlay(test: test, layout: TestLayout(test: test, settings: .standard, style: .standard), submission: nil)
        let img = try XCTUnwrap(Self.render(overlay, page: 0, scale: 1, background: false))
        let data = try XCTUnwrap(img.dataProvider?.data as Data?)
        XCTAssertFalse(stride(from: 3, to: data.count, by: 4).contains { data[$0] > 0 })
    }

    // MARK: Samples

    /// The overlay alone (transparent) or over the printed copy, as a bitmap.
    static func render(_ o: TestReturnOverlay, page i: Int, scale px: CGFloat, background: Bool) -> CGImage? {
        let w = Int(TestLayout.pageSize.width * px), h = Int(TestLayout.pageSize.height * px)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: px, y: -px)
        if background {
            try? TestPageArt.draw(page: o.layout.pages[i], of: o.layout, testNumber: 3, card: 7, period: 2, studentName: "Ada Lovelace",
                                  className: "Latin II · 3rd Period", in: ctx)
        }
        o.draw(page: i, in: ctx)
        return ctx.makeImage()
    }

    static func png(_ img: CGImage, _ url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Writes sample pages when RESULTS_OUT names a folder: the overlay over a printed copy, and the marked
    /// paper with the key and the teacher's notes.
    func testWriteSamples() throws {
        guard let out = ProcessInfo.processInfo.environment["RESULTS_OUT"] else { throw XCTSkip("Set RESULTS_OUT to write samples") }
        _ = TestLayoutTests.registerFonts
        let dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (test, s) = Self.sample()
        let layout = TestLayout(test: test, settings: .standard, style: .standard)
        let overlay = TestReturnOverlay(test: test, layout: layout, submission: s, gradeLine: "B+")
        for i in 0..<overlay.pageCount {
            if let img = Self.render(overlay, page: i, scale: 2, background: true) { Self.png(img, dir.appendingPathComponent("overlay-on-copy-\(i + 1).png")) }
            if let img = Self.render(overlay, page: i, scale: 2, background: false) { Self.png(img, dir.appendingPathComponent("overlay-only-\(i + 1).png")) }
        }
        var sheet = TestMarkSheet(test: test, layout: layout, submission: s, studentName: "Ada Lovelace", className: "Latin II · 3rd Period")
        sheet.includeKey = true
        sheet.gradeLine = "Curved to 88% · B+"
        let image: TestMarkSheet.AnswerImage = { id, _, _ in
            guard let box = layout.pages.flatMap(\.regions).first(where: { $0.itemId == id })?.answerRect else { return nil }
            let text = id == test.items[4].id ? "The alliances between the big powers, and nationalism in the Balkans." : id == test.items[3].id ? "Paris" : TestMarkSheetTests.essayText
            return TestMarkSheetTests.handwriting(text, width: box.width, height: box.height)
        }
        for i in 0..<sheet.pageCount {
            if let img = try sheet.render(page: i, scale: 2, image: image) { Self.png(img, dir.appendingPathComponent("graded-\(i + 1).png")) }
        }
    }
}
