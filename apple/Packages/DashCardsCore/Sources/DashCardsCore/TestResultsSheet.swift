// Results sheets to hand back: a page (or more) per student, in the student's
// print style (large print, OpenDyslexic) and the DashCards look. In a friendly
// order: the score, what they got right, their teacher's comments, then the
// points section by section. No red pen: misses are just points, in ink.

import CoreGraphics
import CoreText
import Foundation

public enum TestResultsSheet {
    public static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 54

    /// Writes every row's sheet into one US Letter PDF. `title` is the test's name as shown.
    public static func write(test: PaperTest, title: String, className: String, rows: [ResultRow], to url: URL) throws {
        var box = CGRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: "\(title) results",
                                                                  kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for row in rows {
            var sheet = Sheet(test: test, title: title, className: className, row: row, ctx: ctx)
            sheet.draw()
        }
        if rows.isEmpty {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    /// One student's sheet, drawn top-down, starting a new page when one fills. With no context it only counts pages.
    struct Sheet {
        let test: PaperTest
        let title: String
        let className: String
        let row: ResultRow
        let ctx: CGContext?
        let fonts: TestPageArt.Fonts
        /// 1.35 for large print, as on their test.
        let k: CGFloat
        var y: CGFloat = 0
        var pages = 0
        var open = false

        init(test: PaperTest, title: String, className: String, row: ResultRow, ctx: CGContext?) {
            self.test = test
            self.title = title
            self.className = row.className ?? className
            self.row = row
            self.ctx = ctx
            fonts = TestPageArt.Fonts(style: row.printStyle)
            k = row.printStyle.largePrint ? 1.35 : 1
        }

        var left: CGFloat { margin }
        var width: CGFloat { pageSize.width - 2 * margin }
        var bottom: CGFloat { pageSize.height - margin }
        typealias P = TestPageArt.Palette

        func response(_ item: TestItem) -> ItemResponse? { row.submission?.responses[item.id] }

        mutating func draw() {
            newPage()
            scoreCard()

            let numbered = Array(test.items.enumerated())
            let right = numbered.filter { _, item in
                guard let p = response(item)?.points else { return false }
                return item.points > 0 && p >= item.points
            }
            let comments = numbered.filter { _, item in
                !(response(item)?.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty || !marks(item).isEmpty
            }

            if !right.isEmpty {
                heading("What you got right")
                for (i, item) in right { rightRow(i + 1, item) }
                y += 10
            }
            if !comments.isEmpty {
                heading("From your teacher")
                for (i, item) in comments { commentBlock(i + 1, item) }
                y += 10
            }
            heading("Points by section")
            for section in sectionRuns() { sectionBlock(section) }
            close()
        }

        // MARK: Pieces

        mutating func newPage() {
            ctx?.beginPDFPage(nil)
            ctx?.saveGState()
            ctx?.translateBy(x: 0, y: pageSize.height)
            ctx?.scaleBy(x: 1, y: -1)
            pages += 1
            open = true
            y = margin
            if let ctx { TestPageArt.drawMark(in: CGRect(x: left, y: y + 1, width: 22, height: 22), ctx: ctx) }
            let titleFont = row.printStyle.dyslexicFont ? fonts.text(17 * k, bold: true) : TestPageArt.displayFont(19 * k)
            let caption = pages > 1 ? "Results (continued)" : "Results"
            let cf = fonts.text(9.5 * k, bold: false)
            let cw = TestPageArt.width(caption, font: cf)
            if let ctx {
                TestPageArt.drawText(title, font: titleFont, color: P.ink, at: CGPoint(x: left + 32, y: y), boxHeight: 24, maxWidth: width - 32 - cw - 16, ctx: ctx)
                TestPageArt.drawText(caption, font: cf, color: P.muted, at: CGPoint(x: left + width - cw, y: y), boxHeight: 24, ctx: ctx)
            }
            y += 24 + 4 * k
            let who = [row.name, className].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            y += SheetText.draw(who, font: fonts.text(11 * k, bold: false), color: P.muted, x: left + 32, y: y, width: width - 32, maxLines: 2, ctx: ctx)
            y += 14
        }

        mutating func close() {
            guard open else { return }
            if let ctx {
                let foot = "DashCards  ·  \(row.name)  ·  page \(pages)"
                let f = fonts.text(8, bold: false)
                let w = min(TestPageArt.width(foot, font: f), width)
                TestPageArt.drawText(foot, font: f, color: P.faint, at: CGPoint(x: (pageSize.width - w) / 2, y: pageSize.height - 34), boxHeight: 12,
                                     maxWidth: width, ctx: ctx)
            }
            ctx?.restoreGState()
            ctx?.endPDFPage()
            open = false
        }

        /// Starts a new page unless `h` more fits.
        mutating func room(_ h: CGFloat) {
            if y + h > bottom - 16 {
                close()
                newPage()
            }
        }

        mutating func scoreCard() {
            let total = test.totalPoints
            let score = row.submission?.score(on: test)
            let h = 74 * k
            let rect = CGRect(x: left, y: y, width: width, height: h)
            if let ctx {
                ctx.setFillColor(P.wash)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
                ctx.fillPath()
                ctx.setStrokeColor(P.hairline)
                ctx.setLineWidth(0.75)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
                ctx.strokePath()
                let pts = score.map { formatPoints($0.points) } ?? "–"
                let x = left + 18
                let bw = TestPageArt.drawText(pts, font: TestPageArt.displayFont(38 * k), color: P.ink, at: CGPoint(x: x, y: y + 10 * k), boxHeight: 40 * k, ctx: ctx)
                TestPageArt.drawText(" / \(formatPoints(total)) points", font: fonts.text(14 * k, bold: false), color: P.muted,
                                     at: CGPoint(x: x + bw, y: y + 20 * k), boxHeight: 26 * k, maxWidth: width * 0.5, ctx: ctx)
                var detail: String
                if let score, total > 0 {
                    detail = "\(Int((score.points / total * 100).rounded()))%"
                    if !score.graded { detail += " so far: some questions aren't graded yet" }
                    if let c = row.curvedPercent { detail += "  ·  curved to \(formatPoints((c * 10).rounded() / 10))%" }
                    if let g = row.grade, score.graded { detail += "  ·  \(g)" }
                } else {
                    detail = row.submission == nil ? "Not marked yet" : "Not graded yet"
                }
                TestPageArt.drawText(detail, font: fonts.text(10.5 * k, bold: true), color: P.muted, at: CGPoint(x: x, y: y + 50 * k), boxHeight: 16 * k,
                                     maxWidth: width - 36, ctx: ctx)
                // Right side: how many questions they got full marks on.
                let full = test.items.filter { item in (response(item)?.points).map { $0 >= item.points && item.points > 0 } ?? false }.count
                let summary = "\(full) of \(test.items.count) questions right"
                let sf = fonts.text(10.5 * k, bold: false)
                let sw = min(TestPageArt.width(summary, font: sf), width * 0.42)
                TestPageArt.drawText(summary, font: sf, color: P.muted, at: CGPoint(x: rect.maxX - 18 - sw, y: y + 20 * k), boxHeight: 26 * k,
                                     maxWidth: width * 0.42, ctx: ctx)
            }
            y += h + 22
        }

        mutating func heading(_ s: String) {
            let f = fonts.text(9 * k, bold: true)
            room(20 * k + 30 * k)
            if let ctx {
                let w = TestPageArt.drawText(s.uppercased(), font: f, color: P.teal, at: CGPoint(x: left, y: y), boxHeight: 14 * k, ctx: ctx)
                ctx.setStrokeColor(P.hairline)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: left + w + 10, y: y + 7 * k))
                ctx.addLine(to: CGPoint(x: left + width, y: y + 7 * k))
                ctx.strokePath()
            }
            y += 14 * k + 10
        }

        func tileWidth(_ n: Int) -> CGFloat { max(16 * k * 1.15, TestPageArt.width("\(n)", font: TestPageArt.displayFont(10 * k)) + 8) }

        /// The question's number in a small ink tile, like on the test.
        func tile(_ n: Int, at p: CGPoint) -> CGFloat {
            let h = 16 * k
            let f = TestPageArt.displayFont(10 * k)
            let w = max(h * 1.15, TestPageArt.width("\(n)", font: f) + 8)
            if let ctx {
                let r = CGRect(x: p.x, y: p.y, width: w, height: h)
                ctx.setFillColor(P.ink)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4 * k, cornerHeight: 4 * k, transform: nil))
                ctx.fillPath()
                TestPageArt.drawCentered("\(n)", font: f, color: CGColor(gray: 1, alpha: 1), center: CGPoint(x: r.midX, y: r.midY), ctx: ctx)
            }
            return w
        }

        func prompt(_ item: TestItem) -> String {
            let p = RichText.plain(item.prompt).trimmingCharacters(in: .whitespacesAndNewlines)
            return p.isEmpty ? item.kind.name : p
        }

        func optionText(_ item: TestItem, _ i: Int) -> String {
            let labels = TestLayout.labels(for: item)
            let letter = labels.indices.contains(i) ? labels[i] : "?"
            if item.kind == .trueFalse { return i == 0 ? "True" : "False" }
            return item.options.indices.contains(i) ? "\(letter): \(RichText.plain(item.options[i]))" : letter
        }

        func pointsText(_ p: Double?, of max: Double) -> String { "\(p.map(formatPoints) ?? "–") / \(formatPoints(max))" }

        /// "✓ 3  Which planet…  Mercury        1 / 1".
        mutating func rightRow(_ n: Int, _ item: TestItem) {
            let textFont = fonts.text(10.5 * k, bold: false)
            let lh = SheetText.lineHeight(textFont)
            let ptsFont = fonts.text(10.5 * k, bold: true)
            let pts = pointsText(response(item)?.points, of: item.points)
            let pw = TestPageArt.width(pts, font: ptsFont)
            let x = left + 18 * k
            let tw = tileWidth(n)
            let textX = x + tw + 8
            let textW = width - (textX - left) - pw - 14
            var body = prompt(item)
            if item.kind.isBubbled, let c = response(item)?.choice { body += "  ·  " + optionText(item, c) }
            let h = SheetText.draw(body, font: textFont, color: P.ink, x: textX, y: y, width: textW, maxLines: 2, ctx: nil)
            room(h + 6)
            if let ctx {
                TestPageArt.drawCentered("✓", font: TestPageArt.systemFont(11 * k, bold: true), color: P.right, center: CGPoint(x: left + 6 * k, y: y + lh / 2), ctx: ctx)
                _ = tile(n, at: CGPoint(x: x, y: y + (lh - 16 * k) / 2))
                SheetText.draw(body, font: textFont, color: P.ink, x: textX, y: y, width: textW, maxLines: 2, ctx: ctx)
                TestPageArt.drawText(pts, font: ptsFont, color: P.right, at: CGPoint(x: left + width - pw, y: y), boxHeight: lh, ctx: ctx)
            }
            y += h + 6
        }

        /// The teacher's comments and corrections on the transcript of a written answer.
        func marks(_ item: TestItem) -> [AnswerNote] {
            guard let r = response(item), r.transcript != nil else { return [] }
            return r.notes ?? []
        }

        /// The question, then the teacher's words in a soft teal note, then their marks on the answer's words.
        mutating func commentBlock(_ n: Int, _ item: TestItem) {
            commentNote(n, item)
            let ms = marks(item)
            guard !ms.isEmpty, let transcript = response(item)?.transcript else { return }
            let x = left + tileWidth(n) + 8, w = width - tileWidth(n) - 8
            let h = TestMarkSheet.transcriptNotes(ms, transcript: transcript, fonts: fonts, k: k * 1.15, x: x, y: 0, width: w, ctx: nil)
            if response(item)?.comment?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                // No comment box above: name the question first.
                let promptFont = fonts.text(9.5 * k, bold: false)
                let ph = SheetText.lineHeight(promptFont)
                room(ph + 4 + h)
                if let ctx {
                    _ = tile(n, at: CGPoint(x: left, y: y + (ph - 16 * k) / 2))
                    SheetText.draw(prompt(item), font: promptFont, color: P.muted, x: x, y: y, width: w, maxLines: 1, ctx: ctx)
                }
                y += ph + 4
            } else {
                y -= 4
                room(h)
            }
            TestMarkSheet.transcriptNotes(ms, transcript: transcript, fonts: fonts, k: k * 1.15, x: x, y: y, width: w, ctx: ctx)
            y += h + 10
        }

        mutating func commentNote(_ n: Int, _ item: TestItem) {
            let comment = response(item)?.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !comment.isEmpty else { return }
            let promptFont = fonts.text(9.5 * k, bold: false)
            let commentFont = fonts.text(11 * k, bold: false)
            let lh = SheetText.lineHeight(promptFont)
            let x = left
            let tw = tileWidth(n)
            let ph = SheetText.draw(prompt(item), font: promptFont, color: P.muted, x: x + tw + 8, y: 0, width: width - tw - 8, maxLines: 1, ctx: nil)
            let pad: CGFloat = 10
            let ch = SheetText.draw(comment, font: commentFont, color: P.ink, x: 0, y: 0, width: width - tw - 8 - 2 * pad, ctx: nil)
            room(ph + 4 + ch + 2 * pad + 10)
            if let ctx {
                _ = tile(n, at: CGPoint(x: x, y: y + (lh - 16 * k) / 2))
                SheetText.draw(prompt(item), font: promptFont, color: P.muted, x: x + tw + 8, y: y, width: width - tw - 8, maxLines: 1, ctx: ctx)
                let rect = CGRect(x: x + tw + 8, y: y + ph + 4, width: width - tw - 8, height: ch + 2 * pad)
                ctx.setFillColor(P.accentSoft)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 9, cornerHeight: 9, transform: nil))
                ctx.fillPath()
                ctx.setFillColor(P.teal)
                ctx.fill(CGRect(x: rect.minX, y: rect.minY + 5, width: 2.5, height: rect.height - 10))
                SheetText.draw(comment, font: commentFont, color: P.ink, x: rect.minX + pad, y: rect.minY + pad, width: rect.width - 2 * pad, ctx: ctx)
            }
            y += ph + 4 + ch + 2 * pad + 10
        }

        struct Run { var kind: TestItemKind; var items: [(Int, TestItem)] }

        func sectionRuns() -> [Run] {
            var runs = [Run]()
            for (i, item) in test.items.enumerated() {
                if runs.last?.kind == item.kind { runs[runs.count - 1].items.append((i + 1, item)) } else { runs.append(Run(kind: item.kind, items: [(i + 1, item)])) }
            }
            return runs
        }

        /// "Multiple choice   8 / 10", then a line per question (and per rubric criterion).
        mutating func sectionBlock(_ run: Run) {
            let headFont = fonts.text(11.5 * k, bold: true)
            let hl = SheetText.lineHeight(headFont)
            room(hl + 30 * k)
            let max = run.items.reduce(0) { $0 + $1.1.points }
            let got = run.items.compactMap { response($0.1)?.points }.reduce(0, +)
            let anyScored = run.items.contains { response($0.1)?.points != nil }
            let pts = pointsText(anyScored ? got : nil, of: max)
            if let ctx {
                TestPageArt.drawText(run.kind.name, font: headFont, color: P.ink, at: CGPoint(x: left, y: y), boxHeight: hl, maxWidth: width - 90, ctx: ctx)
                let pf = TestPageArt.displayFont(13 * k)
                let pw = TestPageArt.width(pts, font: pf)
                TestPageArt.drawText(pts, font: pf, color: P.ink, at: CGPoint(x: left + width - pw, y: y), boxHeight: hl, ctx: ctx)
            }
            y += hl + 4
            for (n, item) in run.items { questionLine(n, item) }
            if let ctx {
                ctx.setStrokeColor(P.hairline)
                ctx.setLineWidth(0.75)
                ctx.move(to: CGPoint(x: left, y: y + 4))
                ctx.addLine(to: CGPoint(x: left + width, y: y + 4))
                ctx.strokePath()
            }
            y += 14
        }

        mutating func questionLine(_ n: Int, _ item: TestItem) {
            let r = response(item)
            let textFont = fonts.text(10 * k, bold: false)
            let smallFont = fonts.text(9 * k, bold: false)
            let lh = SheetText.lineHeight(textFont)
            let ptsFont = fonts.text(10 * k, bold: false)
            let pts = pointsText(r?.points, of: item.points)
            let pw = TestPageArt.width(pts, font: ptsFont)
            let x = left + 12 * k
            let tw = tileWidth(n)
            let textX = x + tw + 8
            // A question with a picture shows a small copy of it beside the points, so the student knows which one it was.
            let thumb: CGSize? = item.image.map { _ in CGSize(width: 54 * k, height: 40 * k) }
            let textW = width - (textX - left) - pw - 14 - (thumb.map { $0.width + 10 } ?? 0)

            var detail: String?
            if item.kind.isBubbled, let r {
                let key = item.correct.map { optionText(item, $0) }
                if let c = r.choice, c != item.correct {
                    detail = "You chose \(optionText(item, c))" + (key.map { ".  The answer is \($0)." } ?? ".")
                } else if r.choice == nil, let key {
                    detail = "No answer.  The answer is \(key)."
                }
            }
            var criteria: [(String, String)] = []
            if !item.rubric.isEmpty, let r, !r.rubricPoints.isEmpty {
                for c in item.rubric {
                    let given = r.rubricPoints[c.id]
                    let level = c.level(for: given).flatMap { c.levelNames.isEmpty ? nil : c.levelLabel($0) }
                    criteria.append(((c.name.isEmpty ? "Criterion" : c.name) + (level.map { ": \($0)" } ?? ""), pointsText(given, of: c.maxPoints)))
                }
            }
            let ph = SheetText.draw(prompt(item), font: textFont, color: P.ink, x: textX, y: 0, width: textW, maxLines: 2, ctx: nil)
            let dh = detail.map { SheetText.draw($0, font: smallFont, color: P.muted, x: textX, y: 0, width: textW, maxLines: 2, ctx: nil) + 2 } ?? 0
            let cl = SheetText.lineHeight(smallFont)
            let thumbH = thumb.map { $0.height + 4 } ?? 0
            room(max(ph + dh + CGFloat(criteria.count) * cl, thumbH) + 8)
            let rowTop = y
            if let ctx {
                if let img = item.image, let thumb {
                    TestPageArt.drawThumbnail(img, in: CGRect(x: left + width - pw - 10 - thumb.width, y: y, width: thumb.width, height: thumb.height), ctx: ctx)
                }
                _ = tile(n, at: CGPoint(x: x, y: y + (lh - 16 * k) / 2))
                SheetText.draw(prompt(item), font: textFont, color: P.ink, x: textX, y: y, width: textW, maxLines: 2, ctx: ctx)
                let full = r?.points.map { $0 >= item.points && item.points > 0 } ?? false
                TestPageArt.drawText(pts, font: full ? fonts.text(10 * k, bold: true) : ptsFont, color: full ? P.right : P.ink,
                                     at: CGPoint(x: left + width - pw, y: y), boxHeight: lh, ctx: ctx)
            }
            y += ph
            if let detail {
                y += 2
                SheetText.draw(detail, font: smallFont, color: P.muted, x: textX, y: y, width: textW, maxLines: 2, ctx: ctx)
                y += dh - 2
            }
            for (name, p) in criteria {
                if let ctx {
                    TestPageArt.drawText(name, font: smallFont, color: P.muted, at: CGPoint(x: textX + 10, y: y), boxHeight: cl, maxWidth: textW - 10, ctx: ctx)
                    let w = TestPageArt.width(p, font: smallFont)
                    TestPageArt.drawText(p, font: smallFont, color: P.muted, at: CGPoint(x: left + width - w, y: y), boxHeight: cl, ctx: ctx)
                }
                y += cl
            }
            y = max(y, rowTop + thumbH)
            y += 8
        }
    }

    /// How many pages a student's sheet takes (for tests).
    static func pageCount(test: PaperTest, row: ResultRow) -> Int {
        var s = Sheet(test: test, title: test.name, className: "", row: row, ctx: nil)
        s.draw()
        return s.pages
    }
}
