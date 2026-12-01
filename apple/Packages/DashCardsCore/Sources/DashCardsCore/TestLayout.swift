// Where everything goes on a printed paper test. Pure geometry: the PDF draws
// from it and the scanner reads with it, so both must agree to the point.
//
// Pages are US Letter (612 × 792 pt), y grows downwards. Every page has:
// - a QR code in each corner (0.6 in, inside a 0.4 in margin) that says which
//   test, which student, which page and which corner it is
// - thin timing marks along the left, right and bottom edges
// - a header: the test name, "Name: …" and "Page n of N"
// The items flow down the page in order. Text is wrapped here, with a fixed
// width estimate, so a test always lays out the same way on every device.

import CoreGraphics
import Foundation

// MARK: The code in each corner

/// What a corner QR code says: "DCT1|<test>|<enrollment>|<page>|<corner>".
/// Ids are 16 bytes in base64url without padding (22 characters); page is
/// 1-based; corners are 0 top left, 1 top right, 2 bottom left, 3 bottom right.
public struct TestPageCode: Hashable, Sendable {
    public var testId: UUID
    /// The student's enrollment; `TestPageCode.blank` on an unnamed copy.
    public var enrollmentId: UUID
    public var page: Int
    public var corner: Int

    public static let prefix = "DCT1"
    /// The enrollment printed on a blank (unnamed) copy.
    public static let blank = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    public init(testId: UUID, enrollmentId: UUID, page: Int, corner: Int) {
        self.testId = testId
        self.enrollmentId = enrollmentId
        self.page = page
        self.corner = corner
    }

    public var payload: String {
        "\(Self.prefix)|\(Self.encode(testId))|\(Self.encode(enrollmentId))|\(page)|\(corner)"
    }

    public init?(payload: String) {
        let parts = payload.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0] == Self.prefix,
              let t = Self.decode(parts[1]), let e = Self.decode(parts[2]),
              let p = Int(parts[3]), p >= 1, let c = Int(parts[4]), (0...3).contains(c) else { return nil }
        self.init(testId: t, enrollmentId: e, page: p, corner: c)
    }

    /// The same page of the same student's copy (ignoring which corner).
    public func samePage(as other: TestPageCode) -> Bool {
        testId == other.testId && enrollmentId == other.enrollmentId && page == other.page
    }

    static func encode(_ id: UUID) -> String {
        let u = id.uuid
        let bytes = Data([u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15])
        return bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ s: Substring) -> UUID? {
        guard s.count == 22 else { return nil }
        let b64 = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "=="
        guard let d = Data(base64Encoded: b64), d.count == 16 else { return nil }
        let b = [UInt8](d)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

// MARK: The layout

public struct TestLayout: Sendable {
    /// Width of a string at a font size, bold or not, in points.
    public typealias Measure = @Sendable (_ text: String, _ size: CGFloat, _ bold: Bool) -> CGFloat

    // Fixed page furniture.
    public static let pageSize = CGSize(width: 612, height: 792)
    /// Printers can't reach the edge; nothing is printed outside this (0.4 in).
    public static let margin: CGFloat = 28.8
    /// Side of a corner QR code (0.6 in).
    public static let qrSide: CGFloat = 43.2
    /// Where items go.
    public static let contentRect = CGRect(x: 54, y: 100, width: 504, height: 604)
    /// The header between the top QR codes.
    public static let headerRect = CGRect(x: 86, y: margin, width: 612 - 2 * 86, height: qrSide)

    /// Page n's QR code in a corner (0 top left, 1 top right, 2 bottom left, 3 bottom right).
    public static func qrRect(corner: Int) -> CGRect {
        let x = corner % 2 == 0 ? margin : pageSize.width - margin - qrSide
        let y = corner < 2 ? margin : pageSize.height - margin - qrSide
        return CGRect(x: x, y: y, width: qrSide, height: qrSide)
    }

    public static func qrCenter(corner: Int) -> CGPoint {
        let r = qrRect(corner: corner)
        return CGPoint(x: r.midX, y: r.midY)
    }

    /// Thin timing and registration marks along the left, right and bottom edges.
    public static let timingMarks: [CGRect] = {
        var marks = [CGRect]()
        let top = margin + qrSide + 14, bottom = pageSize.height - margin - qrSide - 14
        var y = top
        while y + 3 <= bottom {
            marks.append(CGRect(x: margin, y: y, width: 7, height: 2.5))
            marks.append(CGRect(x: pageSize.width - margin - 7, y: y, width: 7, height: 2.5))
            y += 18
        }
        let left = margin + qrSide + 14, right = pageSize.width - margin - qrSide - 14
        var x = left
        while x + 3 <= right {
            marks.append(CGRect(x: x, y: pageSize.height - margin - 7, width: 2.5, height: 7))
            x += 18
        }
        return marks
    }()

    // Type sizes and spacing (points).
    public static let promptSize: CGFloat = 11
    public static let optionSize: CGFloat = 10.5
    public static let lineHeight: CGFloat = 15
    public static let bubbleRadius: CGFloat = 8
    /// Space between written lines in a ruled answer box.
    public static let ruleSpacing: CGFloat = 24
    static let numberColumn: CGFloat = 28
    static let itemGap: CGFloat = 18
    static let pointsColumn: CGFloat = 46

    /// One line of text, already wrapped. `origin` is the top left of its line box.
    public struct Line: Hashable, Sendable {
        public enum Style: String, Sendable { case title, instructions, number, prompt, option, points, caption, section }
        public var text: String
        public var origin: CGPoint
        public var size: CGFloat
        public var style: Style
        /// Right-aligned at origin.x + width when set.
        public var alignRightWidth: CGFloat?
    }

    public struct Bubble: Hashable, Sendable {
        public var option: Int
        /// "A"–"D", or "T"/"F".
        public var label: String
        public var center: CGPoint
        public var radius: CGFloat
        public var rect: CGRect { CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius) }
    }

    /// One item's part of one page: its bubbles or its answer box.
    public struct Region: Hashable, Sendable {
        public var itemId: UUID
        /// 1-based, as printed.
        public var number: Int
        public var kind: TestItemKind
        /// Bubbled items: one per option, in option order.
        public var bubbles: [Bubble]
        /// Written items: the box the student writes in.
        public var answerRect: CGRect?
        /// Ruled lines inside the answer box (short answer, essay).
        public var ruledLines: Int
        /// Which part of the answer this is (essays can run over several pages); 0 for most items.
        public var part: Int
        /// The answer goes on onto the next page.
        public var continues: Bool
        /// Everything this item draws on this page (prompt, options, box).
        public var frame: CGRect
    }

    public struct Page: Hashable, Sendable {
        /// 1-based.
        public var number: Int
        public var lines: [Line]
        public var regions: [Region]
        public func region(for itemId: UUID) -> Region? { regions.first { $0.itemId == itemId } }
    }

    public let testId: UUID
    public let pages: [Page]
    /// For the header on page 1.
    public let totalPoints: Double
    public var pageCount: Int { pages.count }

    public func page(_ n: Int) -> Page? { pages.indices.contains(n - 1) ? pages[n - 1] : nil }

    /// Option labels: A, B, C, D for multiple choice; T and F for true or false.
    public static func labels(for item: TestItem) -> [String] {
        if item.kind == .trueFalse { return ["T", "F"] }
        return item.options.indices.map { $0 < 26 ? String(UnicodeScalar(UInt8(65 + $0))) : "?" }
    }

    // MARK: Building

    public init(test: PaperTest, measure: @escaping Measure = TestLayout.estimateWidth) {
        testId = test.id
        totalPoints = test.totalPoints
        var b = Builder(measure: measure)
        b.startPage()
        if !test.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for l in Self.wrap(test.instructions, width: Self.contentRect.width, size: 10.5, bold: false, measure: measure) {
                b.lines.append(Line(text: l, origin: CGPoint(x: Self.contentRect.minX, y: b.y), size: 10.5, style: .instructions))
                b.y += 14
            }
            b.y += 12
        }
        var lastKind: TestItemKind?
        for (i, item) in test.items.enumerated() {
            // A heading where the kind of question changes ("Multiple choice", "Essay"…).
            if item.kind != lastKind { b.section(item.kind.name, before: item) }
            lastKind = item.kind
            b.place(item, number: i + 1)
        }
        b.endPage()
        pages = b.pages.enumerated().map { i, p in
            var p = p
            p.lines.insert(Line(text: "Page \(i + 1) of \(b.pages.count)", origin: CGPoint(x: Self.headerRect.minX, y: Self.headerRect.minY + 2),
                                size: 10, style: .caption, alignRightWidth: Self.headerRect.width), at: 0)
            p.lines.insert(Line(text: Self.truncate(test.name.isEmpty ? "Test" : test.name, width: Self.headerRect.width - 110, size: 15, bold: true, measure: measure),
                                origin: CGPoint(x: Self.headerRect.minX + Self.markSpace, y: Self.headerRect.minY), size: 15, style: .title), at: 0)
            return p
        }
    }

    /// Room left of the title for the DashCards mark.
    public static let markSpace: CGFloat = 26
    /// Where the "Name:" line goes in the header.
    public static let nameOrigin = CGPoint(x: headerRect.minX + markSpace, y: headerRect.minY + 24)

    private struct Builder {
        let measure: Measure
        var pages: [Page] = []
        var lines: [Line] = []
        var regions: [Region] = []
        var y: CGFloat = TestLayout.contentRect.minY
        var bottom: CGFloat { TestLayout.contentRect.maxY }
        var left: CGFloat { TestLayout.contentRect.minX }
        var textX: CGFloat { left + TestLayout.numberColumn }
        var textWidth: CGFloat { TestLayout.contentRect.maxX - textX }
        var isPageEmpty: Bool { lines.isEmpty && regions.isEmpty }

        init(measure: @escaping Measure) { self.measure = measure }

        mutating func startPage() {
            lines = []
            regions = []
            y = TestLayout.contentRect.minY
        }

        mutating func endPage() {
            pages.append(Page(number: pages.count + 1, lines: lines, regions: regions))
        }

        mutating func newPage() {
            endPage()
            startPage()
        }

        /// Prompt lines, with the "___" of a fill-in-the-blank drawn as a longer blank.
        func promptLines(_ item: TestItem) -> [String] {
            var prompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.kind == .fillInBlank { prompt = prompt.replacingOccurrences(of: "___", with: "__________") }
            if prompt.isEmpty { prompt = " " }
            return TestLayout.wrap(prompt, width: textWidth - TestLayout.pointsColumn, size: TestLayout.promptSize, bold: false, measure: measure)
        }

        /// A section heading, kept on the same page as the first question under it.
        mutating func section(_ title: String, before item: TestItem) {
            let first = CGFloat(promptLines(item).count) * TestLayout.lineHeight + 6 + min(answerHeight(item), 4 * TestLayout.ruleSpacing + 8)
            if y + 28 + first > bottom && !isPageEmpty { newPage() }
            lines.append(Line(text: title.uppercased(), origin: CGPoint(x: left, y: y), size: 9, style: .section,
                              alignRightWidth: nil))
            y += 28
        }

        mutating func place(_ item: TestItem, number: Int) {
            var prompt = promptLines(item)
            let promptH = CGFloat(prompt.count) * TestLayout.lineHeight
            let answer = answerHeight(item)
            let total = promptH + 6 + answer
            let fullPage = TestLayout.contentRect.height
            let ruled = item.kind == .shortAnswer || item.kind == .essay

            if y + total > bottom && !isPageEmpty {
                // Long ruled answers may start here and run on, if a few lines fit.
                let room = bottom - y - promptH - 6 - 8
                if !(ruled && total > fullPage && room >= 4 * TestLayout.ruleSpacing) { newPage() }
            }
            // A prompt longer than a page is cut short (with an ellipsis) so the answer still fits.
            let keep = ruled ? min(answer, 3 * TestLayout.ruleSpacing + 8) : answer
            let maxPromptLines = Int((bottom - y - 6 - keep) / TestLayout.lineHeight)
            if prompt.count > max(1, maxPromptLines) {
                prompt = Array(prompt.prefix(max(1, maxPromptLines)))
                prompt[prompt.count - 1] = TestLayout.truncate(prompt[prompt.count - 1] + "…", width: textWidth - TestLayout.pointsColumn,
                                                               size: TestLayout.promptSize, bold: false, measure: measure)
            }

            let top = y
            lines.append(Line(text: "\(number)", origin: CGPoint(x: left, y: y), size: 13, style: .number))
            let pts = item.points == item.points.rounded() ? String(Int(item.points)) : String(format: "%.1f", item.points)
            lines.append(Line(text: "\(pts) \(item.points == 1 ? "pt" : "pts")", origin: CGPoint(x: textX, y: y + 1), size: 9, style: .points,
                              alignRightWidth: textWidth))
            for l in prompt {
                lines.append(Line(text: l, origin: CGPoint(x: textX, y: y), size: TestLayout.promptSize, style: .prompt))
                y += TestLayout.lineHeight
            }
            y += 6

            switch item.kind {
            case .multipleChoice, .trueFalse:
                let (bubbles, optionLines, h) = bubbleRows(item, top: y)
                lines += optionLines
                y += h
                regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: bubbles, answerRect: nil, ruledLines: 0,
                                      part: 0, continues: false, frame: frame(top)))
            case .fillInBlank:
                let rect = CGRect(x: textX, y: y, width: min(textWidth, 300), height: answer)
                y += answer
                regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: [], answerRect: rect, ruledLines: 0,
                                      part: 0, continues: false, frame: frame(top)))
            case .shortAnswer, .essay:
                var remaining = item.answerLines
                var part = 0
                var sectionTop = top
                while remaining > 0 {
                    let fit = max(1, Int((bottom - y - 8) / TestLayout.ruleSpacing))
                    let n = min(fit, remaining)
                    remaining -= n
                    let rect = CGRect(x: textX, y: y, width: textWidth, height: CGFloat(n) * TestLayout.ruleSpacing + 8)
                    y += rect.height
                    regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: [], answerRect: rect, ruledLines: n,
                                          part: part, continues: remaining > 0, frame: frame(sectionTop)))
                    if remaining > 0 {
                        newPage()
                        part += 1
                        sectionTop = y
                        lines.append(Line(text: "\(number) (continued)", origin: CGPoint(x: left, y: y), size: 10, style: .caption))
                        y += TestLayout.lineHeight + 4
                    }
                }
            }
            y += TestLayout.itemGap
        }

        func frame(_ top: CGFloat) -> CGRect {
            CGRect(x: left, y: top, width: TestLayout.contentRect.width, height: y - top)
        }

        func answerHeight(_ item: TestItem) -> CGFloat {
            switch item.kind {
            case .multipleChoice, .trueFalse: bubbleRows(item, top: 0).height
            case .fillInBlank: CGFloat(max(1, item.answerLines)) * 28
            case .shortAnswer, .essay: CGFloat(max(1, item.answerLines)) * TestLayout.ruleSpacing + 8
            }
        }

        /// Bubbles and option text. All on one row when they fit, else one option per row.
        func bubbleRows(_ item: TestItem, top: CGFloat) -> ([Bubble], [Line], height: CGFloat) {
            let r = TestLayout.bubbleRadius
            let labels = TestLayout.labels(for: item)
            let texts = item.kind == .trueFalse ? ["True", "False"] : item.options
            let gapAfterBubble: CGFloat = 7, gapBetween: CGFloat = 22
            let widths = texts.map { measure($0, TestLayout.optionSize, false) }
            let rowWidth = widths.reduce(0) { $0 + 2 * r + gapAfterBubble + $1 } + gapBetween * CGFloat(max(0, texts.count - 1))
            var bubbles = [Bubble](), lines = [Line]()
            if rowWidth <= textWidth {
                var x = textX
                for (i, t) in texts.enumerated() {
                    bubbles.append(Bubble(option: i, label: labels[i], center: CGPoint(x: x + r, y: top + r + 1), radius: r))
                    lines.append(Line(text: t, origin: CGPoint(x: x + 2 * r + gapAfterBubble, y: top + r + 1 - TestLayout.lineHeight / 2),
                                      size: TestLayout.optionSize, style: .option))
                    x += 2 * r + gapAfterBubble + widths[i] + gapBetween
                }
                return (bubbles, lines, 2 * r + 2)
            }
            var y = top
            let optionWidth = textWidth - 2 * r - gapAfterBubble
            for (i, t) in texts.enumerated() {
                let wrapped = TestLayout.wrap(t, width: optionWidth, size: TestLayout.optionSize, bold: false, measure: measure)
                bubbles.append(Bubble(option: i, label: labels[i], center: CGPoint(x: textX + r, y: y + r + 1), radius: r))
                for (j, l) in wrapped.enumerated() {
                    lines.append(Line(text: l, origin: CGPoint(x: textX + 2 * r + gapAfterBubble, y: y + r + 1 - TestLayout.lineHeight / 2 + CGFloat(j) * TestLayout.lineHeight),
                                      size: TestLayout.optionSize, style: .option))
                }
                y += max(2 * r + 2, CGFloat(wrapped.count) * TestLayout.lineHeight + 2) + 6
            }
            return (bubbles, lines, y - top - 6)
        }
    }

    // MARK: Text

    /// A deliberately generous width estimate for the system font, so printed text never runs past where the layout expects.
    public static let estimateWidth: Measure = { text, size, bold in
        var w: CGFloat = 0
        for ch in text {
            let c: CGFloat
            switch ch {
            case "i", "j", "l", ".", ",", ":", ";", "'", "!", "|", "I", "`", "\u{2019}": c = 0.30
            case " ", "f", "t", "r", "(", ")", "[", "]", "-", "\"": c = 0.38
            case "m", "w": c = 0.86
            case "M", "W": c = 0.95
            case "_": c = 0.56
            case "0"..."9": c = 0.60
            case "A"..."Z": c = 0.70
            case "a"..."z": c = 0.58
            default: c = ch.isASCII ? 0.62 : 1.0
            }
            w += c
        }
        return w * size * (bold ? 1.06 : 1)
    }

    /// Greedy word wrap. Words longer than a line are broken.
    public static func wrap(_ text: String, width: CGFloat, size: CGFloat, bold: Bool, measure: Measure) -> [String] {
        var out = [String]()
        for paragraph in text.components(separatedBy: "\n") {
            var line = ""
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
                let candidate = line.isEmpty ? word : line + " " + word
                if measure(candidate, size, bold) <= width {
                    line = candidate
                    continue
                }
                if !line.isEmpty { out.append(line) }
                // Break a word too long for a line.
                var rest = word
                while measure(rest, size, bold) > width && rest.count > 1 {
                    var n = rest.count - 1
                    while n > 1 && measure(String(rest.prefix(n)), size, bold) > width { n -= 1 }
                    out.append(String(rest.prefix(n)))
                    rest = String(rest.dropFirst(n))
                }
                line = rest
            }
            out.append(line)
        }
        return out.isEmpty ? [""] : out
    }

    static func truncate(_ text: String, width: CGFloat, size: CGFloat, bold: Bool, measure: Measure) -> String {
        if measure(text, size, bold) <= width { return text }
        var t = text
        while !t.isEmpty && measure(t + "…", size, bold) > width { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces) + "…"
    }
}
