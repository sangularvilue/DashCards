// Draws one page of a paper test from its TestLayout: ink on white, for
// printing. The app's TestPDF draws every page with this; tests draw it into
// a bitmap to check the scanner reads what was printed.

import CoreGraphics
import CoreText
import Foundation

public enum TestPageArt {
    /// Draws a page into a top-down context (y grows downwards) the size of `TestLayout.pageSize`.
    /// - testNumber, card, period: the corner codes (see TestPageID); the page number comes from the page.
    ///   `card` and `period` are nil on an unnamed copy (a preview): those corners stay empty and the page can't be scanned.
    /// - studentName: printed in the name box; nil leaves it empty to write in.
    /// Throws `TestPageIDError` if a number can't be printed as a code (each must be 1…64).
    public static func draw(page: TestLayout.Page, of layout: TestLayout, testNumber: Int, card: Int?, period: Int?,
                            studentName: String?, className: String? = nil, in ctx: CGContext) throws {
        let id = TestPageID(testNumber: testNumber, card: card ?? 1, period: period ?? 1, page: page.number)
        try id.validate()
        let size = TestLayout.pageSize
        let fonts = Fonts(style: layout.style)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))

        // The corner codes, upright, each in its own clear paper.
        for corner in TestLayout.Corner.allCases {
            if corner == .topRight && card == nil || corner == .bottomLeft && period == nil { continue }
            drawCode(id.number(at: corner), in: TestLayout.codeRect(corner), ctx: ctx)
        }

        // Header: the DashCards mark, the title (from the layout), the page counter, and the student's name box.
        drawMark(in: CGRect(x: TestLayout.headerRect.minX, y: TestLayout.headerRect.minY + 1, width: 20, height: 20), ctx: ctx)
        let nameBox = CGRect(x: TestLayout.nameOrigin.x - 6, y: TestLayout.nameOrigin.y - 3, width: 300, height: 20)
        setFill(Palette.wash, ctx)
        ctx.addPath(CGPath(roundedRect: nameBox, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        setStroke(Palette.hairline, ctx)
        ctx.setLineWidth(0.75)
        ctx.addPath(CGPath(roundedRect: nameBox, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.strokePath()
        let labelWidth = drawText("NAME", font: fonts.text(7.5, bold: true), color: Palette.muted, at: TestLayout.nameOrigin, boxHeight: 14, ctx: ctx)
        let nameX = TestLayout.nameOrigin.x + labelWidth + 8
        if let studentName {
            var shown = studentName
            if let className, !className.isEmpty { shown += "  ·  \(className)" }
            drawText(shown, font: fonts.text(11.5, bold: true), color: Palette.ink, at: CGPoint(x: nameX, y: TestLayout.nameOrigin.y),
                     boxHeight: 14, maxWidth: nameBox.maxX - nameX - 8, ctx: ctx)
        }
        if page.number == 1 && layout.totalPoints > 0 {
            let text = "\(formatPoints(layout.totalPoints)) \(formatPoints(layout.totalPoints) == "1" ? "point" : "points")"
            let f = fonts.text(9.5, bold: false)
            let room = TestLayout.headerRect.maxX - nameBox.maxX - 8
            let w = min(width(text, font: f), room)
            drawText(text, font: f, color: Palette.muted, at: CGPoint(x: TestLayout.headerRect.maxX - w, y: TestLayout.nameOrigin.y),
                     boxHeight: 14, maxWidth: room, ctx: ctx)
        }
        setStroke(Palette.hairline, ctx)
        ctx.setLineWidth(1)
        let ruleY = TestLayout.contentRect.minY - 16
        ctx.move(to: CGPoint(x: TestLayout.contentRect.minX, y: ruleY))
        ctx.addLine(to: CGPoint(x: TestLayout.contentRect.maxX, y: ruleY))
        ctx.strokePath()

        for line in page.lines { draw(line, metrics: layout.metrics, fonts: fonts, ctx: ctx) }
        for picture in page.pictures { drawPicture(picture, fonts: fonts, ctx: ctx) }

        for region in page.regions {
            for b in region.bubbles {
                setStroke(Palette.ink, ctx)
                ctx.setLineWidth(b.radius / 8)
                ctx.strokeEllipse(in: b.rect)
                drawCentered(b.label, font: displayFont(b.radius), color: Palette.faint, center: b.center, ctx: ctx)
            }
            guard let box = region.answerRect else { continue }
            setStroke(Palette.border, ctx)
            ctx.setLineWidth(0.9)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.strokePath()
            if region.ruledLines > 1 {
                setStroke(Palette.hairline, ctx)
                ctx.setLineWidth(0.6)
                for k in 1..<region.ruledLines {
                    let y = box.minY + 4 + CGFloat(k) * layout.metrics.ruleSpacing
                    ctx.move(to: CGPoint(x: box.minX + 12, y: y))
                    ctx.addLine(to: CGPoint(x: box.maxX - 12, y: y))
                }
                ctx.strokePath()
            }
        }
    }

    /// A page as a white RGB bitmap at `scale` pixels per point (for previews and tests).
    public static func render(page: TestLayout.Page, of layout: TestLayout, testNumber: Int, card: Int?, period: Int?,
                              studentName: String?, className: String? = nil, scale: CGFloat = 2,
                              extra: ((CGContext) -> Void)? = nil) throws -> CGImage? {
        let w = Int(TestLayout.pageSize.width * scale), h = Int(TestLayout.pageSize.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        try draw(page: page, of: layout, testNumber: testNumber, card: card, period: period, studentName: studentName, className: className, in: ctx)
        extra?(ctx)
        return ctx.makeImage()
    }

    /// A page that pads a student's copy to an even count, so double-sided copies never share a sheet.
    public static func drawBlankPage(in ctx: CGContext) {
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: TestLayout.pageSize))
        let c = CGPoint(x: TestLayout.pageSize.width / 2, y: TestLayout.pageSize.height / 2)
        drawMark(in: CGRect(x: c.x - 10, y: c.y - 34, width: 20, height: 20), ctx: ctx)
        drawCentered("This page is intentionally blank.", font: systemFont(10, bold: false), color: Palette.muted, center: c, ctx: ctx)
    }

    // MARK: Pictures

    /// A question's picture, filling its rect (the layout kept its aspect), decoded for 300 dpi print, with a hairline
    /// edge so a white diagram doesn't float. A picture that isn't on this device prints as a labelled empty frame.
    static func drawPicture(_ p: TestLayout.Picture, fonts: Fonts, ctx: CGContext, label: Bool = true) {
        let r = p.rect
        let pixels = Int(min(CGFloat(MediaImport.maxLongSide), max(r.width, r.height) * 300 / 72))
        ctx.saveGState()
        if let image = MediaStore.shared.image(p.image.name, maxPixels: pixels) {
            ctx.saveGState()
            // The page is drawn top-down; pictures are drawn bottom-up.
            ctx.translateBy(x: r.minX, y: r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
            ctx.restoreGState()
        } else {
            setFill(Palette.wash, ctx)
            ctx.fill(r)
            if label { drawCentered("Picture not on this device", font: fonts.text(9, bold: false), color: Palette.faint,
                         center: CGPoint(x: r.midX, y: r.midY), ctx: ctx) }
        }
        setStroke(Palette.hairline, ctx)
        ctx.setLineWidth(0.6)
        ctx.stroke(r.insetBy(dx: 0.3, dy: 0.3))
        ctx.restoreGState()
    }

    /// A small copy of a question's picture, as big as fits in `box` (top right of it), for results sheets. Returns where it went.
    @discardableResult
    static func drawThumbnail(_ img: QuestionImage, in box: CGRect, ctx: CGContext) -> CGRect {
        let k = min(box.width / CGFloat(max(1, img.width)), box.height / CGFloat(max(1, img.height)))
        let size = CGSize(width: CGFloat(img.width) * k, height: CGFloat(img.height) * k)
        let r = CGRect(x: box.maxX - size.width, y: box.minY, width: size.width, height: size.height)
        drawPicture(TestLayout.Picture(itemId: UUID(), image: img, rect: r), fonts: Fonts(style: .standard), ctx: ctx, label: false)
        return r
    }

    // MARK: Codes and the mark

    /// A DashCards card's code, upright, filling `rect` (the outer edge of its black ring), on clear paper
    /// `TestLayout.codeQuietZone` wide all round.
    public static func drawCode(_ card: Int, in rect: CGRect, ctx: CGContext) {
        guard TestPageID.numbers.contains(card) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(rect.insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone))
        let cell = rect.width / CGFloat(CodeFamily.standard.size)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: cell, y: cell)
        // The same ink as the cards themselves.
        setFill(Palette.ink, ctx)
        ctx.addPath(CardArt.codePath(card: card))
        ctx.fillPath(using: .winding)
    }

    /// The DashCards mark: an ink rounded card with four white bars.
    static func drawMark(in r: CGRect, ctx: CGContext) {
        let u = r.width / 70
        setFill(Palette.ink, ctx)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 14 * u, cornerHeight: 14 * u, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(gray: 1, alpha: 1)
        for b in [(12, 12, 28, 12), (46, 12, 12, 30), (12, 34, 12, 12), (28, 46, 30, 12)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let rect = CGRect(x: r.minX + b.0 * u, y: r.minY + b.1 * u, width: b.2 * u, height: b.3 * u)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 6 * u, cornerHeight: 6 * u, transform: nil))
            ctx.fillPath()
        }
    }

    // MARK: Colours

    /// The DashCards palette, as printed.
    enum Palette {
        /// #141414
        static let ink = CGColor(srgbRed: 0.078, green: 0.078, blue: 0.078, alpha: 1)
        /// #0E7C7B, for section headings only.
        static let teal = CGColor(srgbRed: 0.055, green: 0.486, blue: 0.482, alpha: 1)
        static let muted = CGColor(srgbRed: 0.42, green: 0.43, blue: 0.43, alpha: 1)
        static let faint = CGColor(srgbRed: 0.56, green: 0.57, blue: 0.57, alpha: 1)
        static let border = CGColor(srgbRed: 0.796, green: 0.824, blue: 0.824, alpha: 1)
        static let hairline = CGColor(srgbRed: 0.89, green: 0.906, blue: 0.906, alpha: 1)
        static let wash = CGColor(srgbRed: 0.965, green: 0.969, blue: 0.969, alpha: 1)
    }

    static func setFill(_ c: CGColor, _ ctx: CGContext) { ctx.setFillColor(c) }
    static func setStroke(_ c: CGColor, _ ctx: CGContext) { ctx.setStrokeColor(c) }

    // MARK: Text

    /// The system font (SF Pro) for text.
    public static func systemFont(_ size: CGFloat, bold: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    /// Space Grotesk Bold for titles, item numbers and bubble letters (the app registers the font; Helvetica Bold otherwise).
    public static func displayFont(_ size: CGFloat) -> CTFont {
        let wght = 0x77676874 // 'wght'
        let attrs: [CFString: Any] = [
            kCTFontFamilyNameAttribute: "Space Grotesk",
            kCTFontVariationAttribute: [wght: 700],
        ]
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attrs as CFDictionary), size, nil)
        let family = CTFontCopyFamilyName(font) as String
        return family == "Space Grotesk" ? font : CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    /// OpenDyslexic (the app registers "OpenDyslexic-Regular" and "OpenDyslexic-Bold"), or nil if it isn't available.
    public static func dyslexicFont(_ size: CGFloat, bold: Bool) -> CTFont? {
        let name = bold ? "OpenDyslexic-Bold" : "OpenDyslexic-Regular"
        let font = CTFontCreateWithName(name as CFString, size, nil)
        return CTFontCopyPostScriptName(font) as String == name ? font : nil
    }

    /// The fonts a print style reads in.
    struct Fonts {
        let dyslexic: Bool
        init(style: StudentPrintStyle) { dyslexic = style.dyslexicFont }

        /// Everything a student reads: prompts, options, headings, the name.
        func text(_ size: CGFloat, bold: Bool) -> CTFont {
            dyslexic ? TestPageArt.dyslexicFont(size, bold: bold) ?? systemFont(size, bold: bold) : systemFont(size, bold: bold)
        }

        func font(for style: TestLayout.Line.Style, size: CGFloat) -> CTFont {
            switch style {
            case .title: dyslexic ? text(size, bold: true) : displayFont(size)
            case .number: displayFont(size * 0.85)
            case .section: text(size, bold: true)
            default: text(size, bold: false)
            }
        }
    }

    static func color(for style: TestLayout.Line.Style) -> CGColor {
        switch style {
        case .title, .number, .prompt, .option: Palette.ink
        case .instructions: CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1)
        case .points, .caption: Palette.muted
        case .section: Palette.teal
        }
    }

    static func draw(_ line: TestLayout.Line, metrics m: TestLayout.Metrics, fonts: Fonts, ctx: CGContext) {
        let f = fonts.font(for: line.style, size: line.size)
        switch line.style {
        case .number:
            // Question numbers sit in small ink tiles, like the app's letter tiles and card chips.
            let h = (line.size * 1.38).rounded()
            let w = max(h * 1.1, width(line.text, font: f) + 8)
            let tile = CGRect(x: line.origin.x, y: line.origin.y + m.lineHeight / 2 - h / 2, width: w, height: h)
            setFill(Palette.ink, ctx)
            ctx.addPath(CGPath(roundedRect: tile, cornerWidth: h * 0.28, cornerHeight: h * 0.28, transform: nil))
            ctx.fillPath()
            drawCentered(line.text, font: f, color: CGColor(gray: 1, alpha: 1), center: CGPoint(x: tile.midX, y: tile.midY), ctx: ctx)
        case .section:
            // Small spaced capitals with a hairline after them.
            let box = line.size * 1.55
            let w = drawText(line.text, font: f, color: color(for: .section), at: line.origin, boxHeight: box,
                             maxWidth: line.width, ctx: ctx)
            setStroke(Palette.hairline, ctx)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: line.origin.x + w + 10, y: line.origin.y + box / 2))
            ctx.addLine(to: CGPoint(x: TestLayout.contentRect.maxX, y: line.origin.y + box / 2))
            ctx.strokePath()
        default:
            let box: CGFloat = line.style == .prompt || line.style == .option ? m.lineHeight
                : line.style == .instructions ? m.instructionsLineHeight : line.size * 1.3
            // The layout wrapped with a width estimate; never let real text run past it.
            var x = line.origin.x
            if let w = line.alignRightWidth { x = line.origin.x + w - min(width(line.text, font: f), line.width) }
            drawText(line.text, font: f, color: color(for: line.style), at: CGPoint(x: x, y: line.origin.y), boxHeight: box,
                     maxWidth: line.width, ctx: ctx)
        }
    }

    private static func ctLine(_ s: String, font: CTFont, color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(styled(s, font: font, color: color))
    }

    /// Text with any **bold**/*italic* markers turned into the font's bold and italic faces.
    static func styled(_ raw: String, font: CTFont, color: CGColor) -> NSAttributedString {
        let s = RichText.curlyQuotes(raw)
        func attrs(_ f: CTFont) -> [NSAttributedString.Key: Any] {
            [NSAttributedString.Key(kCTFontAttributeName as String): f,
             NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
        }
        guard RichText.mayHaveMarkup(s) else { return NSAttributedString(string: s, attributes: attrs(font)) }
        let out = NSMutableAttributedString()
        for r in RichText.runs(s) {
            out.append(NSAttributedString(string: r.text, attributes: attrs(styledFont(font, bold: r.bold, italic: r.italic))))
        }
        return out
    }

    /// The bold/italic face of a font. Fonts without an italic (OpenDyslexic, Space Grotesk) get a slant instead.
    static func styledFont(_ font: CTFont, bold: Bool, italic: Bool) -> CTFont {
        guard bold || italic else { return font }
        var f = font
        if bold {
            let name = CTFontCopyPostScriptName(font) as String
            if name.hasPrefix("OpenDyslexic"), let d = dyslexicFont(CTFontGetSize(font), bold: true) { f = d }
            else if let b = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, .traitBold, .traitBold) { f = b }
        }
        if italic {
            if let i = CTFontCreateCopyWithSymbolicTraits(f, 0, nil, .traitItalic, .traitItalic) {
                f = i
            } else {
                var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
                f = CTFontCreateCopyWithAttributes(f, CTFontGetSize(f), &slant, nil)
            }
        }
        return f
    }

    static func width(_ s: String, font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(ctLine(s, font: font, color: Palette.ink), nil, nil, nil))
    }

    /// Draws text vertically centred in a line box whose top left is `at`; squeezes it to `maxWidth`. Returns its width.
    @discardableResult
    static func drawText(_ s: String, font: CTFont, color: CGColor, at: CGPoint, boxHeight: CGFloat, maxWidth: CGFloat? = nil, ctx: CGContext) -> CGFloat {
        let l = ctLine(s, font: font, color: color)
        let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
        // Centre on the capitals and x-height rather than the font's full box: OpenDyslexic's descent is very deep.
        let cap = CTFontGetCapHeight(font)
        let baseline = at.y + boxHeight / 2 + cap / 2
        ctx.saveGState()
        ctx.translateBy(x: at.x, y: baseline)
        var shown = w
        if let maxWidth, w > maxWidth, w > 0 {
            ctx.scaleBy(x: maxWidth / w, y: 1)
            shown = maxWidth
        }
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(l, ctx)
        ctx.restoreGState()
        return shown
    }

    static func drawCentered(_ s: String, font: CTFont, color: CGColor, center: CGPoint, ctx: CGContext) {
        let l = ctLine(s, font: font, color: color)
        let b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: center.x - b.midX, y: center.y + b.midY)
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }
}
