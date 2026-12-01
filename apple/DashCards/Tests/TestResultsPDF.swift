import CoreGraphics
import CoreText
import Foundation
import DashCardsCore

/// Results sheets as a US Letter PDF: one page per student (more if they need
/// it) with their score on each question, rubric scores and the teacher's comments.
enum TestResultsPDF {
    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let margin: CGFloat = 54

    static func make(test: PaperTest, className: String, rows: [ResultRow], fileName: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).pdf")
        var box = page
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: fileName] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for row in rows {
            var sheet = Sheet(ctx: ctx, test: test, className: className, row: row)
            sheet.draw()
        }
        if rows.isEmpty {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// Lays out one student's sheet top-down, starting a new page when one fills.
    private struct Sheet {
        let ctx: CGContext
        let test: PaperTest
        let className: String
        let row: ResultRow
        var y: CGFloat = 0
        var open = false

        init(ctx: CGContext, test: PaperTest, className: String, row: ResultRow) {
            self.ctx = ctx
            self.test = test
            self.className = className
            self.row = row
        }

        var width: CGFloat { page.width - 2 * margin }

        mutating func draw() {
            newPage(continued: false)
            let total = test.totalPoints
            let score = row.submission?.score(on: test)
            let pts = score?.points ?? 0
            let pct = total > 0 ? " · \(formatPoints((pts / total * 1000).rounded() / 10))%" : ""
            text("\(formatPoints(pts)) / \(formatPoints(total)) points\(pct)", font: bold(22), gray: 0.08)
            if score?.graded != true {
                text(row.submission == nil ? "Not scanned or graded yet." : "Not every question is graded yet.", font: regular(10.5), gray: 0.4)
            }
            y += 8
            rule()
            for (i, item) in test.items.enumerated() { drawItem(i, item) }
            close()
        }

        mutating func drawItem(_ i: Int, _ item: TestItem) {
            let r = row.submission?.responses[item.id]
            let scoreText = "\(r?.points.map(formatPoints) ?? "–") / \(formatPoints(item.points))"
            let prompt = item.prompt.isEmpty ? item.kind.name : item.prompt
            var lines: [(String, CTFont, CGFloat, CGFloat)] = [] // text, font, gray, indent
            if item.kind.isBubbled {
                let yours = r?.choice.map { optionText(item, $0) } ?? (r == nil ? "not scanned" : "blank")
                let key = item.correct.map { optionText(item, $0) } ?? "none"
                lines.append(("Your answer: \(yours) · Right answer: \(key)", regular(9.5), 0.35, 0))
            }
            for c in item.rubric {
                let given = r?.rubricPoints[c.id]
                let level = c.level(for: given).flatMap { c.levelNames.isEmpty ? nil : c.levelLabel($0) }
                let name = c.name.isEmpty ? "Criterion" : c.name
                lines.append(("\(name): \(given.map(formatPoints) ?? "–") / \(formatPoints(c.maxPoints))" + (level.map { " (\($0))" } ?? ""), regular(9.5), 0.3, 12))
            }
            if let comment = r?.comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
                lines.append((comment, italic(10), 0.2, 0))
            }
            // Keep a question's block together when it fits on a page.
            let promptW = width - 90
            let need = measure("\(i + 1). \(prompt)", font: regular(10.5), width: promptW) + lines.reduce(0) { $0 + measure($1.0, font: $1.1, width: promptW - $1.3) + 3 } + 14
            if y + need > page.height - margin { close(); newPage(continued: true) }
            let top = y
            let h = place("\(i + 1). \(prompt)", font: regular(10.5), gray: 0.08, x: margin, width: promptW)
            place(scoreText, font: bold(11), gray: 0.08, x: margin + width - 80, width: 80, alignRight: true)
            y = top + h + 3
            for l in lines {
                y += place(l.0, font: l.1, gray: l.2, x: margin + 14 + l.3, width: promptW - 14 - l.3) + 3
            }
            y += 9
        }

        func optionText(_ item: TestItem, _ i: Int) -> String {
            let letter = optionLetter(item, i)
            return i < item.options.count && item.kind == .multipleChoice ? "\(letter) (\(item.options[i]))" : (i == 0 ? "True" : "False")
        }

        mutating func newPage(continued: Bool) {
            ctx.beginPDFPage(nil)
            open = true
            y = margin
            text(test.displayName + (continued ? " (continued)" : ""), font: bold(16), gray: 0.08)
            let who = ["\(row.name)", className, "card \(row.card)"].filter { !$0.isEmpty }.joined(separator: " · ")
            text(who, font: regular(11), gray: 0.35)
            y += 10
        }

        mutating func close() {
            guard open else { return }
            let foot = "DashCards results sheet"
            place(foot, font: regular(8), gray: 0.6, x: margin, width: width, atY: page.height - margin + 18)
            ctx.endPDFPage()
            open = false
        }

        mutating func text(_ s: String, font: CTFont, gray: CGFloat) {
            y += place(s, font: font, gray: gray, x: margin, width: width) + 4
        }

        mutating func rule() {
            ctx.setStrokeColor(CGColor(gray: 0.8, alpha: 1))
            ctx.setLineWidth(0.75)
            ctx.move(to: CGPoint(x: margin, y: page.height - y))
            ctx.addLine(to: CGPoint(x: page.width - margin, y: page.height - y))
            ctx.strokePath()
            y += 12
        }

        /// Draws wrapped text with its top at `atY` (or the current y), measured from the top of the page; returns its height.
        @discardableResult
        func place(_ s: String, font: CTFont, gray: CGFloat, x: CGFloat, width w: CGFloat, alignRight: Bool = false, atY: CGFloat? = nil) -> CGFloat {
            let str = attributed(s, font: font, gray: gray, alignRight: alignRight)
            let setter = CTFramesetterCreateWithAttributedString(str)
            let h = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: w, height: .greatestFiniteMagnitude), nil).height.rounded(.up)
            let top = atY ?? y
            let rect = CGRect(x: x, y: page.height - top - h - 1, width: w, height: h + 1)
            let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
            CTFrameDraw(frame, ctx)
            return h
        }

        func measure(_ s: String, font: CTFont, width w: CGFloat) -> CGFloat {
            let setter = CTFramesetterCreateWithAttributedString(attributed(s, font: font, gray: 0, alignRight: false))
            return CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: w, height: .greatestFiniteMagnitude), nil).height.rounded(.up)
        }

        func attributed(_ s: String, font: CTFont, gray: CGFloat, alignRight: Bool) -> CFAttributedString {
            var align: CTTextAlignment = alignRight ? .right : .left
            let style = withUnsafeBytes(of: &align) { ptr in
                var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: ptr.baseAddress!)
                return CTParagraphStyleCreate(&setting, 1)
            }
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            ]
            return NSAttributedString(string: s, attributes: attrs) as CFAttributedString
        }

        func regular(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Helvetica" as CFString, size, nil) }
        func bold(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil) }
        func italic(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Helvetica-Oblique" as CFString, size, nil) }
    }
}
