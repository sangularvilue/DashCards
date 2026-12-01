import CoreGraphics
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

    func testLayoutIsDeterministic() {
        let test = Self.sampleTest()
        let a = TestLayout(test: test), b = TestLayout(test: test)
        XCTAssertEqual(a.pages, b.pages)
        XCTAssertGreaterThanOrEqual(a.pageCount, 2)
        // Every item appears, in order.
        let ids = a.pages.flatMap { $0.regions.map(\.itemId) }
        XCTAssertEqual(Array(NSOrderedSet(array: ids)) as? [UUID], test.items.map(\.id))
    }

    func testEmptyTestHasOnePage() {
        let layout = TestLayout(test: PaperTest(courseId: UUID(), name: "Empty"))
        XCTAssertEqual(layout.pageCount, 1)
        XCTAssertEqual(layout.pages[0].lines.first?.text, "Empty")
        XCTAssertEqual(layout.pages[0].lines.dropFirst().first?.text, "Page 1 of 1")
    }

    func testNothingOverlapsAndEverythingFits() {
        for lines in [4, 14, 40, 70] {
            let layout = TestLayout(test: Self.sampleTest(essayLines: lines))
            let content = TestLayout.contentRect
            for page in layout.pages {
                for (i, r) in page.regions.enumerated() {
                    XCTAssertTrue(content.contains(r.frame), "item \(r.number) frame \(r.frame) outside content on page \(page.number)")
                    for b in r.bubbles { XCTAssertTrue(r.frame.contains(b.rect)) }
                    if let box = r.answerRect { XCTAssertTrue(r.frame.contains(box)) }
                    for other in page.regions[(i + 1)...] {
                        XCTAssertFalse(r.frame.intersects(other.frame), "items \(r.number) and \(other.number) overlap")
                    }
                    for (j, b) in r.bubbles.enumerated() {
                        for c in r.bubbles[(j + 1)...] { XCTAssertFalse(b.rect.insetBy(dx: -2, dy: -2).intersects(c.rect)) }
                    }
                }
                for line in page.lines {
                    let w = TestLayout.estimateWidth(line.text, line.size, line.style == .title)
                    let box = CGRect(x: line.alignRightWidth.map { line.origin.x + $0 - w } ?? line.origin.x, y: line.origin.y, width: w, height: line.size)
                    let inHeader = TestLayout.headerRect.insetBy(dx: 0, dy: -4).contains(box)
                    XCTAssertTrue(inHeader || content.contains(box), "line '\(line.text)' at \(box) is outside the page area")
                    for c in 0..<4 { XCTAssertFalse(TestLayout.qrRect(corner: c).insetBy(dx: -4, dy: -4).intersects(box)) }
                    // Text never runs into a bubble.
                    for r in page.regions { for b in r.bubbles { XCTAssertFalse(b.rect.intersects(box), "'\(line.text)' hits a bubble") } }
                }
            }
            // Long essays run on; their parts add up.
            let essay = layout.pages.flatMap(\.regions).filter { $0.kind == .essay }
            XCTAssertEqual(essay.reduce(0) { $0 + $1.ruledLines }, lines)
            XCTAssertEqual(essay.map(\.part), Array(0..<essay.count))
            XCTAssertEqual(essay.last?.continues, false)
            if lines >= 40 { XCTAssertGreaterThan(essay.count, 1) }
        }
    }

    func testCornersAndMarksStayInsideTheMargin() {
        let page = CGRect(origin: .zero, size: TestLayout.pageSize)
        let printable = page.insetBy(dx: TestLayout.margin - 0.001, dy: TestLayout.margin - 0.001)
        for c in 0..<4 {
            let r = TestLayout.qrRect(corner: c)
            XCTAssertTrue(printable.contains(r))
            XCTAssertEqual(r.width, 43.2, accuracy: 0.01)
            XCTAssertFalse(r.insetBy(dx: -5, dy: -5).intersects(TestLayout.contentRect))
            XCTAssertFalse(r.insetBy(dx: -5, dy: -5).intersects(TestLayout.headerRect))
            for m in TestLayout.timingMarks { XCTAssertFalse(r.insetBy(dx: -5, dy: -5).intersects(m)) }
        }
        XCTAssertEqual(TestLayout.qrCenter(corner: 0).x, 50.4, accuracy: 0.001)
        XCTAssertEqual(TestLayout.qrCenter(corner: 0).y, 50.4, accuracy: 0.001)
        XCTAssertEqual(TestLayout.qrCenter(corner: 3).x, 561.6, accuracy: 0.001)
        XCTAssertEqual(TestLayout.qrCenter(corner: 3).y, 741.6, accuracy: 0.001)
        XCTAssertGreaterThan(TestLayout.timingMarks.count, 50)
        for m in TestLayout.timingMarks {
            XCTAssertTrue(printable.contains(m))
            XCTAssertFalse(m.intersects(TestLayout.contentRect))
        }
    }

    func testLabels() {
        let mc = TestItem(kind: .multipleChoice, prompt: "?", options: ["a", "b", "c", "d"])
        XCTAssertEqual(TestLayout.labels(for: mc), ["A", "B", "C", "D"])
        XCTAssertEqual(TestLayout.labels(for: TestItem(kind: .trueFalse, prompt: "?")), ["T", "F"])
    }

    func testPayloadRoundTrips() {
        let code = TestPageCode(testId: UUID(), enrollmentId: UUID(), page: 12, corner: 3)
        let payload = code.payload
        XCTAssertTrue(payload.hasPrefix("DCT1|"))
        let parts = payload.split(separator: "|")
        XCTAssertEqual(parts[1].count, 22)
        XCTAssertEqual(parts[2].count, 22)
        XCTAssertFalse(payload.contains("="))
        XCTAssertEqual(TestPageCode(payload: payload), code)
        let blank = TestPageCode(testId: code.testId, enrollmentId: TestPageCode.blank, page: 1, corner: 0)
        XCTAssertEqual(TestPageCode(payload: blank.payload), blank)
        // Ids whose base64 uses the url-safe characters.
        let odd = UUID(uuid: (0xFB, 0xFF, 0xBF, 0xFE, 0xFB, 0xEF, 0xBE, 0xFB, 0xFF, 0xBF, 0xFE, 0xFB, 0xEF, 0xBE, 0xFB, 0xFF))
        let c2 = TestPageCode(testId: odd, enrollmentId: odd, page: 1, corner: 1)
        XCTAssertTrue(c2.payload.contains("_") || c2.payload.contains("-"))
        XCTAssertEqual(TestPageCode(payload: c2.payload), c2)
        for bad in ["", "DCT1", "DCT2|\(parts[1])|\(parts[2])|1|0", "DCT1|\(parts[1])|\(parts[2])|0|0",
                    "DCT1|\(parts[1])|\(parts[2])|1|4", "DCT1|abc|\(parts[2])|1|0", "https://example.com"] {
            XCTAssertNil(TestPageCode(payload: bad), bad)
        }
    }

    func testQRModulesAreUpright() throws {
        let m = try XCTUnwrap(TestPageArt.qrModules(TestPageCode(testId: UUID(), enrollmentId: UUID(), page: 1, corner: 0).payload))
        let n = m.count
        XCTAssertEqual(n, m[0].count)
        XCTAssertGreaterThanOrEqual(n, 29)
        // Finder patterns top left, top right and bottom left; none bottom right.
        XCTAssertTrue(m[0][0..<7].allSatisfy { $0 } && m[0][(n - 7)...].allSatisfy { $0 } && m[n - 1][0..<7].allSatisfy { $0 })
        XCTAssertTrue((0..<7).allSatisfy { m[$0][0] } && (0..<7).allSatisfy { m[n - 1 - $0][0] })
        XCTAssertFalse((0..<7).allSatisfy { m[n - 1 - $0][n - 1] } && m[n - 1][(n - 7)...].allSatisfy { $0 })
    }
}
