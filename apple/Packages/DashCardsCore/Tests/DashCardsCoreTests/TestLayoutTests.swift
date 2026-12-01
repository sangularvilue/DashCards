import CoreGraphics
import CoreText
import XCTest
@testable import DashCardsCore

final class TestLayoutTests: XCTestCase {
    static func sampleTest(essayLines: Int = 14) -> PaperTest {
        let items: [TestItem] = [
            TestItem(kind: .multipleChoice, prompt: "Which planet is closest to the Sun?", options: ["Mercury", "Venus", "Earth", "Mars"], correct: 0),
            TestItem(kind: .trueFalse, prompt: "Water boils at 100 °C at sea level.", correct: 0),
            TestItem(kind: .multipleChoice, prompt: "Which of these sentences uses the subjunctive mood correctly, as it would appear in formal written English?",
                     options: ["If I was you, I would have gone to the meeting yesterday afternoon.",
                               "If I were you, I would have gone to the meeting yesterday afternoon.",
                               "If I am you, I will go.", "Were I you, I go."], correct: 1, points: 2),
            TestItem(kind: .fillInBlank, prompt: "The capital of France is ___.", acceptedAnswers: ["Paris"]),
            TestItem(kind: .shortAnswer, prompt: "Name two causes of the First World War.", points: 3),
            TestItem(kind: .multipleChoice, prompt: "2 + 2 = ?", options: ["3", "4"], correct: 1),
            TestItem(kind: .essay, prompt: "Explain why the Roman Republic became an empire. Use at least two examples.", points: 10, answerLines: essayLines),
            TestItem(kind: .trueFalse, prompt: "The Moon is a planet.", correct: 1),
        ]
        return PaperTest(courseId: UUID(), name: "Unit 3 test", instructions: "Answer every question. Fill bubbles completely with a dark pencil.", items: items)
    }

    /// Every combination of print settings and style worth checking.
    static let variants: [(name: String, settings: TestPrintSettings, style: StudentPrintStyle)] = [
        ("standard", .standard, .standard),
        ("compact", TestPrintSettings(density: .compact), .standard),
        ("roomy", TestPrintSettings(density: .roomy, writingSpace: 1.5), .standard),
        ("sections", TestPrintSettings(writingSpace: 0.5, sectionPerPage: true), .standard),
        ("large", .standard, StudentPrintStyle(largePrint: true)),
        ("dyslexic", TestPrintSettings(density: .compact), StudentPrintStyle(dyslexicFont: true)),
        ("large dyslexic", TestPrintSettings(density: .roomy), StudentPrintStyle(largePrint: true, dyslexicFont: true)),
    ]

    /// The fonts the app bundles (it registers them at launch).
    static let registerFonts: Void = {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../DashCards/Fonts").standardized
        for f in ["SpaceGrotesk.ttf", "OpenDyslexic-Regular.otf", "OpenDyslexic-Bold.otf"] {
            CTFontManagerRegisterFontsForURL(fonts.appendingPathComponent(f) as CFURL, .process, nil)
        }
    }()

    func testLayoutIsDeterministic() {
        let test = Self.sampleTest()
        for v in Self.variants {
            let a = TestLayout(test: test, settings: v.settings, style: v.style), b = TestLayout(test: test, settings: v.settings, style: v.style)
            XCTAssertEqual(a.pages, b.pages, v.name)
            XCTAssertGreaterThanOrEqual(a.pageCount, 2, v.name)
            // Every item appears, in order.
            let ids = a.pages.flatMap { $0.regions.map(\.itemId) }
            XCTAssertEqual(Array(NSOrderedSet(array: ids)) as? [UUID], test.items.map(\.id), v.name)
        }
        // Printed styles don't change the layout; only density, writing space and sections do.
        var other = TestPrintSettings(doubleSided: true)
        other.printedStyles = [UUID(): StudentPrintStyle(largePrint: true)]
        XCTAssertEqual(TestLayout(test: test, settings: other).pages, TestLayout(test: test).pages)
    }

    func testEmptyTestHasOnePage() {
        let layout = TestLayout(test: PaperTest(courseId: UUID(), name: "Empty"))
        XCTAssertEqual(layout.pageCount, 1)
        XCTAssertEqual(layout.pages[0].lines.first?.text, "Empty")
        XCTAssertEqual(layout.pages[0].lines.dropFirst().first?.text, "Page 1 of 1")
    }

    func testNothingOverlapsAndEverythingFits() {
        for v in Self.variants {
            for lines in [4, 14, 40, 70] {
                let layout = TestLayout(test: Self.sampleTest(essayLines: lines), settings: v.settings, style: v.style)
                let content = TestLayout.contentRect
                let what = "\(v.name), \(lines) lines"
                for page in layout.pages {
                    for (i, r) in page.regions.enumerated() {
                        XCTAssertTrue(content.contains(r.frame), "\(what): item \(r.number) frame \(r.frame) outside content on page \(page.number)")
                        for b in r.bubbles { XCTAssertTrue(r.frame.contains(b.rect)) }
                        if let box = r.answerRect { XCTAssertTrue(r.frame.contains(box)) }
                        for other in page.regions[(i + 1)...] {
                            XCTAssertFalse(r.frame.intersects(other.frame), "\(what): items \(r.number) and \(other.number) overlap")
                        }
                        for (j, b) in r.bubbles.enumerated() {
                            for c in r.bubbles[(j + 1)...] { XCTAssertFalse(b.rect.insetBy(dx: -2, dy: -2).intersects(c.rect)) }
                        }
                    }
                    for (k, line) in page.lines.enumerated() {
                        let box = line.frame(height: line.size)
                        let inHeader = TestLayout.headerRect.insetBy(dx: 0, dy: -4).contains(box)
                        XCTAssertTrue(inHeader || content.contains(box), "\(what): '\(line.text)' at \(box) is outside the page area")
                        for c in TestLayout.Corner.allCases {
                            let clear = TestLayout.codeRect(c).insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone)
                            XCTAssertFalse(clear.intersects(box), "\(what): '\(line.text)' is in a code's clear space")
                        }
                        // Text never runs into a bubble, an answer box or other text.
                        for r in page.regions {
                            for b in r.bubbles { XCTAssertFalse(b.rect.intersects(box), "\(what): '\(line.text)' hits a bubble") }
                            if let a = r.answerRect { XCTAssertFalse(a.intersects(box), "\(what): '\(line.text)' hits an answer box") }
                        }
                        for other in page.lines[(k + 1)...] where line.style != .title && other.style != .title {
                            XCTAssertFalse(box.insetBy(dx: 1, dy: 1).intersects(other.frame(height: other.size).insetBy(dx: 1, dy: 1)),
                                           "\(what): '\(line.text)' overlaps '\(other.text)'")
                        }
                    }
                    // A section heading is never the last thing on a page.
                    if let last = page.lines.last(where: { $0.style != .caption }) {
                        XCTAssertNotEqual(last.style, .section, "\(what): heading '\(last.text)' left alone on page \(page.number)")
                    }
                }
                // Long essays run on; their parts add up, and each part but the last says so.
                let essay = layout.pages.flatMap(\.regions).filter { $0.kind == .essay }
                let item = Self.sampleTest(essayLines: lines).items[6]
                XCTAssertEqual(essay.reduce(0) { $0 + $1.ruledLines }, TestLayout.answerLines(item, settings: v.settings), what)
                XCTAssertEqual(essay.map(\.part), Array(0..<essay.count))
                XCTAssertEqual(essay.last?.continues, false)
                let notes = layout.pages.flatMap(\.lines).filter { $0.text.hasPrefix("Continued on the next page") }
                XCTAssertEqual(notes.count, essay.count - 1, what)
                if TestLayout.answerLines(item, settings: v.settings) >= 40 { XCTAssertGreaterThan(essay.count, 1, what) }
            }
        }
    }

    func testCornerCodesStayInsideTheMarginWithClearSpace() {
        let page = CGRect(origin: .zero, size: TestLayout.pageSize)
        let printable = page.insetBy(dx: TestLayout.margin - 0.001, dy: TestLayout.margin - 0.001)
        // The reader needs at least a cell of light paper around the black ring.
        XCTAssertGreaterThanOrEqual(TestLayout.codeQuietZone, TestLayout.codeSide / 7)
        for c in TestLayout.Corner.allCases {
            let r = TestLayout.codeRect(c)
            XCTAssertTrue(printable.contains(r))
            XCTAssertEqual(r.width, 43.2, accuracy: 0.01)
            let clear = r.insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone)
            XCTAssertFalse(clear.intersects(TestLayout.contentRect))
            XCTAssertFalse(clear.intersects(TestLayout.headerRect))
            XCTAssertEqual(TestLayout.codeCorners(c).first, r.origin)
        }
        XCTAssertEqual(TestLayout.codeRect(.topLeft).midX, 50.4, accuracy: 0.001)
        XCTAssertEqual(TestLayout.codeRect(.bottomRight).midX, 561.6, accuracy: 0.001)
        XCTAssertEqual(TestLayout.codeRect(.bottomRight).midY, 741.6, accuracy: 0.001)
    }

    func testPageIDs() throws {
        let id = TestPageID(testNumber: 4, card: 17, period: 3, page: 2)
        XCTAssertEqual(id.number(at: .topLeft), 4)
        XCTAssertEqual(id.number(at: .topRight), 17)
        XCTAssertEqual(id.number(at: .bottomLeft), 3)
        XCTAssertEqual(id.number(at: .bottomRight), 2)
        XCTAssertEqual(TestPageID(numbers: [.topLeft: 4, .topRight: 17, .bottomLeft: 3, .bottomRight: 2]), id)
        XCTAssertNoThrow(try id.validate())
        XCTAssertNoThrow(try TestPageID(testNumber: 64, card: 1, period: 64, page: 64).validate())
        XCTAssertThrowsError(try TestPageID(testNumber: 65, card: 1, period: 1, page: 1).validate()) {
            XCTAssertEqual($0 as? TestPageIDError, .outOfRange(.topLeft, 65))
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The test number is 65, but a printed test can only use numbers from 1 to 64.")
        }
        XCTAssertThrowsError(try TestPageID(testNumber: 1, card: 0, period: 1, page: 1).validate()) {
            XCTAssertEqual($0 as? TestPageIDError, .outOfRange(.topRight, 0))
        }
        // The art refuses to print a number it can't encode.
        let layout = TestLayout(test: Self.sampleTest())
        XCTAssertThrowsError(try TestPageArt.render(page: layout.pages[0], of: layout, testNumber: 1, card: 70, period: 1, studentName: nil)) {
            XCTAssertEqual($0 as? TestPageIDError, .outOfRange(.topRight, 70))
        }
    }

    func testSectionHeadingsShowTheirPoints() {
        let test = Self.sampleTest()
        let headings = TestLayout(test: test).pages.flatMap(\.lines).filter { $0.style == .section }.map(\.text)
        XCTAssertEqual(headings, ["MULTIPLE CHOICE · 1 POINT", "TRUE OR FALSE · 1 POINT", "MULTIPLE CHOICE · 2 POINTS", "FILL IN THE BLANK · 1 POINT",
                                  "SHORT ANSWER · 3 POINTS", "MULTIPLE CHOICE · 1 POINT", "ESSAY · 10 POINTS", "TRUE OR FALSE · 1 POINT"])
        var run = PaperTest(courseId: UUID(), name: "Quiz", items: [
            TestItem(kind: .multipleChoice, prompt: "a", options: ["x", "y"], points: 2),
            TestItem(kind: .multipleChoice, prompt: "b", options: ["x", "y"], points: 1.5),
            TestItem(kind: .essay, prompt: "c", points: 6),
        ])
        XCTAssertEqual(TestLayout(test: run).pages.flatMap(\.lines).filter { $0.style == .section }.map(\.text),
                       ["MULTIPLE CHOICE · 3.5 POINTS", "ESSAY · 6 POINTS"])
        run.items.removeAll()
        XCTAssertTrue(TestLayout(test: run).pages[0].lines.allSatisfy { $0.style != .section })
    }

    func testDensityWritingSpaceAndSections() {
        let test = Self.sampleTest()
        let compact = TestLayout(test: test, settings: TestPrintSettings(density: .compact))
        let standard = TestLayout(test: test)
        let roomy = TestLayout(test: test, settings: TestPrintSettings(density: .roomy))
        XCTAssertLessThan(compact.metrics.lineHeight, standard.metrics.lineHeight)
        XCTAssertLessThan(standard.metrics.itemGap, roomy.metrics.itemGap)
        XCTAssertLessThan(compact.metrics.optionGap, roomy.metrics.optionGap)
        XCTAssertLessThanOrEqual(compact.pageCount, standard.pageCount)
        XCTAssertLessThanOrEqual(standard.pageCount, roomy.pageCount)
        // The last item sits higher up when spacing is tighter.
        func lastBottom(_ l: TestLayout) -> CGFloat { CGFloat(l.pageCount) * 1000 + (l.pages.last?.regions.last?.frame.maxY ?? 0) }
        XCTAssertLessThan(lastBottom(compact), lastBottom(roomy))

        // Writing space scales short answers and essays only.
        let essay = test.items[6], short = test.items[4], blank = test.items[3]
        XCTAssertEqual(TestLayout.answerLines(essay, settings: TestPrintSettings(writingSpace: 2)), 28)
        XCTAssertEqual(TestLayout.answerLines(short, settings: TestPrintSettings(writingSpace: 0.5)), 2)
        XCTAssertEqual(TestLayout.answerLines(short, settings: TestPrintSettings(writingSpace: 0.1)), 1)
        XCTAssertEqual(TestLayout.answerLines(blank, settings: TestPrintSettings(writingSpace: 2)), 1)
        let doubled = TestLayout(test: test, settings: TestPrintSettings(writingSpace: 2))
        XCTAssertEqual(doubled.pages.flatMap(\.regions).filter { $0.itemId == short.id }.reduce(0) { $0 + $1.ruledLines }, 8)

        // Section per page: every change of kind starts at the top of a page.
        let sections = TestLayout(test: test, settings: TestPrintSettings(sectionPerPage: true))
        XCTAssertEqual(sections.pageCount, 8)
        for page in sections.pages.dropFirst() {
            let first = page.lines.first { $0.style != .title && $0.style != .caption }
            XCTAssertEqual(first?.style, .section)
            XCTAssertEqual(first?.origin.y, TestLayout.contentRect.minY)
        }
    }

    func testLargePrint() {
        let test = Self.sampleTest()
        let standard = TestLayout(test: test), large = TestLayout(test: test, style: StudentPrintStyle(largePrint: true))
        XCTAssertEqual(large.metrics.promptSize, 14.85, accuracy: 0.01)
        XCTAssertGreaterThan(large.metrics.bubbleRadius, standard.metrics.bubbleRadius * 1.3)
        XCTAssertGreaterThan(large.metrics.ruleSpacing, standard.metrics.ruleSpacing * 1.3)
        XCTAssertGreaterThan(large.pageCount, standard.pageCount)
        let prompts = large.pages.flatMap(\.lines).filter { $0.style == .prompt }
        XCTAssertTrue(prompts.allSatisfy { $0.size == large.metrics.promptSize })
        let bubbles = large.pages.flatMap(\.regions).flatMap(\.bubbles)
        XCTAssertTrue(bubbles.allSatisfy { $0.radius == large.metrics.bubbleRadius })
        // The header stays as it is.
        XCTAssertEqual(large.pages[0].lines[0], standard.pages[0].lines[0])
    }

    /// The OpenDyslexic width estimate must never come up short of the real font (text would run over), nor be much too wide.
    func testDyslexicWidthEstimateFitsTheFont() throws {
        _ = Self.registerFonts
        let strings = Self.sampleTest().items.flatMap { [$0.prompt] + $0.options } + [
            "The quick brown fox jumps over the lazy dog.", "THE QUICK BROWN FOX", "0123456789", "MMMM WWWW mmmm wwww", "illicit flit",
            "\"Quoted,\" she said; (parenthetical) [bracketed] — dash – en-dash…", "It’s 100 °C · ok →", "ESSAY · 16 POINTS", "Page 12 of 14",
            "Café naïve résumé", "__________",
        ]
        for bold in [false, true] {
            let font = try XCTUnwrap(TestPageArt.dyslexicFont(12, bold: bold), "OpenDyslexic isn't registered")
            for s in strings {
                let real = TestPageArt.width(s, font: font), estimate = TestLayout.estimateDyslexicWidth(s, 12, bold)
                XCTAssertLessThanOrEqual(real, estimate + 0.01, "'\(s)' bold \(bold) is wider than estimated")
                if s.allSatisfy(\.isASCII) && s.count > 8 { XCTAssertLessThan(estimate, real * 1.08, "'\(s)' bold \(bold) wastes space") }
            }
        }
        // It is much wider than the system font, so the same prompts take more lines.
        let test = Self.sampleTest()
        func promptLines(_ l: TestLayout) -> Int { l.pages.flatMap(\.lines).filter { $0.style == .prompt }.count }
        XCTAssertGreaterThan(promptLines(TestLayout(test: test, style: StudentPrintStyle(dyslexicFont: true))), promptLines(TestLayout(test: test)))
    }

    func testLabels() {
        let mc = TestItem(kind: .multipleChoice, prompt: "?", options: ["a", "b", "c", "d"])
        XCTAssertEqual(TestLayout.labels(for: mc), ["A", "B", "C", "D"])
        XCTAssertEqual(TestLayout.labels(for: TestItem(kind: .trueFalse, prompt: "?")), ["T", "F"])
    }

    func testCodesDrawAsTheirCards() throws {
        // A drawn corner code reads back as its card, upright.
        let side = 280
        let ctx = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.translateBy(x: 0, y: CGFloat(side))
        ctx.scaleBy(x: 1, y: -1)
        for (card, rect) in [(5, CGRect(x: 20, y: 20, width: 100, height: 100)), (64, CGRect(x: 150, y: 150, width: 100, height: 100))] {
            TestPageArt.drawCode(card, in: rect, ctx: ctx)
        }
        let image = try XCTUnwrap(ctx.makeImage())
        let found = PaperPageReader.findCodes(in: image).sorted { $0.number < $1.number }
        XCTAssertEqual(found.map(\.number), [5, 64])
        for f in found {
            XCTAssertEqual(f.up.dy, -1, accuracy: 0.02)
            // Its own top left really is top left.
            XCTAssertLessThan(f.corners[0].x, f.center.x)
            XCTAssertLessThan(f.corners[0].y, f.center.y)
            XCTAssertEqual(f.side, 100, accuracy: 3)
        }
    }
}
