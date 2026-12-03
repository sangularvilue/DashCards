// Where everything goes on a printed paper test. Pure geometry: the PDF draws
// from it and the scanner reads with it, so both must agree to the point.
//
// Pages are US Letter (612 × 792 pt), y grows downwards. Every page has:
// - a DashCards code in each corner (0.6 in, inside a 0.4 in margin), printed
//   upright: the test's number, the student's card, the class's period and the
//   page number (see TestPageID)
// - a header: the test name, the student's name and "Page n of N"
// The items flow down the page in order. Text is wrapped here, with a fixed
// width estimate, so a test always lays out the same way on every device: the
// scanner rebuilds the layout from the test, the print settings and the
// student's print style, and expects the bubbles exactly where they were printed.

import CoreGraphics
import Foundation

// MARK: The codes in the corners

/// Which page this is, as its four corner codes say. Each is a DashCards card
/// number (1…64), printed upright:
/// top left the test's number in its course, top right the student's card,
/// bottom left the class's period number in the course, bottom right the page.
public struct TestPageID: Hashable, Sendable, CustomStringConvertible {
    /// The test's number in its course (`PaperTest.number`).
    public var testNumber: Int
    /// The student's card (`Enrollment.card`).
    public var card: Int
    /// The class's period number in its course (`ClassGroup.period`).
    public var period: Int
    /// 1-based.
    public var page: Int

    public init(testNumber: Int, card: Int, period: Int, page: Int) {
        self.testNumber = testNumber
        self.card = card
        self.period = period
        self.page = page
    }

    /// Numbers a corner code can carry (one per card in the family).
    public static let numbers = 1...CodeFamily.standard.cardCount

    /// The number printed in a corner.
    public func number(at corner: TestLayout.Corner) -> Int {
        switch corner {
        case .topLeft: testNumber
        case .topRight: card
        case .bottomLeft: period
        case .bottomRight: page
        }
    }

    public init(numbers: [TestLayout.Corner: Int]) {
        self.init(testNumber: numbers[.topLeft] ?? 0, card: numbers[.topRight] ?? 0,
                  period: numbers[.bottomLeft] ?? 0, page: numbers[.bottomRight] ?? 0)
    }

    /// Throws if a number can't be printed as a code.
    public func validate() throws {
        for corner in TestLayout.Corner.allCases where !Self.numbers.contains(number(at: corner)) {
            throw TestPageIDError.outOfRange(corner, number(at: corner))
        }
    }

    public var description: String { "test \(testNumber), card \(card), period \(period), page \(page)" }
}

public enum TestPageIDError: Error, Equatable, LocalizedError, Sendable {
    /// A number outside 1…64 for a corner.
    case outOfRange(TestLayout.Corner, Int)

    public var errorDescription: String? {
        switch self {
        case .outOfRange(let corner, let n):
            let what = switch corner {
            case .topLeft: "test number"
            case .topRight: "student's card"
            case .bottomLeft: "class's period number"
            case .bottomRight: "page number"
            }
            return "The \(what) is \(n), but a printed test can only use numbers from 1 to \(TestPageID.numbers.upperBound)."
        }
    }
}

// MARK: The layout

public struct TestLayout: Sendable {
    /// Width of a string at a font size, bold or not, in points.
    public typealias Measure = @Sendable (_ text: String, _ size: CGFloat, _ bold: Bool) -> CGFloat

    public enum Corner: Int, CaseIterable, Hashable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    // Fixed page furniture. None of it changes with the print settings or style.
    public static let pageSize = CGSize(width: 612, height: 792)
    /// Printers can't reach the edge; nothing is printed outside this (0.4 in).
    public static let margin: CGFloat = 28.8
    /// Side of a corner code, black ring included (0.6 in).
    public static let codeSide: CGFloat = 43.2
    /// Clear paper kept around each code: the reader needs light all round the black ring (at least a cell; this is 1.5).
    public static let codeQuietZone: CGFloat = codeSide / CGFloat(CodeFamily.standard.size) * 1.5
    /// Where items go.
    public static let contentRect = CGRect(x: 54, y: 100, width: 504, height: 604)
    /// Tallest a question's picture prints (about 30% of the page), and widest: big enough to read, small
    /// enough that a page still holds a few questions.
    public static let pictureMaxHeight: CGFloat = 240
    public static let pictureMaxWidth: CGFloat = 360
    /// Space between a picture and the answers under it.
    public static let pictureGap: CGFloat = 14
    /// The header between the top codes.
    public static let headerRect = CGRect(x: 86, y: margin, width: 612 - 2 * 86, height: codeSide)

    /// A corner code's square: the outer edge of its black ring.
    public static func codeRect(_ corner: Corner) -> CGRect {
        let x = corner == .topLeft || corner == .bottomLeft ? margin : pageSize.width - margin - codeSide
        let y = corner == .topLeft || corner == .topRight ? margin : pageSize.height - margin - codeSide
        return CGRect(x: x, y: y, width: codeSide, height: codeSide)
    }

    /// A code's corners on the page, clockwise from its top left (the order PaperPageReader fits them in).
    public static func codeCorners(_ corner: Corner) -> [CGPoint] {
        let r = codeRect(corner)
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    /// Room left of the title for the DashCards mark.
    public static let markSpace: CGFloat = 26
    /// Where the name goes in the header.
    public static let nameOrigin = CGPoint(x: headerRect.minX + markSpace, y: headerRect.minY + 24)

    /// One line of text, already wrapped. `origin` is the top left of its line box.
    public struct Line: Hashable, Sendable {
        public enum Style: String, Sendable { case title, instructions, number, prompt, option, points, caption, section }
        public var text: String
        public var origin: CGPoint
        public var size: CGFloat
        public var style: Style
        /// Right-aligned at origin.x + width when set.
        public var alignRightWidth: CGFloat?
        /// The width the layout made room for. Real text wider than this is squeezed to fit.
        public var width: CGFloat
        /// Where the text goes on the page (its line box, `height` tall).
        public func frame(height: CGFloat) -> CGRect {
            CGRect(x: alignRightWidth.map { origin.x + $0 - width } ?? origin.x, y: origin.y, width: width, height: height)
        }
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

    /// A question's picture, printed under its prompt and above its answers. Never overlaps bubbles, answer boxes or the codes.
    public struct Picture: Hashable, Sendable {
        public var itemId: UUID
        public var image: QuestionImage
        /// Where it's drawn, in page points (the picture fills it: same aspect).
        public var rect: CGRect
    }

    public struct Page: Hashable, Sendable {
        /// 1-based.
        public var number: Int
        public var lines: [Line]
        public var regions: [Region]
        /// Questions' pictures on this page.
        public var pictures: [Picture] = []
        public func region(for itemId: UUID) -> Region? { regions.first { $0.itemId == itemId } }
    }

    /// Type sizes and spacing (points) for a density and a print style.
    public struct Metrics: Hashable, Sendable {
        public var promptSize: CGFloat
        public var optionSize: CGFloat
        /// Height of a line of prompt or option text.
        public var lineHeight: CGFloat
        public var instructionsSize: CGFloat
        public var instructionsLineHeight: CGFloat
        public var bubbleRadius: CGFloat
        /// Space between written lines in a ruled answer box.
        public var ruleSpacing: CGFloat
        /// Height of a fill-in-the-blank box, per line.
        public var blankHeight: CGFloat
        /// Space after each item.
        public var itemGap: CGFloat
        /// Space between options on one row.
        public var optionGap: CGFloat
        /// Space between options stacked one per row.
        public var optionRowGap: CGFloat
        /// The question number's size (drawn in an ink tile).
        public var numberSize: CGFloat
        /// Room left of the prompt for the number tile.
        public var numberColumn: CGFloat
        /// "2 pts", top right of each item.
        public var pointsSize: CGFloat
        public var sectionSize: CGFloat
        /// Room a section heading takes, with the space under it.
        public var sectionGap: CGFloat
        /// "Continued…" notes.
        public var captionSize: CGFloat

        public static func make(density: TestPrintSettings.Density, style: StudentPrintStyle) -> Metrics {
            var m = Metrics(promptSize: 11, optionSize: 10.5, lineHeight: 15, instructionsSize: 10.5, instructionsLineHeight: 14,
                            bubbleRadius: 8, ruleSpacing: 24, blankHeight: 28, itemGap: 18, optionGap: 22, optionRowGap: 6,
                            numberSize: 13, numberColumn: 28, pointsSize: 9, sectionSize: 9, sectionGap: 28, captionSize: 9)
            switch density {
            case .compact:
                m.lineHeight = 13.5; m.instructionsLineHeight = 13; m.itemGap = 10; m.optionGap = 16; m.optionRowGap = 3
                m.ruleSpacing = 22; m.blankHeight = 26; m.sectionGap = 24
            case .standard: break
            case .roomy:
                m.lineHeight = 17; m.instructionsLineHeight = 15.5; m.itemGap = 28; m.optionGap = 28; m.optionRowGap = 10
                m.ruleSpacing = 27; m.blankHeight = 32; m.sectionGap = 34
            }
            if style.largePrint {
                // About 1.35× everything a student reads or marks; the page furniture stays put.
                let k: CGFloat = 1.35
                m.promptSize *= k; m.optionSize *= k; m.lineHeight *= k; m.instructionsSize *= k; m.instructionsLineHeight *= k
                m.bubbleRadius *= k; m.ruleSpacing *= k; m.blankHeight *= k; m.numberSize *= k; m.numberColumn *= k
                m.itemGap *= 1.2; m.optionGap *= 1.2; m.optionRowGap *= 1.2
                m.pointsSize *= 1.25; m.sectionSize *= 1.25; m.sectionGap *= 1.2; m.captionSize *= 1.2
            }
            if style.dyslexicFont {
                // OpenDyslexic's tall letters need a little more room between lines.
                m.lineHeight *= 1.12; m.instructionsLineHeight *= 1.12
            }
            return m
        }
    }

    public let testId: UUID
    public let pages: [Page]
    /// For the header on page 1.
    public let totalPoints: Double
    /// What the layout was built with; the art picks fonts and sizes from these.
    public let settings: TestPrintSettings
    public let style: StudentPrintStyle
    public let metrics: Metrics
    public var pageCount: Int { pages.count }

    public func page(_ n: Int) -> Page? { pages.indices.contains(n - 1) ? pages[n - 1] : nil }

    /// Option labels: A, B, C, D for multiple choice; T and F for true or false.
    public static func labels(for item: TestItem) -> [String] {
        if item.kind == .trueFalse { return ["T", "F"] }
        return item.options.indices.map { $0 < 26 ? String(UnicodeScalar(UInt8(65 + $0))) : "?" }
    }

    /// Lines of writing space an item gets with these settings (short answers and essays scale with `writingSpace`).
    public static func answerLines(_ item: TestItem, settings: TestPrintSettings) -> Int {
        guard item.kind == .shortAnswer || item.kind == .essay else { return item.answerLines }
        let k = min(4, max(0.25, settings.writingSpace.isFinite ? settings.writingSpace : 1))
        return max(1, Int((Double(item.answerLines) * k).rounded()))
    }

    /// "MULTIPLE CHOICE · 10 POINTS".
    public static func sectionTitle(_ kind: TestItemKind, points: Double) -> String {
        "\(kind.name.uppercased()) · \(formatPoints(points)) \(formatPoints(points) == "1" ? "POINT" : "POINTS")"
    }

    // MARK: Building

    /// Lays out a test. Deterministic for (test, settings, style): the scanner rebuilds it to find the bubbles.
    /// Only density, writing space and section-per-page change the layout; double-sided only pads the PDF.
    /// `measure` is for tests; by default text is measured with a fixed estimate for the style's font.
    public init(test: PaperTest, settings: TestPrintSettings = .standard, style: StudentPrintStyle = .standard, measure: Measure? = nil) {
        let measure = measure ?? Self.estimate(for: style)
        testId = test.id
        totalPoints = test.totalPoints
        self.settings = settings
        self.style = style
        let m = Metrics.make(density: settings.density, style: style)
        metrics = m
        var b = Builder(measure: measure, m: m, settings: settings)
        b.startPage()
        if !test.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for l in Self.wrap(test.instructions, width: Self.contentRect.width, size: m.instructionsSize, bold: false, measure: measure) {
                b.add(l, x: Self.contentRect.minX, y: b.y, size: m.instructionsSize, style: .instructions)
                b.y += m.instructionsLineHeight
            }
            b.y += 12
        }
        var lastKind: TestItemKind?
        for (i, item) in test.items.enumerated() {
            // A heading where the kind of question changes ("Multiple choice · 10 points"…).
            if item.kind != lastKind {
                if settings.sectionPerPage && lastKind != nil && !b.isPageEmpty { b.newPage() }
                let points = test.items[i...].prefix { $0.kind == item.kind }.reduce(0) { $0 + $1.points }
                b.section(Self.sectionTitle(item.kind, points: points), before: item)
            }
            lastKind = item.kind
            b.place(item, number: i + 1)
        }
        b.endPage()
        let titleWidth = Self.headerRect.width - 110 - Self.markSpace
        let title = Self.truncate(test.name.isEmpty ? "Test" : test.name, width: titleWidth, size: 15, bold: true, measure: measure)
        pages = b.pages.enumerated().map { i, p in
            var p = p
            let counter = "Page \(i + 1) of \(b.pages.count)"
            p.lines.insert(Line(text: counter, origin: CGPoint(x: Self.headerRect.minX, y: Self.headerRect.minY + 2), size: 10, style: .caption,
                                alignRightWidth: Self.headerRect.width, width: measure(counter, 10, false)), at: 0)
            p.lines.insert(Line(text: title, origin: CGPoint(x: Self.headerRect.minX + Self.markSpace, y: Self.headerRect.minY), size: 15,
                                style: .title, width: min(titleWidth, measure(title, 15, true))), at: 0)
            return p
        }
    }

    private struct Builder {
        let measure: Measure
        let m: Metrics
        let settings: TestPrintSettings
        var pages: [Page] = []
        var lines: [Line] = []
        var regions: [Region] = []
        var pictures: [Picture] = []
        var y: CGFloat = TestLayout.contentRect.minY
        var bottom: CGFloat { TestLayout.contentRect.maxY }
        var left: CGFloat { TestLayout.contentRect.minX }
        var textX: CGFloat { left + m.numberColumn }
        var textWidth: CGFloat { TestLayout.contentRect.maxX - textX }
        var isPageEmpty: Bool { lines.isEmpty && regions.isEmpty && pictures.isEmpty }

        init(measure: @escaping Measure, m: Metrics, settings: TestPrintSettings) {
            self.measure = measure
            self.m = m
            self.settings = settings
        }

        mutating func add(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, style: Line.Style, alignRightWidth: CGFloat? = nil, bold: Bool = false) {
            lines.append(Line(text: text, origin: CGPoint(x: x, y: y), size: size, style: style, alignRightWidth: alignRightWidth,
                              width: measure(text, size, bold)))
        }

        mutating func startPage() {
            lines = []
            regions = []
            pictures = []
            y = TestLayout.contentRect.minY
        }

        mutating func endPage() {
            pages.append(Page(number: pages.count + 1, lines: lines, regions: regions, pictures: pictures))
        }

        mutating func newPage() {
            endPage()
            startPage()
        }

        func pointsText(_ item: TestItem) -> String { "\(formatPoints(item.points)) \(formatPoints(item.points) == "1" ? "pt" : "pts")" }

        /// Room at the right of the prompt for "2 pts".
        func pointsColumn(_ item: TestItem) -> CGFloat {
            max(46, measure(pointsText(item), m.pointsSize, false) + 12)
        }

        /// Prompt lines, with the "___" of a fill-in-the-blank drawn as a longer blank.
        func promptLines(_ item: TestItem) -> [String] {
            var prompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.kind == .fillInBlank { prompt = prompt.replacingOccurrences(of: "___", with: "__________") }
            if prompt.isEmpty { prompt = " " }
            return TestLayout.wrap(prompt, width: textWidth - pointsColumn(item), size: m.promptSize, bold: false, measure: measure)
        }

        /// The printed size of an item's picture: its own size at 96 dpi, scaled down to fit the text column and
        /// at most `pictureMaxHeight` tall. Comes from the size stored with the reference, never the file, so every
        /// device lays the page out the same.
        func pictureSize(_ item: TestItem) -> CGSize? {
            guard let img = item.image, img.width > 0, img.height > 0 else { return nil }
            let natural = CGSize(width: CGFloat(img.width) * 0.75, height: CGFloat(img.height) * 0.75)
            // Large print prints pictures bigger too (up to the column's width).
            let grow: CGFloat = m.promptSize > 12 ? 1.3 : 1
            let k = min(1, min(textWidth, TestLayout.pictureMaxWidth * grow) / natural.width, TestLayout.pictureMaxHeight * grow / natural.height)
            return CGSize(width: (natural.width * k).rounded(), height: (natural.height * k).rounded())
        }

        /// Room a picture takes, with the space under it (clear of the bubbles' paper sample and answer box cut-outs).
        func pictureBlock(_ item: TestItem) -> CGFloat {
            pictureSize(item).map { $0.height + TestLayout.pictureGap } ?? 0
        }

        /// Whether an item starting at `top` goes over to a new page (long ruled answers may start low and run on).
        func breaksBefore(_ item: TestItem, at top: CGFloat) -> Bool {
            let promptH = CGFloat(promptLines(item).count) * m.lineHeight + pictureBlock(item)
            let total = promptH + 6 + answerHeight(item)
            if top + total <= bottom { return false }
            let ruled = item.kind == .shortAnswer || item.kind == .essay
            let room = bottom - top - promptH - 6 - 8 - continuedHeight
            return !(ruled && total > TestLayout.contentRect.height && room >= 4 * m.ruleSpacing)
        }

        /// Set between a section heading and its first item, which then never leaves the heading behind.
        var headingOnTop = false

        /// A section heading, kept on the same page as the first question under it.
        mutating func section(_ title: String, before item: TestItem) {
            if !isPageEmpty && breaksBefore(item, at: y + m.sectionGap) { newPage() }
            headingOnTop = true
            // Section headings are bold; the hairline after them fills the rest of the row.
            lines.append(Line(text: title, origin: CGPoint(x: left, y: y), size: m.sectionSize, style: .section, alignRightWidth: nil,
                              width: min(TestLayout.contentRect.width - 20, measure(title, m.sectionSize, true))))
            y += m.sectionGap
        }

        mutating func place(_ item: TestItem, number: Int) {
            var prompt = promptLines(item)
            let answer = answerHeight(item)
            let ruled = item.kind == .shortAnswer || item.kind == .essay
            if !isPageEmpty && !headingOnTop && breaksBefore(item, at: y) { newPage() }
            headingOnTop = false
            // A prompt longer than a page is cut short (with an ellipsis) so the answer still fits.
            let keep = ruled ? min(answer, 3 * m.ruleSpacing + 8 + continuedHeight) : answer
            let maxPromptLines = Int((bottom - y - 6 - keep - pictureBlock(item)) / m.lineHeight)
            let promptWidth = textWidth - pointsColumn(item)
            if prompt.count > max(1, maxPromptLines) {
                prompt = Array(prompt.prefix(max(1, maxPromptLines)))
                prompt[prompt.count - 1] = TestLayout.truncate(prompt[prompt.count - 1] + "…", width: promptWidth, size: m.promptSize, bold: false,
                                                               measure: measure)
            }

            let top = y
            add("\(number)", x: left, y: y, size: m.numberSize, style: .number, bold: true)
            add(pointsText(item), x: textX, y: y + 1, size: m.pointsSize, style: .points, alignRightWidth: textWidth)
            for l in prompt {
                add(l, x: textX, y: y, size: m.promptSize, style: .prompt)
                y += m.lineHeight
            }
            y += 6
            if let size = pictureSize(item), let img = item.image {
                pictures.append(Picture(itemId: item.id, image: img, rect: CGRect(x: textX, y: y, width: size.width, height: size.height)))
                y += size.height + TestLayout.pictureGap
            }

            switch item.kind {
            case .multipleChoice, .trueFalse:
                let (bubbles, optionLines, h) = bubbleRows(item, top: y)
                lines += optionLines
                y += h
                regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: bubbles, answerRect: nil, ruledLines: 0,
                                      part: 0, continues: false, frame: frame(top)))
            case .fillInBlank:
                let rect = CGRect(x: textX, y: y, width: min(textWidth, 300 * m.promptSize / 11), height: answer)
                y += answer
                regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: [], answerRect: rect, ruledLines: 0,
                                      part: 0, continues: false, frame: frame(top)))
            case .shortAnswer, .essay:
                var remaining = TestLayout.answerLines(item, settings: settings)
                var part = 0
                var sectionTop = top
                while remaining > 0 {
                    var fit = max(1, Int((bottom - y - 8) / m.ruleSpacing))
                    // Running on: leave room under the box for the "Continued" note.
                    if remaining > fit { fit = max(1, Int((bottom - y - 8 - continuedHeight) / m.ruleSpacing)) }
                    let n = min(fit, remaining)
                    remaining -= n
                    let rect = CGRect(x: textX, y: y, width: textWidth, height: CGFloat(n) * m.ruleSpacing + 8)
                    y += rect.height
                    if remaining > 0 {
                        add("Continued on the next page →", x: textX, y: y + 2, size: m.captionSize, style: .caption, alignRightWidth: textWidth)
                        y += continuedHeight
                    }
                    regions.append(Region(itemId: item.id, number: number, kind: item.kind, bubbles: [], answerRect: rect, ruledLines: n,
                                          part: part, continues: remaining > 0, frame: frame(sectionTop)))
                    if remaining > 0 {
                        newPage()
                        part += 1
                        sectionTop = y
                        add("\(number) (continued)", x: left, y: y, size: m.captionSize + 1, style: .caption)
                        y += m.lineHeight + 4
                    }
                }
            }
            y += m.itemGap
        }

        var continuedHeight: CGFloat { m.captionSize * 1.3 + 4 }

        func frame(_ top: CGFloat) -> CGRect {
            CGRect(x: left, y: top, width: TestLayout.contentRect.width, height: y - top)
        }

        func answerHeight(_ item: TestItem) -> CGFloat {
            switch item.kind {
            case .multipleChoice, .trueFalse: bubbleRows(item, top: 0).height
            case .fillInBlank: CGFloat(max(1, item.answerLines)) * m.blankHeight
            case .shortAnswer, .essay: CGFloat(TestLayout.answerLines(item, settings: settings)) * m.ruleSpacing + 8
            }
        }

        /// Bubbles and option text. All on one row when they fit, else one option per row.
        func bubbleRows(_ item: TestItem, top: CGFloat) -> ([Bubble], [Line], height: CGFloat) {
            let r = m.bubbleRadius
            let labels = TestLayout.labels(for: item)
            let texts = item.kind == .trueFalse ? ["True", "False"] : item.options
            let gapAfterBubble = 7 * r / 8
            let widths = texts.map { TestLayout.measureRich($0, size: m.optionSize, measure: measure) }
            let rowWidth = widths.reduce(0) { $0 + 2 * r + gapAfterBubble + $1 } + m.optionGap * CGFloat(max(0, texts.count - 1))
            var bubbles = [Bubble](), lines = [Line]()
            if rowWidth <= textWidth {
                var x = textX
                for (i, t) in texts.enumerated() {
                    bubbles.append(Bubble(option: i, label: labels[i], center: CGPoint(x: x + r, y: top + r + 1), radius: r))
                    lines.append(Line(text: t, origin: CGPoint(x: x + 2 * r + gapAfterBubble, y: top + r + 1 - m.lineHeight / 2),
                                      size: m.optionSize, style: .option, width: widths[i]))
                    x += 2 * r + gapAfterBubble + widths[i] + m.optionGap
                }
                return (bubbles, lines, 2 * r + 2)
            }
            var y = top
            let optionWidth = textWidth - 2 * r - gapAfterBubble
            for (i, t) in texts.enumerated() {
                let wrapped = TestLayout.wrap(t, width: optionWidth, size: m.optionSize, bold: false, measure: measure)
                bubbles.append(Bubble(option: i, label: labels[i], center: CGPoint(x: textX + r, y: y + r + 1), radius: r))
                for (j, l) in wrapped.enumerated() {
                    lines.append(Line(text: l, origin: CGPoint(x: textX + 2 * r + gapAfterBubble, y: y + r + 1 - m.lineHeight / 2 + CGFloat(j) * m.lineHeight),
                                      size: m.optionSize, style: .option, width: TestLayout.measureRich(l, size: m.optionSize, measure: measure)))
                }
                y += max(2 * r + 2, CGFloat(wrapped.count) * m.lineHeight + 2) + m.optionRowGap
            }
            return (bubbles, lines, y - top - m.optionRowGap)
        }
    }

    // MARK: Text

    /// The width estimate for a print style's font.
    public static func estimate(for style: StudentPrintStyle) -> Measure {
        style.dyslexicFont ? estimateDyslexicWidth : estimateWidth
    }

    /// A width estimate for the system font (SF Pro), within a few percent of the real thing.
    public static let estimateWidth: Measure = { text, size, bold in
        var w: CGFloat = 0
        // Measures what prints: straight quotes print curly.
        for ch in RichText.curlyQuotes(text) {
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

    /// OpenDyslexic's advance widths (hundredths of the size) for ASCII 32…126, regular and bold, measured from the
    /// font the app bundles and rounded up. It is about 1.5× as wide as SF, with very wide spaces.
    static let dyslexicAdvance: [UInt16] = [
        85, 34, 55, 114, 122, 99, 97, 28, 44, 44, 64, 62, 33, 61, 27, 59, 67, 58, 64, 64, 67, 64, 67, 63, 69, 67, 28, 33, 81, 61, 81, 58,
        119, 114, 98, 101, 109, 93, 86, 115, 108, 46, 76, 103, 91, 124, 108, 115, 92, 102, 98, 113, 108, 106, 116, 143, 114, 107, 113,
        48, 48, 48, 56, 80, 41, 82, 86, 75, 85, 83, 63, 81, 83, 46, 65, 82, 54, 117, 82, 83, 82, 95, 66, 78, 72, 80, 90, 104, 90, 84,
        82, 57, 26, 57, 47,
    ]
    static let dyslexicBoldAdvance: [UInt16] = [
        87, 34, 71, 104, 116, 109, 94, 36, 49, 44, 64, 62, 33, 56, 27, 69, 73, 65, 71, 72, 75, 71, 73, 70, 75, 73, 28, 35, 78, 61, 81, 67,
        103, 98, 96, 100, 106, 92, 85, 116, 106, 55, 91, 106, 90, 117, 104, 114, 92, 107, 97, 107, 106, 104, 114, 143, 113, 108, 109,
        48, 48, 48, 56, 68, 45, 86, 88, 79, 89, 86, 69, 86, 88, 49, 63, 91, 60, 123, 88, 87, 94, 98, 73, 87, 79, 86, 99, 111, 99, 93,
        89, 57, 40, 57, 47,
    ]

    /// A width estimate for OpenDyslexic (the dyslexia-friendly print style), from its measured advances.
    public static let estimateDyslexicWidth: Measure = { text, size, bold in
        let table = bold ? dyslexicBoldAdvance : dyslexicAdvance
        var w: CGFloat = 0
        for ch in RichText.curlyQuotes(text) {
            if let a = ch.asciiValue, a >= 32, a < 127 {
                w += CGFloat(table[Int(a) - 32])
            } else {
                switch ch {
                case "\u{2019}", "\u{2018}", "\u{00B7}": w += 45
                case "\u{201C}", "\u{201D}", "\u{00B0}": w += 77
                case "\u{2026}", "\u{2013}", "\u{2192}": w += 96
                default: w += 120
                }
            }
        }
        // A hair extra, so rounding in the font never pushes text past the estimate.
        return w / 100 * size * 1.01
    }

    /// The width of text that may hold **bold**/*italic* markers, measured without them.
    public static func measureRich(_ text: String, size: CGFloat, bold: Bool = false, measure: Measure) -> CGFloat {
        guard RichText.mayHaveMarkup(text) else { return measure(text, size, bold) }
        return RichText.runs(text).reduce(0) { $0 + measure($1.text, size, bold || $1.bold) * ($1.italic ? 1.02 : 1) }
    }

    /// Greedy word wrap. Words longer than a line are broken. Text with **bold**/*italic* wraps on
    /// what's shown, and each line comes back with its own markers, so it draws on its own.
    public static func wrap(_ text: String, width: CGFloat, size: CGFloat, bold: Bool, measure: Measure) -> [String] {
        if RichText.mayHaveMarkup(text) { return richWrap(text, width: width, size: size, bold: bold, measure: measure) }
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

    private static func richWrap(_ text: String, width: CGFloat, size: CGFloat, bold: Bool, measure: Measure) -> [String] {
        typealias Run = RichText.Run
        func w(_ runs: [Run]) -> CGFloat {
            runs.reduce(0) { $0 + measure($1.text, size, bold || $1.bold) * ($1.italic ? 1.02 : 1) }
        }
        var out = [String]()
        for paragraph in text.components(separatedBy: "\n") {
            // Words, each made of styled pieces.
            var words = [[Run]](), word = [Run]()
            for run in RichText.runs(paragraph) {
                var piece = ""
                for ch in run.text {
                    if ch == " " {
                        if !piece.isEmpty { word.append(Run(piece, bold: run.bold, italic: run.italic)); piece = "" }
                        if !word.isEmpty { words.append(word); word = [] }
                    } else {
                        piece.append(ch)
                    }
                }
                if !piece.isEmpty { word.append(Run(piece, bold: run.bold, italic: run.italic)) }
            }
            if !word.isEmpty { words.append(word) }

            var line = [Run]()
            for word in words {
                let candidate = line.isEmpty ? word : line + [Run(" ")] + word
                if w(candidate) <= width {
                    line = candidate
                    continue
                }
                if !line.isEmpty { out.append(RichText.markdown(line)) }
                // Break a word too long for a line (rare; it keeps the style of its first piece).
                let first = word[0]
                var rest = word.map(\.text).joined()
                func styled(_ s: String) -> [Run] { [Run(s, bold: first.bold, italic: first.italic)] }
                if w(word) > width {
                    while w(styled(rest)) > width && rest.count > 1 {
                        var n = rest.count - 1
                        while n > 1 && w(styled(String(rest.prefix(n)))) > width { n -= 1 }
                        out.append(RichText.markdown(styled(String(rest.prefix(n)))))
                        rest = String(rest.dropFirst(n))
                    }
                    line = styled(rest)
                } else {
                    line = word
                }
            }
            out.append(RichText.markdown(line))
        }
        return out.isEmpty ? [""] : out
    }

    static func truncate(_ text: String, width: CGFloat, size: CGFloat, bold: Bool, measure: Measure) -> String {
        if RichText.mayHaveMarkup(text) {
            // Cutting through markers would show them; a cut-short line drops its formatting instead.
            if measureRich(text, size: size, bold: bold, measure: measure) <= width { return text }
            return RichText.markdown([RichText.Run(truncate(RichText.plain(text), width: width, size: size, bold: bold, measure: measure))])
        }
        if measure(text, size, bold) <= width { return text }
        var t = text
        while !t.isEmpty && measure(t + "…", size, bold) > width { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces) + "…"
    }
}
