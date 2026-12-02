// "Print onto the originals": the marks for a class's graded tests, and nothing
// else, laid out in the same page coordinates as the copies that were printed.
// Put the original stack back in the printer and print this over it: each page
// gets ✓ and ✗ beside its questions, the points in the right margin, the right
// bubble ringed, short comments up the margin and the score on page 1.
//
// The page has no background, so only the marks print. The stack's order is the
// printed order (TestPDF.make: students by name, pages in order, a blank page
// after an odd copy when printed double-sided), so a page lines up with its sheet.
//
// Room is tight: the questions run from x 54 to 558 and the corner codes sit in the
// corners, so the marks live in the side margins (about 40 pt each). Anything
// longer than fits says "more on your results sheet".

import CoreGraphics
import CoreText
import Foundation

public struct TestReturnOverlay {
    public let test: PaperTest
    /// The layout the student's copy was printed with.
    public let layout: TestLayout
    public let submission: TestSubmission?
    /// "B+" or "Curved: 88% · B+", under the score.
    public var gradeLine: String?

    public init(test: PaperTest, layout: TestLayout, submission: TestSubmission?, gradeLine: String? = nil) {
        self.test = test
        self.layout = layout
        self.submission = submission
        self.gradeLine = gradeLine
        fonts = TestPageArt.Fonts(style: layout.style)
    }

    public static let pageSize = TestLayout.pageSize
    public var pageCount: Int { layout.pageCount }
    let fonts: TestPageArt.Fonts

    // MARK: Where marks go (printed-page coordinates)

    /// Most printers can't print the outer ~0.17 in; keep clear of it.
    public static let safeInset: CGFloat = 14
    /// Left of the questions: ✓ or ✗.
    public static let leftMarkX: CGFloat = 40
    /// Right of the questions: points, then comments running up the margin.
    public static var rightColumn: CGRect {
        let x = TestLayout.contentRect.maxX + 5
        return CGRect(x: x, y: TestLayout.contentRect.minY, width: pageSize.width - safeInset - x, height: TestLayout.contentRect.height)
    }

    // MARK: Drawing

    /// Draws the marks for page `index` (0-based) into a top-down context the size of `pageSize`. Nothing else: no background.
    public func draw(page index: Int, in ctx: CGContext) {
        guard let page = layout.page(index + 1), submission != nil else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if index == 0 { drawScore(ctx) }
        for region in page.regions { drawMarks(region, ctx: ctx) }
    }

    func response(_ itemId: UUID) -> ItemResponse? { submission?.responses[itemId] }
    func item(_ id: UUID) -> TestItem? { test.items.first { $0.id == id } }

    private func drawMarks(_ region: TestLayout.Region, ctx: CGContext) {
        guard let item = item(region.itemId) else { return }
        let r = response(item.id)
        let P = TestPageArt.Palette.self
        let top = region.frame.minY
        let col = Self.rightColumn
        let lineMid = top + layout.metrics.lineHeight / 2

        if region.part == 0, let pts = r?.points {
            let full = pts >= item.points && item.points > 0
            // ✓ or ✗ left of the number (never colour alone).
            if full || pts <= 0 {
                TestPageArt.drawCentered(full ? "✓" : "✗", font: TestPageArt.systemFont(15, bold: true), color: full ? P.right : P.wrong,
                                         center: CGPoint(x: Self.leftMarkX, y: lineMid), ctx: ctx)
            }
            // "2/3" in the right margin.
            let text = "\(formatPoints(pts))/\(formatPoints(item.points))"
            let f = TestPageArt.displayFont(10)
            TestPageArt.drawText(text, font: f, color: full ? P.right : pts <= 0 ? P.wrong : P.ink, at: CGPoint(x: col.minX, y: lineMid - 7),
                                 boxHeight: 14, maxWidth: col.width, ctx: ctx)
        }

        if item.kind.isBubbled {
            guard let r, let key = item.correct, r.choice != key, let b = region.bubbles.first(where: { $0.option == key }) else { return }
            // Ring the right answer.
            ctx.setStrokeColor(P.right)
            ctx.setLineWidth(max(1.4, b.radius / 5))
            ctx.strokeEllipse(in: b.rect.insetBy(dx: -b.radius * 0.38, dy: -b.radius * 0.38))
            return
        }

        // Written answers: the comment up the right margin, beside the answer, if it fits; else a pointer to the sheet.
        guard region.part == 0, let r else { return }
        let comment = r.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasNotes = !(r.notes ?? []).isEmpty || !r.rubricPoints.isEmpty && !item.rubric.isEmpty
        guard !comment.isEmpty || hasNotes else { return }
        let start = lineMid + 12
        let end = max(start, (region.answerRect ?? region.frame).maxY)
        let length = end - start
        var text = comment
        if hasNotes { text += (text.isEmpty ? "" : " ") + "(More on your results sheet.)" }
        drawUpMargin(text, from: start, length: length, ctx: ctx)
    }

    /// Text turned to read bottom to top in the right margin, between `y` and `y + length`. Cut short with
    /// "… see results sheet" if it doesn't fit.
    func drawUpMargin(_ text: String, from y: CGFloat, length: CGFloat, ctx: CGContext) {
        let col = Self.rightColumn
        let f = fonts.text(7.5, bold: false)
        let lh = SheetText.lineHeight(f)
        let maxLines = max(1, Int(col.width / lh))
        guard length >= 50 else {
            // Beside a short answer: the comment across the margin if it's a word or two, else a pointer.
            let small = fonts.text(7, bold: false)
            let room = max(2, Int((length + 14) / SheetText.lineHeight(small)))
            if SheetText.lines(text, font: small, color: TestPageArt.Palette.ink, width: col.width).count <= room {
                SheetText.draw(text, font: small, color: TestPageArt.Palette.ink, x: col.minX, y: y - 2, width: col.width, ctx: ctx)
            } else {
                SheetText.draw("See sheet", font: fonts.text(6.5, bold: true), color: TestPageArt.Palette.teal, x: col.minX, y: y - 2,
                               width: col.width, ctx: ctx)
            }
            return
        }
        ctx.saveGState()
        // Rotate -90° about the bottom-left of the strip: x runs up the page, y runs right.
        ctx.translateBy(x: col.minX, y: y + length)
        ctx.rotate(by: -.pi / 2)
        let fits = SheetText.lines(text, font: f, color: TestPageArt.Palette.ink, width: length).count <= maxLines
        SheetText.draw(text, font: f, color: TestPageArt.Palette.ink, x: 0, y: 0, width: length, maxLines: maxLines, ctx: ctx)
        if !fits {
            // The last line ends "…"; say where the rest is.
            ctx.restoreGState()
            SheetText.drawLine("See sheet", font: fonts.text(6.5, bold: true), color: TestPageArt.Palette.teal, x: col.minX, y: y + length + 1,
                               maxWidth: col.width, strike: false, ctx: ctx)
            return
        }
        ctx.restoreGState()
    }

    private func drawScore(_ ctx: CGContext) {
        guard let s = submission else { return }
        let P = TestPageArt.Palette.self
        let sc = s.score(on: test)
        let total = test.totalPoints
        var text = "\(formatPoints(sc.points)) / \(formatPoints(total))"
        if total > 0 { text += "  ·  \(Int((sc.points / total * 100).rounded()))%" }
        if let gradeLine, !gradeLine.isEmpty { text += "  ·  " + gradeLine }
        if !sc.graded { text += "  (so far)" }
        // Under the header rule, right-aligned to the questions: a soft pill with the score.
        let f = TestPageArt.displayFont(10)
        let w = min(TestPageArt.width(text, font: f) + 20, TestLayout.contentRect.width * 0.6)
        // Between the header rule and the first line of the test, clear of the corner code above.
        let rect = CGRect(x: TestLayout.contentRect.maxX - w, y: TestLayout.contentRect.minY - 14.5, width: w, height: 14)
        ctx.setStrokeColor(P.teal)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 7, cornerHeight: 7, transform: nil))
        ctx.strokePath()
        TestPageArt.drawText(text, font: f, color: P.ink, at: CGPoint(x: rect.minX + 10, y: rect.minY + 1), boxHeight: rect.height - 2,
                             maxWidth: rect.width - 20, ctx: ctx)
    }

    // MARK: The stack

    /// Writes the overlay for a class: each copy's pages in order, with a blank page after an odd-length copy
    /// when the class printed double-sided (as TestPDF.make pads them). `firstPageOnly` writes one page, to test the printer.
    public static func write(_ copies: [TestReturnOverlay], doubleSided: Bool, firstPageOnly: Bool = false, title: String, to url: URL) throws {
        var box = CGRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        func page(_ draw: (CGContext) -> Void) {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
            draw(ctx)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        let pad = doubleSided && copies.count > 1
        outer: for copy in copies {
            for i in 0..<copy.pageCount {
                page { copy.draw(page: i, in: $0) }
                if firstPageOnly { break outer }
            }
            if pad && copy.pageCount % 2 == 1 { page { _ in } }
        }
        if copies.isEmpty { page { _ in } }
        ctx.closePDF()
    }

    /// Pages in the stack for these copies (for checking against the printed count).
    public static func pageCount(_ copies: [TestReturnOverlay], doubleSided: Bool) -> Int {
        let pad = doubleSided && copies.count > 1
        return copies.reduce(0) { $0 + $1.pageCount + (pad && $1.pageCount % 2 == 1 ? 1 : 0) }
    }
}
