// "Show the paper": a student's own copy of a test, drawn exactly as it was
// printed for them (same layout, same large print or OpenDyslexic), with their
// answers laid over it: bubbles filled and marked right or wrong, written
// answers put back into their boxes from the scan, and the points, rubric
// scores and the teacher's comments in a column beside the page.
//
// It's for looking at and handing over (a parent meeting), not for scanning:
// the corner codes are left off. One sheet page per page of the test; page 1
// starts with the score and points per section.

import CoreGraphics
import CoreText
import Foundation

public struct TestMarkSheet {
    /// A written answer's picture: the item, which part of the answer (0 unless it runs over pages) and how many parts it has.
    public typealias AnswerImage = (_ itemId: UUID, _ part: Int, _ partCount: Int) -> CGImage?

    public let test: PaperTest
    /// The layout the student's copy was printed with (TestPDF.layout in the app).
    public let layout: TestLayout
    public let submission: TestSubmission?
    public let studentName: String?
    public let className: String?
    /// Shows the key under each question: the right bubble, accepted answers, the model answer (for handing back).
    public var includeKey = false
    /// The grade under the score on page 1, e.g. "B+" or "Curved to 88% · B+".
    public var gradeLine: String?

    public static let pageSize = TestLayout.pageSize
    public var pageCount: Int { layout.pageCount }

    public init(test: PaperTest, layout: TestLayout, submission: TestSubmission?, studentName: String?, className: String? = nil) {
        self.test = test
        self.layout = layout
        self.submission = submission
        self.studentName = studentName
        self.className = className
        let k = layout.style.largePrint ? 1.3 : 1.0
        noteScale = k
        fonts = TestPageArt.Fonts(style: layout.style)
        let probe = Self.bandHeight(test: test, submission: submission, fonts: fonts, k: k)
        band = probe
        let widthScale = (Self.pageSize.width - 2 * Self.margin - Self.columnWidth - Self.gutter) / Self.crop.width
        let heightScale = (Self.pageSize.height - 2 * Self.margin - Self.footer - probe) / Self.crop.height
        firstScale = min(widthScale, heightScale)
        scale = widthScale
    }

    // MARK: Geometry

    static let margin: CGFloat = 24
    static let gutter: CGFloat = 12
    static let columnWidth: CGFloat = 136
    static let footer: CGFloat = 16
    /// The part of the printed page that's shown: the header and the items, with room left of the
    /// question numbers for a ✓ or ✗ (the corner codes are painted out).
    static let crop = CGRect(x: 32, y: 24, width: 564 - 32, height: 714 - 24)

    let fonts: TestPageArt.Fonts
    /// 1.3 for large print.
    let noteScale: CGFloat
    /// The score and sections band on page 1.
    let band: CGFloat
    /// Printed page to sheet: page 1 may be a little smaller, to make room for the score.
    let scale: CGFloat
    let firstScale: CGFloat

    func scale(page index: Int) -> CGFloat { index == 0 ? firstScale : scale }

    /// Where the printed page sits on sheet page `index` (0-based).
    func paperRect(page index: Int) -> CGRect {
        let s = scale(page: index)
        return CGRect(x: Self.margin, y: Self.margin + (index == 0 ? band : 0), width: Self.crop.width * s, height: Self.crop.height * s)
    }

    func toSheet(_ p: CGPoint, paper: CGRect) -> CGPoint {
        let s = paper.width / Self.crop.width
        return CGPoint(x: paper.minX + (p.x - Self.crop.minX) * s, y: paper.minY + (p.y - Self.crop.minY) * s)
    }

    // MARK: Drawing

    /// Draws sheet page `index` (0-based) into a top-down context the size of `pageSize`.
    public func draw(page index: Int, image: AnswerImage, in ctx: CGContext) throws {
        guard let page = layout.page(index + 1) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: Self.pageSize))
        if index == 0 { drawBand(ctx) }

        let paper = paperRect(page: index)
        ctx.saveGState()
        ctx.clip(to: paper)
        ctx.translateBy(x: paper.minX, y: paper.minY)
        ctx.scaleBy(x: scale(page: index), y: scale(page: index))
        ctx.translateBy(x: -Self.crop.minX, y: -Self.crop.minY)
        let number = min(max(test.number ?? 1, TestPageID.numbers.lowerBound), TestPageID.numbers.upperBound)
        try TestPageArt.draw(page: page, of: layout, testNumber: number, card: nil, period: nil,
                             studentName: studentName, className: className, in: ctx)
        // Not for scanning: no corner codes.
        ctx.setFillColor(gray: 1, alpha: 1)
        for corner in TestLayout.Corner.allCases {
            ctx.fill(TestLayout.codeRect(corner).insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone))
        }
        for region in page.regions { drawAnswer(region, image: image, ctx: ctx) }
        ctx.restoreGState()

        // A hairline round the paper.
        ctx.setStrokeColor(TestPageArt.Palette.border)
        ctx.setLineWidth(0.75)
        ctx.stroke(paper.insetBy(dx: -0.5, dy: -0.5))

        drawNotes(page, paper: paper, ctx: ctx)

        let foot = [studentName, test.name.isEmpty ? nil : test.name, "Page \(index + 1) of \(pageCount)"]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let f = fonts.text(8, bold: false)
        let w = min(TestPageArt.width(foot, font: f), Self.pageSize.width - 2 * Self.margin)
        TestPageArt.drawText(foot, font: f, color: TestPageArt.Palette.faint,
                             at: CGPoint(x: (Self.pageSize.width - w) / 2, y: Self.pageSize.height - Self.margin - 10), boxHeight: 12,
                             maxWidth: Self.pageSize.width - 2 * Self.margin, ctx: ctx)
    }

    /// A sheet page as a white RGB bitmap at `scale` pixels per point (for previews and tests).
    public func render(page index: Int, scale px: CGFloat = 2, image: AnswerImage) throws -> CGImage? {
        let w = Int(Self.pageSize.width * px), h = Int(Self.pageSize.height * px)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: px, y: -px)
        try draw(page: index, image: image, in: ctx)
        return ctx.makeImage()
    }

    /// Every page as a US Letter PDF.
    public func writePDF(to url: URL, title: String, image: AnswerImage) throws {
        var box = CGRect(origin: .zero, size: Self.pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for i in 0..<pageCount {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: Self.pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
            do { try draw(page: i, image: image, in: ctx) } catch {
                ctx.restoreGState(); ctx.endPDFPage(); ctx.closePDF()
                throw error
            }
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    // MARK: Answers on the page (page coordinates)

    func response(_ itemId: UUID) -> ItemResponse? { submission?.responses[itemId] }
    func item(_ id: UUID) -> TestItem? { test.items.first { $0.id == id } }

    func partCount(_ itemId: UUID) -> Int {
        layout.pages.reduce(0) { n, p in n + p.regions.filter { $0.itemId == itemId }.count }
    }

    private func drawAnswer(_ region: TestLayout.Region, image: AnswerImage, ctx: CGContext) {
        guard let item = item(region.itemId) else { return }
        let r = response(item.id)
        let P = TestPageArt.Palette.self

        // ✓ or ✗ left of the question number, never colour alone.
        if region.part == 0, let pts = r?.points {
            let mark: (String, CGColor)? = pts >= item.points && item.points > 0 ? ("✓", P.right) : pts <= 0 ? ("✗", P.wrong) : nil
            if let (s, c) = mark {
                TestPageArt.drawCentered(s, font: TestPageArt.systemFont(13, bold: true), color: c,
                                         center: CGPoint(x: 43, y: region.frame.minY + layout.metrics.lineHeight / 2), ctx: ctx)
            }
        }

        if item.kind.isBubbled {
            guard submission != nil else { return }
            for b in region.bubbles {
                let chosen = r?.choice == b.option
                let isKey = item.correct == b.option
                if chosen {
                    ctx.setFillColor(isKey ? P.right : P.wrong)
                    ctx.fillEllipse(in: b.rect.insetBy(dx: -0.5, dy: -0.5))
                    TestPageArt.drawCentered(b.label, font: TestPageArt.displayFont(b.radius), color: CGColor(gray: 1, alpha: 1), center: b.center, ctx: ctx)
                } else if isKey {
                    // The right answer, ringed, when they didn't choose it.
                    ctx.setStrokeColor(P.right)
                    ctx.setLineWidth(max(1.4, b.radius / 5))
                    ctx.strokeEllipse(in: b.rect.insetBy(dx: -b.radius * 0.32, dy: -b.radius * 0.32))
                }
            }
            return
        }

        guard let box = region.answerRect else { return }
        let path = CGPath(roundedRect: box.insetBy(dx: 0.8, dy: 0.8), cornerWidth: 6, cornerHeight: 6, transform: nil)
        if let img = image(item.id, region.part, partCount(item.id)) {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(box)
            let iw = CGFloat(img.width), ih = CGFloat(img.height)
            let s = min(box.width / iw, box.height / ih)
            let dest = CGRect(x: box.minX + (box.width - iw * s) / 2, y: box.minY + (box.height - ih * s) / 2, width: iw * s, height: ih * s)
            ctx.interpolationQuality = .high
            ctx.translateBy(x: dest.minX, y: dest.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(origin: .zero, size: dest.size))
            ctx.restoreGState()
            ctx.setStrokeColor(P.border)
            ctx.setLineWidth(0.9)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.strokePath()
        } else if submission != nil {
            let text = r?.image != nil ? "The scan of this answer is on another device" : "No scan of this answer"
            let f = fonts.text(9 * noteScale, bold: false)
            let w = min(TestPageArt.width(text, font: f), box.width - 16)
            TestPageArt.drawText(text, font: f, color: P.faint, at: CGPoint(x: box.midX - w / 2, y: box.minY + 4), boxHeight: min(box.height - 8, 20),
                                 maxWidth: box.width - 16, ctx: ctx)
        }
    }

    // MARK: Notes beside the page (sheet coordinates)

    private func drawNotes(_ page: TestLayout.Page, paper: CGRect, ctx: CGContext) {
        let x = paper.maxX + Self.gutter
        let bottom = Self.pageSize.height - Self.margin - Self.footer
        // One note per question, beside where it starts (continued answers are noted where they begin).
        let regions = page.regions.filter { $0.part == 0 }
        var notes: [(region: TestLayout.Region, y: CGFloat, h: CGFloat)] = regions.map { reg in
            (reg, toSheet(CGPoint(x: 0, y: reg.frame.minY), paper: paper).y, note(reg, x: x, y: 0, ctx: nil))
        }
        // Push down past the note above, then back up if the last ones run off the page.
        for i in notes.indices where i > 0 {
            notes[i].y = max(notes[i].y, notes[i - 1].y + notes[i - 1].h + 8)
        }
        var limit = bottom
        for i in notes.indices.reversed() {
            notes[i].y = max(paper.minY, min(notes[i].y, limit - notes[i].h))
            limit = notes[i].y - 8
        }
        for n in notes {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: x - 2, y: n.y - 2, width: Self.pageSize.width - Self.margin - x + 4, height: max(0, bottom - n.y + 2)))
            note(n.region, x: x, y: n.y, ctx: ctx)
            ctx.restoreGState()
        }
    }

    /// Lays out (and with a context, draws) one question's note; returns its height.
    @discardableResult
    private func note(_ region: TestLayout.Region, x: CGFloat, y top: CGFloat, ctx: CGContext?) -> CGFloat {
        guard let item = item(region.itemId) else { return 0 }
        let P = TestPageArt.Palette.self
        let k = noteScale
        let r = response(item.id)
        // The column runs from beside the page to the right margin.
        let w = Self.pageSize.width - Self.margin - x
        var y = top

        // The number tile and the points.
        let tileH = 15 * k
        let numberText = "\(region.number)"
        let numberFont = TestPageArt.displayFont(9.5 * k)
        let tileW = max(tileH * 1.15, TestPageArt.width(numberText, font: numberFont) + 7)
        let tile = CGRect(x: x, y: y, width: tileW, height: tileH)
        let (status, color) = statusText(item, r)
        if let ctx {
            ctx.setFillColor(P.ink)
            ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 4 * k, cornerHeight: 4 * k, transform: nil))
            ctx.fillPath()
            TestPageArt.drawCentered(numberText, font: numberFont, color: CGColor(gray: 1, alpha: 1), center: CGPoint(x: tile.midX, y: tile.midY), ctx: ctx)
            TestPageArt.drawText(status, font: fonts.text(9.5 * k, bold: true), color: color, at: CGPoint(x: tile.maxX + 6, y: y), boxHeight: tileH,
                                 maxWidth: w - tileW - 6, ctx: ctx)
        }
        y += tileH + 4

        func para(_ s: String, size: CGFloat, bold: Bool = false, color: CGColor, indent: CGFloat = 0) {
            let f = fonts.text(size * k, bold: bold)
            y += SheetText.draw(s, font: f, color: color, x: x + indent, y: y, width: w - indent, ctx: ctx) + 2
        }

        if item.kind.isBubbled {
            if let r, submission != nil {
                let key = item.correct.map { TestLayout.labels(for: item)[markSheetSafe: $0] ?? "?" }
                if let c = r.choice, c != item.correct {
                    para("Chose \(TestLayout.labels(for: item)[markSheetSafe: c] ?? "?")" + (key.map { " · answer \($0)" } ?? ""), size: 8.5, color: P.muted)
                } else if r.choice == nil, let key {
                    para("Answer \(key)", size: 8.5, color: P.muted)
                }
            }
            if r?.needsReview == true { para("⚑ Bubbles to check", size: 8.5, color: P.wrong) }
        }
        if !item.rubric.isEmpty, let r, !r.rubricPoints.isEmpty {
            for c in item.rubric {
                let given = r.rubricPoints[c.id]
                let level = c.level(for: given).flatMap { c.levelNames.isEmpty ? nil : c.levelLabel($0) }
                let ptsText = "\(given.map(formatPoints) ?? "–")/\(formatPoints(c.maxPoints))"
                let pf = fonts.text(8.5 * k, bold: true)
                let pw = TestPageArt.width(ptsText, font: pf)
                let name = (c.name.isEmpty ? "Criterion" : c.name) + (level.map { " · \($0)" } ?? "")
                let h = SheetText.draw(name, font: fonts.text(8.5 * k, bold: false), color: P.ink, x: x, y: y, width: w - pw - 6, ctx: ctx)
                if let ctx {
                    TestPageArt.drawText(ptsText, font: pf, color: P.ink, at: CGPoint(x: x + w - pw, y: y), boxHeight: SheetText.lineHeight(fonts.text(8.5 * k, bold: false)), ctx: ctx)
                }
                y += h + 2
            }
        }
        if r?.flagged == true { para("⚑ Flagged for a second look", size: 8.5, color: P.wrong) }
        if let comment = r?.comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
            // The teacher's words, in a soft teal note.
            y += 2
            let f = fonts.text(9 * k, bold: false)
            let pad: CGFloat = 6
            let h = SheetText.draw(comment, font: f, color: P.ink, x: x + pad, y: y + pad, width: w - 2 * pad, ctx: nil)
            let rect = CGRect(x: x, y: y, width: w, height: h + 2 * pad)
            if let ctx {
                ctx.setFillColor(P.accentSoft)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil))
                ctx.fillPath()
                ctx.setFillColor(P.teal)
                ctx.fill(CGRect(x: x, y: y + 3, width: 2, height: rect.height - 6))
                SheetText.draw(comment, font: f, color: P.ink, x: x + pad, y: y + pad, width: w - 2 * pad, ctx: ctx)
            }
            y += rect.height + 2
        }
        if let r, let transcript = r.transcript, let marks = r.notes, !marks.isEmpty {
            y += 4
            y += Self.transcriptNotes(marks, transcript: transcript, fonts: fonts, k: k, x: x, y: y, width: w, ctx: ctx)
        }
        if includeKey { y += key(item, x: x, y: y, width: w, ctx: ctx) }
        return y - top
    }

    /// The key for a question, small and muted: what earns the points.
    private func key(_ item: TestItem, x: CGFloat, y top: CGFloat, width w: CGFloat, ctx: CGContext?) -> CGFloat {
        let k = noteScale
        var lines = [(String, Int)]()
        switch item.kind {
        case .multipleChoice, .trueFalse:
            // Shown above when they missed it; say it once when they left it or got it right without a scan.
            if submission == nil, let c = item.correct, let l = TestLayout.labels(for: item)[markSheetSafe: c] { lines.append(("Answer: \(l)", 2)) }
        case .fillInBlank, .shortAnswer, .essay:
            let accepted = item.acceptedAnswers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !accepted.isEmpty { lines.append(((accepted.count == 1 ? "Answer: " : "Answers: ") + accepted.joined(separator: " / "), 3)) }
            if let m = item.modelAnswer?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { lines.append(("Model answer: " + m, 8)) }
        }
        guard !lines.isEmpty else { return 0 }
        var y = top + 3
        for (text, max) in lines {
            y += SheetText.draw(text, font: fonts.text(8 * k, bold: false), color: TestPageArt.Palette.muted, x: x, y: y, width: w, maxLines: max, ctx: ctx) + 1
        }
        return y - top
    }

    /// The teacher's comments and corrections on a written answer's transcript: the marked words
    /// (struck through for a correction) and what the teacher wrote. Returns the height.
    @discardableResult
    static func transcriptNotes(_ marks: [AnswerNote], transcript: String, fonts: TestPageArt.Fonts, k: CGFloat,
                                x: CGFloat, y top: CGFloat, width w: CGFloat, ctx: CGContext?) -> CGFloat {
        let P = TestPageArt.Palette.self
        var y = top
        for n in marks.sorted(by: { $0.location < $1.location }) {
            let quote = n.quote(in: transcript).trimmingCharacters(in: .whitespacesAndNewlines)
            let start = y
            let inset: CGFloat = 7
            let qf = fonts.text(8 * k, bold: false)
            switch n.kind {
            case .correction where n.length == 0:
                // An insertion: where it goes (the words before it), then what to add.
                let context = n.insertionContext(in: transcript)
                y += SheetText.drawLine(context.isEmpty ? "at the start" : "after “" + context + "”", font: qf, color: P.muted,
                                        x: x + inset, y: y, maxWidth: w - inset, strike: false, ctx: ctx)
                let add = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
                y += SheetText.draw("^ add " + (add.isEmpty ? "a space" : "“" + add + "”"), font: fonts.text(8.5 * k, bold: true),
                                    color: P.ink, x: x + inset, y: y, width: w - inset, maxLines: 4, ctx: ctx)
            case .correction:
                if !quote.isEmpty {
                    y += SheetText.drawLine(quote, font: qf, color: P.wrong, x: x + inset, y: y, maxWidth: w - inset, strike: true, ctx: ctx)
                }
                let fix = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
                y += SheetText.draw(fix.isEmpty ? "→ leave this out" : "→ " + fix, font: fonts.text(8.5 * k, bold: true), color: P.ink,
                                    x: x + inset, y: y, width: w - inset, maxLines: 4, ctx: ctx)
            case .comment:
                if !quote.isEmpty {
                    y += SheetText.drawLine("“" + quote + "”", font: qf, color: P.muted, x: x + inset, y: y, maxWidth: w - inset, strike: false, ctx: ctx)
                }
                y += SheetText.draw(n.text, font: fonts.text(8.5 * k, bold: false), color: P.ink, x: x + inset, y: y, width: w - inset, maxLines: 6, ctx: ctx)
            }
            if let ctx {
                // A thin bar ties the words to the remark: orange for a correction, teal for a comment.
                ctx.setFillColor(n.kind == .correction ? P.wrong : P.teal)
                ctx.fill(CGRect(x: x + 1, y: start + 2, width: 1.5, height: max(4, y - start - 4)))
            }
            y += 4
        }
        return y - top
    }

    /// "✓ 2 / 2 pts", "✗ 0 / 1 pt", "1.5 / 3 pts", "Not graded yet".
    func statusText(_ item: TestItem, _ r: ItemResponse?) -> (String, CGColor) {
        let P = TestPageArt.Palette.self
        let max = formatPoints(item.points), unit = max == "1" ? "pt" : "pts"
        guard submission != nil else { return ("\(max) \(unit)", P.muted) }
        if item.kind.isBubbled {
            guard let r else { return ("Not scanned", P.muted) }
            guard r.choice != nil else { return ("No answer · 0 / \(max)", P.wrong) }
            if r.points == nil { return ("Not scored yet", P.muted) }
        } else if r?.points == nil {
            return (r?.image == nil ? "Not scanned" : "Not graded yet", P.muted)
        }
        let pts = r?.points ?? 0
        let text = "\(formatPoints(pts)) / \(max) \(unit)"
        if pts >= item.points && item.points > 0 { return ("✓ " + text, P.right) }
        if pts <= 0 { return ("✗ " + text, P.wrong) }
        return (text, P.ink)
    }

    // MARK: The score band (page 1)

    /// Points per section: a run of questions of the same kind, as the printed test heads them.
    public struct SectionScore: Hashable, Sendable {
        public var kind: TestItemKind
        public var points: Double
        public var max: Double
        /// Every question in it has a score.
        public var graded: Bool
    }

    public static func sections(_ test: PaperTest, _ s: TestSubmission?) -> [SectionScore] {
        var out = [SectionScore]()
        for item in test.items {
            let p = s?.responses[item.id]?.points
            if let last = out.last, last.kind == item.kind {
                out[out.count - 1].points += p ?? 0
                out[out.count - 1].max += item.points
                out[out.count - 1].graded = last.graded && p != nil
            } else {
                out.append(SectionScore(kind: item.kind, points: p ?? 0, max: item.points, graded: p != nil))
            }
        }
        return out
    }

    /// A chip: "MULTIPLE CHOICE  8 / 10" on one line.
    static let chipHeight: CGFloat = 24

    static func chipLabelWidth(_ s: SectionScore, fonts: TestPageArt.Fonts, k: CGFloat) -> CGFloat {
        TestPageArt.width(s.kind.name.uppercased(), font: fonts.text(7.5 * k, bold: true))
    }

    static func chipWidth(_ s: SectionScore, fonts: TestPageArt.Fonts, k: CGFloat) -> CGFloat {
        chipLabelWidth(s, fonts: fonts, k: k) + 8 * k + TestPageArt.width(chipValue(s), font: TestPageArt.displayFont(12 * k)) + 20
    }

    static func chipValue(_ s: SectionScore) -> String { "\(formatPoints(s.points)) / \(formatPoints(s.max))" }

    /// Section chips flow in rows right of the score.
    static func chipRows(_ secs: [SectionScore], width: CGFloat, fonts: TestPageArt.Fonts, k: CGFloat) -> [[(SectionScore, CGFloat)]] {
        var rows = [[(SectionScore, CGFloat)]](), x: CGFloat = 0
        for s in secs {
            let w = min(chipWidth(s, fonts: fonts, k: k), width)
            if rows.isEmpty || x + w > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((s, w))
            x += w + 6
        }
        return rows
    }

    static let scoreBlockWidth: CGFloat = 150

    static func bandHeight(test: PaperTest, submission: TestSubmission?, fonts: TestPageArt.Fonts, k: CGFloat) -> CGFloat {
        let chipsWidth = pageSize.width - 2 * margin - scoreBlockWidth
        let rows = chipRows(sections(test, submission), width: chipsWidth, fonts: fonts, k: k).count
        let chips = CGFloat(rows) * (chipHeight * k) + CGFloat(max(0, rows - 1)) * 6
        return 40 * k + max(64 * k, chips) + 16
    }

    private func drawBand(_ ctx: CGContext) {
        let P = TestPageArt.Palette.self
        let k = noteScale
        let left = Self.margin, right = Self.pageSize.width - Self.margin
        var y = Self.margin
        TestPageArt.drawMark(in: CGRect(x: left, y: y + 1, width: 20, height: 20), ctx: ctx)
        let titleFont = layout.style.dyslexicFont ? fonts.text(15 * k, bold: true) : TestPageArt.displayFont(16 * k)
        let caption = "Marked paper"
        let cf = fonts.text(9 * k, bold: false)
        let cw = TestPageArt.width(caption, font: cf)
        TestPageArt.drawText(test.name.isEmpty ? "Test" : test.name, font: titleFont, color: P.ink, at: CGPoint(x: left + 28, y: y), boxHeight: 22,
                             maxWidth: right - left - 28 - cw - 16, ctx: ctx)
        TestPageArt.drawText(caption, font: cf, color: P.muted, at: CGPoint(x: right - cw, y: y), boxHeight: 22, ctx: ctx)
        y += 24 * k
        let who = [studentName, className].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if !who.isEmpty {
            TestPageArt.drawText(who, font: fonts.text(10.5 * k, bold: false), color: P.muted, at: CGPoint(x: left + 28, y: y - 2), boxHeight: 14 * k,
                                 maxWidth: right - left - 28, ctx: ctx)
        }
        y = Self.margin + 40 * k

        // The score: "17 / 24", the percent, and whether anything is still to grade.
        let total = test.totalPoints
        let score = submission?.score(on: test)
        let big = TestPageArt.displayFont(30 * k), mid = TestPageArt.displayFont(16 * k)
        let pts = score.map { formatPoints($0.points) } ?? "–"
        let bw = TestPageArt.drawText(pts, font: big, color: P.ink, at: CGPoint(x: left, y: y), boxHeight: 34 * k, ctx: ctx)
        TestPageArt.drawText(" / \(formatPoints(total))", font: mid, color: P.muted, at: CGPoint(x: left + bw, y: y + 6 * k), boxHeight: 26 * k, ctx: ctx)
        var detail: String
        if let score, total > 0 {
            detail = "\(Int((score.points / total * 100).rounded()))%"
            let left = TestResults.leftToGrade(test, submission)
            if !score.graded { detail += " so far · \(left) to grade" }
        } else {
            detail = submission == nil ? "Not scanned yet" : "No points yet"
        }
        TestPageArt.drawText(detail, font: fonts.text(10 * k, bold: true), color: P.muted, at: CGPoint(x: left, y: y + 36 * k), boxHeight: 14 * k,
                             maxWidth: Self.scoreBlockWidth - 10, ctx: ctx)
        if let gradeLine, !gradeLine.isEmpty {
            TestPageArt.drawText(gradeLine, font: fonts.text(10 * k, bold: true), color: P.teal, at: CGPoint(x: left, y: y + 50 * k), boxHeight: 14 * k,
                                 maxWidth: Self.scoreBlockWidth - 10, ctx: ctx)
        }

        // Points per section.
        let chipsX = left + Self.scoreBlockWidth
        var cy = y
        for row in Self.chipRows(Self.sections(test, submission), width: right - chipsX, fonts: fonts, k: k) {
            var cx = chipsX
            for (s, w) in row {
                let rect = CGRect(x: cx, y: cy, width: w, height: Self.chipHeight * k)
                ctx.setFillColor(P.wash)
                let radius = rect.height / 2
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
                ctx.setStrokeColor(P.hairline)
                ctx.setLineWidth(0.75)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
                let lw = TestPageArt.drawText(s.kind.name.uppercased(), font: fonts.text(7.5 * k, bold: true), color: P.muted,
                                              at: CGPoint(x: cx + 10, y: cy), boxHeight: Self.chipHeight * k, maxWidth: w * 0.6, ctx: ctx)
                TestPageArt.drawText(Self.chipValue(s), font: TestPageArt.displayFont(12 * k), color: P.ink, at: CGPoint(x: cx + 10 + lw + 8 * k, y: cy),
                                     boxHeight: Self.chipHeight * k, maxWidth: max(10, w - 20 - lw - 8 * k), ctx: ctx)
                cx += w + 6
            }
            cy += Self.chipHeight * k + 6
        }

        ctx.setStrokeColor(P.hairline)
        ctx.setLineWidth(1)
        let ruleY = Self.margin + band - 8
        ctx.move(to: CGPoint(x: left, y: ruleY))
        ctx.addLine(to: CGPoint(x: right, y: ruleY))
        ctx.strokePath()
    }

    // MARK: Long answers

    /// One part of an answer that runs over several pages, cut from the picture of all its parts stacked top to
    /// bottom (used when the parts aren't stored separately). `heights` are the parts' answer boxes, in order.
    public static func slice(_ stacked: CGImage, part: Int, heights: [CGFloat]) -> CGImage? {
        let total = heights.reduce(0, +)
        guard heights.indices.contains(part), total > 0 else { return nil }
        let before = heights[..<part].reduce(0, +)
        let h = CGFloat(stacked.height)
        let top = (h * before / total).rounded(), bottom = (h * (before + heights[part]) / total).rounded()
        guard bottom > top else { return nil }
        return stacked.cropping(to: CGRect(x: 0, y: top, width: CGFloat(stacked.width), height: bottom - top))
    }

    /// The heights of an item's answer boxes, part by part.
    public func partHeights(_ itemId: UUID) -> [CGFloat] {
        layout.pages.flatMap { $0.regions.filter { $0.itemId == itemId }.sorted { $0.part < $1.part }.compactMap { $0.answerRect?.height } }
    }
}

extension TestPageArt.Palette {
    /// #1F8F5A, with a ✓.
    static let right = CGColor(srgbRed: 0.122, green: 0.561, blue: 0.353, alpha: 1)
    /// #C86A2E, orange not red.
    static let wrong = CGColor(srgbRed: 0.784, green: 0.416, blue: 0.180, alpha: 1)
    /// #E9F3F3
    static let accentSoft = CGColor(srgbRed: 0.914, green: 0.953, blue: 0.953, alpha: 1)
    /// #9CCACA
    static let accentLine = CGColor(srgbRed: 0.612, green: 0.792, blue: 0.792, alpha: 1)
}

private extension Array {
    subscript(markSheetSafe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Wrapped text in a top-down context.
enum SheetText {
    static func attributed(_ s: String, font: CTFont, color: CGColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
    }

    /// A comfortable line for the font (OpenDyslexic's deep descent needs more).
    static func lineHeight(_ font: CTFont) -> CGFloat {
        let size = CTFontGetSize(font)
        return (size * (CTFontCopyFamilyName(font) as String == "OpenDyslexic" ? 1.5 : 1.3)).rounded(.up)
    }

    /// The wrapped lines, each with the text from its start to the end of its paragraph (for cutting short).
    static func lines(_ s: String, font: CTFont, color: CGColor, width: CGFloat) -> [(line: CTLine, rest: String)] {
        var out = [(line: CTLine, rest: String)]()
        for paragraph in s.components(separatedBy: .newlines) {
            let text = paragraph.isEmpty ? " " : paragraph
            let str = attributed(text, font: font, color: color)
            let ts = CTTypesetterCreateWithAttributedString(str)
            var start = 0
            while start < str.length {
                var n = CTTypesetterSuggestLineBreak(ts, start, Double(max(10, width)))
                if n <= 0 { n = 1 }
                out.append((CTTypesetterCreateLine(ts, CFRange(location: start, length: n)), (text as NSString).substring(from: start)))
                start += n
            }
        }
        return out
    }

    /// One line, cut short with an ellipsis if it's too wide, optionally struck through; returns its height.
    @discardableResult
    static func drawLine(_ s: String, font: CTFont, color: CGColor, x: CGFloat, y: CGFloat, maxWidth: CGFloat, strike: Bool, ctx: CGContext?) -> CGFloat {
        let flat = s.replacingOccurrences(of: "\n", with: " ")
        let full = CTLineCreateWithAttributedString(attributed(flat, font: font, color: color))
        let token = CTLineCreateWithAttributedString(attributed("…", font: font, color: color))
        let line = CTLineCreateTruncatedLine(full, Double(maxWidth), .end, token) ?? full
        let lh = lineHeight(font)
        if let ctx {
            let cap = CTFontGetCapHeight(font)
            let baseline = y + lh / 2 + cap / 2
            ctx.saveGState()
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
            if strike {
                let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                ctx.setStrokeColor(color)
                ctx.setLineWidth(max(0.7, CTFontGetSize(font) / 11))
                ctx.move(to: CGPoint(x: x, y: baseline - cap * 0.42))
                ctx.addLine(to: CGPoint(x: x + w, y: baseline - cap * 0.42))
                ctx.strokePath()
            }
        }
        return lh
    }

    /// Draws `s` wrapped to `width` with its top at `y` (or just measures it without a context); returns its height.
    /// With `maxLines`, the last line is cut short with an ellipsis.
    @discardableResult
    static func draw(_ s: String, font: CTFont, color: CGColor, x: CGFloat, y: CGFloat, width: CGFloat, maxLines: Int? = nil,
                     ctx: CGContext?) -> CGFloat {
        let all = lines(s, font: font, color: color, width: width)
        var ls = all.map(\.line)
        if let maxLines, maxLines > 0, all.count > maxLines {
            ls = Array(ls.prefix(maxLines))
            let token = CTLineCreateWithAttributedString(attributed("…", font: font, color: color))
            let rest = CTLineCreateWithAttributedString(attributed(all[maxLines - 1].rest + " …", font: font, color: color))
            ls[maxLines - 1] = CTLineCreateTruncatedLine(rest, Double(width), .end, token) ?? ls[maxLines - 1]
        }
        let lh = lineHeight(font)
        if let ctx {
            let cap = CTFontGetCapHeight(font)
            for (i, l) in ls.enumerated() {
                ctx.saveGState()
                ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                ctx.textPosition = CGPoint(x: x, y: y + CGFloat(i) * lh + lh / 2 + cap / 2)
                CTLineDraw(l, ctx)
                ctx.restoreGState()
            }
        }
        return CGFloat(ls.count) * lh
    }
}
