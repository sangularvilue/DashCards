import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DashCardsCore

final class TestMarkSheetTests: XCTestCase {
    /// The sample test with an essay rubric, and a graded copy: some right, some wrong, a blank, a bubble to check,
    /// written answers with points and comments.
    static func sample() -> (PaperTest, TestSubmission) {
        var test = TestLayoutTests.sampleTest()
        test.number = 3
        let essay = test.items.firstIndex { $0.kind == .essay }!
        test.items[essay] = TestItem(id: test.items[essay].id, kind: .essay, prompt: test.items[essay].prompt, answerLines: 14, rubric: [
            RubricCriterion(name: "Argument", maxPoints: 4, levels: ["Missing", "Weak", "Clear", "Strong", "Excellent"]),
            RubricCriterion(name: "Evidence", maxPoints: 4),
            RubricCriterion(name: "Writing", maxPoints: 2),
        ])
        var s = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
        s.pagesScanned = [1, 2, 3]
        let items = test.items
        func bubble(_ i: Int, _ c: Int?, review: Bool = false) {
            var r = ItemResponse(choice: c, needsReview: review)
            r.points = c != nil && c == items[i].correct ? items[i].points : 0
            s.responses[items[i].id] = r
        }
        bubble(0, 0)           // right
        bubble(1, 1)           // wrong
        bubble(2, 1)           // right (2 pts)
        bubble(5, nil)         // blank
        bubble(7, 1, review: true)
        var fill = ItemResponse(image: "fill.jpg", points: 1)
        fill.comment = "Yes."
        s.responses[items[3].id] = fill
        var short = ItemResponse(image: "short.jpg", points: 2)
        short.comment = "Good: the alliances. Militarism counts too; say how it made war more likely."
        s.responses[items[4].id] = short
        var e = ItemResponse(image: "essay.jpg")
        e.score(test.items[essay].rubric[0].id, 3, on: test.items[essay])
        e.score(test.items[essay].rubric[1].id, 2, on: test.items[essay])
        e.score(test.items[essay].rubric[2].id, 2, on: test.items[essay])
        e.comment = "A clear argument. Next time, bring in a second example, like Caesar crossing the Rubicon."
        s.responses[items[6].id] = e
        return (test, s)
    }

    /// Fake handwriting: lines of text in a hand-ish font, the size of an answer box.
    static func handwriting(_ text: String, width: CGFloat, height: CGFloat) -> CGImage? {
        let px: CGFloat = 3
        guard let ctx = CGContext(data: nil, width: Int(width * px), height: Int(height * px), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.99, green: 0.99, blue: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width * px, height: height * px))
        ctx.translateBy(x: 0, y: height * px)
        ctx.scaleBy(x: px, y: -px)
        let font = CTFontCreateWithName("Bradley Hand" as CFString, 15, nil)
        SheetText.draw(text, font: font, color: CGColor(srgbRed: 0.1, green: 0.15, blue: 0.45, alpha: 1), x: 14, y: 4, width: width - 28, ctx: ctx)
        return ctx.makeImage()
    }

    static let essayText = """
    The Republic became an empire because the old system could not cope with how big Rome had grown. Generals like Marius \
    and Sulla had armies that were loyal to them and not to the Senate, so whoever had the biggest army had the power. \
    When Julius Caesar won the civil war he made himself dictator for life, and after he was killed his adopted son \
    Octavian beat Mark Antony and became Augustus, the first emperor. People were tired of the civil wars and were happy \
    to have peace even if it meant giving up the Republic. The Senate still met but the emperor decided everything.
    """

    func makeSheet(style: StudentPrintStyle, settings: TestPrintSettings = .standard) -> (TestMarkSheet, TestMarkSheet.AnswerImage) {
        _ = TestLayoutTests.registerFonts
        let (test, s) = Self.sample()
        let layout = TestLayout(test: test, settings: settings, style: style)
        let sheet = TestMarkSheet(test: test, layout: layout, submission: s, studentName: "Ada Lovelace", className: "Latin II · 3rd Period")
        let texts: [UUID: String] = [test.items[3].id: "Paris", test.items[4].id: "The alliances between the big powers, and nationalism in the Balkans.",
                                     test.items[6].id: Self.essayText]
        let image: TestMarkSheet.AnswerImage = { itemId, part, count in
            guard let one = texts[itemId] else { return nil }
            let heights = sheet.partHeights(itemId)
            let w = layout.pages.flatMap(\.regions).first { $0.itemId == itemId }?.answerRect?.width ?? 400
            let text = count > 1 ? Array(repeating: one, count: 3).joined(separator: " ") : one
            guard let whole = Self.handwriting(text, width: w, height: heights.reduce(0, +)) else { return nil }
            return count > 1 ? TestMarkSheet.slice(whole, part: part, heights: heights) : whole
        }
        return (sheet, image)
    }

    func testMarkSheetHasAPagePerTestPage() throws {
        for v in TestLayoutTests.variants {
            let (sheet, image) = makeSheet(style: v.style, settings: v.settings)
            XCTAssertEqual(sheet.pageCount, sheet.layout.pageCount, v.name)
            for i in 0..<sheet.pageCount {
                let img = try XCTUnwrap(try sheet.render(page: i, scale: 1, image: image), v.name)
                XCTAssertEqual(img.width, 612)
            }
            // The page fits beside its notes, and the band leaves room for the page on page 1.
            let paper = sheet.paperRect(page: 0)
            XCTAssertLessThanOrEqual(paper.maxY, TestMarkSheet.pageSize.height - TestMarkSheet.margin - TestMarkSheet.footer + 0.5, v.name)
            XCTAssertLessThanOrEqual(paper.maxX + TestMarkSheet.gutter + TestMarkSheet.columnWidth, TestMarkSheet.pageSize.width - TestMarkSheet.margin + 0.5)
        }
        // Without a scan it still draws (the key isn't shown, nothing is marked).
        let (test, _) = Self.sample()
        let blank = TestMarkSheet(test: test, layout: TestLayout(test: test), submission: nil, studentName: nil)
        XCTAssertNotNil(try blank.render(page: 0, scale: 1) { _, _, _ in nil })

        // A PDF with one page per page.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marksheet-\(UUID().uuidString).pdf")
        let (sheet, image) = makeSheet(style: .standard)
        try sheet.writePDF(to: url, title: "Mark sheet", image: image)
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        XCTAssertEqual(doc.numberOfPages, sheet.pageCount)
        try? FileManager.default.removeItem(at: url)
    }

    func testSections() {
        let (test, s) = Self.sample()
        let secs = TestMarkSheet.sections(test, s)
        // MC, TF, MC, fill, short, MC, essay, TF: runs of the same kind.
        XCTAssertEqual(secs.map(\.kind), [.multipleChoice, .trueFalse, .multipleChoice, .fillInBlank, .shortAnswer, .multipleChoice, .essay, .trueFalse])
        XCTAssertEqual(secs.reduce(0) { $0 + $1.max }, test.totalPoints)
        XCTAssertEqual(secs.reduce(0) { $0 + $1.points }, s.score(on: test).points)
    }

    func testSliceSplitsAStackedAnswer() throws {
        let img = try XCTUnwrap(Self.handwriting("a b c", width: 100, height: 300))
        let a = try XCTUnwrap(TestMarkSheet.slice(img, part: 0, heights: [100, 200]))
        let b = try XCTUnwrap(TestMarkSheet.slice(img, part: 1, heights: [100, 200]))
        XCTAssertEqual(a.height + b.height, img.height)
        XCTAssertEqual(a.height, img.height / 3)
        XCTAssertNil(TestMarkSheet.slice(img, part: 2, heights: [100, 200]))
    }

    /// Writes sample pages as PNGs to look at, when MARKSHEET_OUT names a folder.
    func testWriteSamples() throws {
        guard let out = ProcessInfo.processInfo.environment["MARKSHEET_OUT"] else { throw XCTSkip("Set MARKSHEET_OUT to write sample pages") }
        let dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, style, settings) in [("standard", StudentPrintStyle.standard, TestPrintSettings.standard),
                                        ("large", StudentPrintStyle(largePrint: true), .standard),
                                        ("dyslexic", StudentPrintStyle(dyslexicFont: true), .standard),
                                        ("long", .standard, TestPrintSettings(writingSpace: 3))] {
            let (sheet, image) = makeSheet(style: style, settings: settings)
            for i in 0..<sheet.pageCount {
                let img = try XCTUnwrap(try sheet.render(page: i, scale: 2, image: image))
                let url = dir.appendingPathComponent("\(name)-\(i + 1).png")
                let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(dest, img, nil)
                XCTAssertTrue(CGImageDestinationFinalize(dest))
            }
        }
        // Results sheets, standard and large print with OpenDyslexic.
        let (test, s) = Self.sample()
        let rows = [ResultRow(name: "Ada Lovelace", card: 7, submission: s),
                    ResultRow(name: "Grace Hopper", card: 8, submission: s, printStyle: StudentPrintStyle(largePrint: true, dyslexicFont: true))]
        let pdf = dir.appendingPathComponent("results.pdf")
        try TestResultsSheet.write(test: test, title: test.name, className: "Latin II · 3rd Period", rows: rows, to: pdf)
        let doc = try XCTUnwrap(CGPDFDocument(pdf as CFURL))
        for n in 1...doc.numberOfPages {
            let page = try XCTUnwrap(doc.page(at: n))
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
            ctx.scaleBy(x: 2, y: 2)
            ctx.drawPDFPage(page)
            let url = dir.appendingPathComponent("results-\(n).png")
            let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
        }
    }

    func testResultsSheetFollowsPrintStyle() throws {
        _ = TestLayoutTests.registerFonts
        let (test, s) = Self.sample()
        let standard = TestResultsSheet.pageCount(test: test, row: ResultRow(name: "Ada", card: 1, submission: s))
        let large = TestResultsSheet.pageCount(test: test, row: ResultRow(name: "Ada", card: 1, submission: s,
                                                                         printStyle: StudentPrintStyle(largePrint: true, dyslexicFont: true)))
        XCTAssertGreaterThanOrEqual(standard, 1)
        XCTAssertGreaterThanOrEqual(large, standard)
        // Not scanned at all still makes a sheet.
        XCTAssertEqual(TestResultsSheet.pageCount(test: test, row: ResultRow(name: "Ada", card: 1, submission: nil)), 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("results-\(UUID().uuidString).pdf")
        try TestResultsSheet.write(test: test, title: test.name, className: "", rows: [ResultRow(name: "Ada", card: 1, submission: s)], to: url)
        XCTAssertEqual(CGPDFDocument(url as CFURL)?.numberOfPages, standard)
        try? FileManager.default.removeItem(at: url)
    }
}
