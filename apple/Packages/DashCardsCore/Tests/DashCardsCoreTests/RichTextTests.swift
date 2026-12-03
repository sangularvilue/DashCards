import XCTest
@testable import DashCardsCore

final class RichTextTests: XCTestCase {
    private func show(_ s: String) -> String {
        RichText.runs(s).map { r in r.bold && r.italic ? "<bi>\(r.text)</bi>" : r.bold ? "<b>\(r.text)</b>" : r.italic ? "<i>\(r.text)</i>" : r.text }.joined()
    }

    func testBoldAndItalic() {
        XCTAssertEqual(show("Which is **not** a valid form?"), "Which is <b>not</b> a valid form?")
        XCTAssertEqual(show("An *undistributed* middle"), "An <i>undistributed</i> middle")
        XCTAssertEqual(show("_Modus ponens_ says"), "_Modus ponens_ says")
        XCTAssertEqual(show("The capital is ___ and **not** ___."), "The capital is ___ and <b>not</b> ___.")
        XCTAssertEqual(show("***Never*** do this"), "<bi>Never</bi> do this")
        XCTAssertEqual(show("**bold with *italic* inside**"), "<b>bold with </b><bi>italic</bi><b> inside</b>")
        XCTAssertEqual(show("**All** S are *P*."), "<b>All</b> S are <i>P</i>.")
    }

    func testLiteralMarkersStay() {
        XCTAssertEqual(show("5 * 3 = 15"), "5 * 3 = 15")
        XCTAssertEqual(show("snake_case_name"), "snake_case_name")
        XCTAssertEqual(show("an **unclosed bold"), "an **unclosed bold")
        XCTAssertEqual(show("price \\*not italic\\*"), "price *not italic*")
        XCTAssertEqual(show("* bullet-ish"), "* bullet-ish")
        XCTAssertEqual(show("plain text"), "plain text")
        XCTAssertEqual(show(""), "")
    }

    func testLineBreaksKept() {
        XCTAssertEqual(show("**one**\ntwo"), "<b>one</b>\ntwo")
        XCTAssertEqual(RichText.plain("**a**\n*b*"), "a\nb")
    }

    func testPlain() {
        XCTAssertEqual(RichText.plain("Which is **not** valid?"), "Which is not valid?")
        XCTAssertEqual(RichText.plain("5 * 3"), "5 * 3")
    }

    func testMarkdownRoundTrip() {
        for s in ["Which is **not** a valid *form*?", "***Never*** a * star", "**bold with *italic* inside**", "a\\*b", "x_y_z", "**a** *b*"] {
            // Spaces may move outside the markers; every visible character keeps its style.
            func glyphs(_ runs: [RichText.Run]) -> [String] {
                runs.flatMap { r in r.text.filter { !$0.isWhitespace }.map { "\($0)\(r.bold)\(r.italic)" } }
            }
            let runs = RichText.runs(s)
            let again = RichText.runs(RichText.markdown(runs))
            XCTAssertEqual(glyphs(again), glyphs(runs), s)
            XCTAssertEqual(again.map(\.text).joined(), runs.map(\.text).joined(), s)
        }
    }

    func testAttributed() {
        let a = RichText.attributed("a **b**")
        XCTAssertEqual(String(a.characters), "a b")
        XCTAssertEqual(a.runs.last?.inlinePresentationIntent, .stronglyEmphasized)
    }
}

final class RichTextLayoutTests: XCTestCase {
    func testWrappedLinesCarryTheirOwnMarkers() {
        let lines = TestLayout.wrap("Which of these is **the most important word in this long sentence** here?", width: 120, size: 11, bold: false,
                                    measure: TestLayout.estimate(for: .standard))
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertEqual(lines.map { RichText.plain($0) }.joined(separator: " "), "Which of these is the most important word in this long sentence here?")
        for l in lines where l.contains("most") || l.contains("sentence") {
            XCTAssertTrue(RichText.runs(l).contains { $0.bold }, l)
            XCTAssertFalse(RichText.runs(l).contains { $0.text.contains("*") }, l)
        }
    }

    func testPlainTextWrapsAsBefore() {
        let t = "A plain question with no formatting at all that wraps over lines"
        XCTAssertEqual(TestLayout.wrap(t, width: 100, size: 11, bold: false, measure: TestLayout.estimate(for: .standard)).joined(separator: " "), t)
    }
}

final class CurlyQuoteTests: XCTestCase {
    func testQuotes() {
        XCTAssertEqual(RichText.curlyQuotes("A student defines \"dog\" as \"an animal.\" What"), "A student defines “dog” as “an animal.” What")
        XCTAssertEqual(RichText.curlyQuotes("it's the 'genus' (\"kind\")"), "it’s the ‘genus’ (“kind”)")
        XCTAssertEqual(RichText.curlyQuotes("\"Start\" and **\"bold\"**"), "“Start” and **“bold”**")
        XCTAssertEqual(RichText.curlyQuotes("no quotes"), "no quotes")
    }
}
