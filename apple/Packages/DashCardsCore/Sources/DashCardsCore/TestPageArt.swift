// Draws one page of a paper test from its TestLayout: black on white, for
// printing. The app's TestPDF draws every page with this; tests draw it into
// a bitmap to check the scanner reads what was printed.

import CoreGraphics
import CoreImage
import CoreText
import Foundation

public enum TestPageArt {
    /// Draws a page into a top-down context (y grows downwards) the size of `TestLayout.pageSize`.
    /// - studentName: printed after "Name:"; nil leaves a line to write on.
    /// - enrollmentId: goes in the corner codes (`TestPageCode.blank` for an unnamed copy).
    public static func draw(page: TestLayout.Page, of layout: TestLayout, studentName: String?, className: String? = nil,
                            enrollmentId: UUID, in ctx: CGContext) {
        let size = TestLayout.pageSize
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))

        // Corner codes, and fine registration ticks along the edges (the scanner aligns to the codes).
        for corner in 0..<4 {
            let code = TestPageCode(testId: layout.testId, enrollmentId: enrollmentId, page: page.number, corner: corner)
            drawQR(code.payload, in: TestLayout.qrRect(corner: corner), ctx: ctx)
        }
        ctx.setFillColor(gray: 0.62, alpha: 1)
        for m in TestLayout.timingMarks {
            let tick = m.width > m.height
                ? CGRect(x: m.minX, y: m.midY - 0.6, width: m.width * 0.7, height: 1.2)
                : CGRect(x: m.midX - 0.6, y: m.minY, width: 1.2, height: m.height * 0.7)
            ctx.fill(tick)
        }

        // Header: the DashCards mark, the title (from the layout), the page counter, and the student's name box.
        drawMark(in: CGRect(x: TestLayout.headerRect.minX, y: TestLayout.headerRect.minY + 1, width: 20, height: 20), ctx: ctx)
        let nameBox = CGRect(x: TestLayout.nameOrigin.x - 6, y: TestLayout.nameOrigin.y - 3, width: 300, height: 20)
        ctx.setFillColor(red: 0.965, green: 0.969, blue: 0.969, alpha: 1)
        ctx.addPath(CGPath(roundedRect: nameBox, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(red: 0.89, green: 0.906, blue: 0.906, alpha: 1)
        ctx.setLineWidth(0.75)
        ctx.addPath(CGPath(roundedRect: nameBox, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.strokePath()
        let labelWidth = drawText("NAME", font: systemFont(7.5, bold: true), gray: 0.42, at: CGPoint(x: TestLayout.nameOrigin.x, y: TestLayout.nameOrigin.y),
                                  boxHeight: 14, ctx: ctx)
        let nameX = TestLayout.nameOrigin.x + labelWidth + 8
        if let studentName {
            var shown = studentName
            if let className, !className.isEmpty { shown += "  ·  \(className)" }
            _ = drawText(shown, font: systemFont(11.5, bold: true), gray: 0.08, at: CGPoint(x: nameX, y: TestLayout.nameOrigin.y),
                         boxHeight: 14, maxWidth: nameBox.maxX - nameX - 8, ctx: ctx)
        }
        if page.number == 1 && layout.totalPoints > 0 {
            let pts = layout.totalPoints == layout.totalPoints.rounded() ? "\(Int(layout.totalPoints))" : String(format: "%.1f", layout.totalPoints)
            let text = "\(pts) points"
            let f = systemFont(9.5, bold: false)
            _ = drawText(text, font: f, gray: 0.42, at: CGPoint(x: TestLayout.headerRect.maxX - width(text, font: f), y: TestLayout.nameOrigin.y),
                         boxHeight: 14, ctx: ctx)
        }
        ctx.setStrokeColor(red: 0.89, green: 0.906, blue: 0.906, alpha: 1)
        ctx.setLineWidth(1)
        let ruleY = TestLayout.contentRect.minY - 16
        ctx.move(to: CGPoint(x: TestLayout.contentRect.minX, y: ruleY))
        ctx.addLine(to: CGPoint(x: TestLayout.contentRect.maxX, y: ruleY))
        ctx.strokePath()

        for line in page.lines { draw(line, ctx: ctx) }

        for region in page.regions {
            for b in region.bubbles {
                ctx.setStrokeColor(gray: 0.08, alpha: 1)
                ctx.setLineWidth(1)
                ctx.strokeEllipse(in: b.rect)
                drawCentered(b.label, font: displayFont(b.radius * 1.0), gray: 0.55, center: b.center, ctx: ctx)
            }
            guard let box = region.answerRect else { continue }
            ctx.setStrokeColor(red: 0.796, green: 0.824, blue: 0.824, alpha: 1)
            ctx.setLineWidth(0.9)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.strokePath()
            if region.ruledLines > 0 {
                ctx.setStrokeColor(red: 0.89, green: 0.906, blue: 0.906, alpha: 1)
                ctx.setLineWidth(0.6)
                for k in 1..<max(1, region.ruledLines) {
                    let y = box.minY + 4 + CGFloat(k) * TestLayout.ruleSpacing
                    ctx.move(to: CGPoint(x: box.minX + 12, y: y))
                    ctx.addLine(to: CGPoint(x: box.maxX - 12, y: y))
                }
                ctx.strokePath()
            }
            if region.continues {
                let font = systemFont(9, bold: false)
                let text = "Continued on the next page →"
                let w = width(text, font: font)
                _ = drawText(text, font: font, gray: 0.42, at: CGPoint(x: box.maxX - w, y: box.maxY + 3), boxHeight: 12, ctx: ctx)
            }
        }
    }

    /// The DashCards mark: an ink rounded card with four white bars.
    static func drawMark(in r: CGRect, ctx: CGContext) {
        let u = r.width / 70
        ctx.setFillColor(red: 0.078, green: 0.078, blue: 0.078, alpha: 1)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 14 * u, cornerHeight: 14 * u, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(gray: 1, alpha: 1)
        for b in [(12, 12, 28, 12), (46, 12, 12, 30), (12, 34, 12, 12), (28, 46, 30, 12)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let rect = CGRect(x: r.minX + b.0 * u, y: r.minY + b.1 * u, width: b.2 * u, height: b.3 * u)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 6 * u, cornerHeight: 6 * u, transform: nil))
            ctx.fillPath()
        }
    }

    /// A page that pads a student's copy to an even count, so double-sided copies never share a sheet.
    public static func drawBlankPage(in ctx: CGContext) {
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: TestLayout.pageSize))
        let c = CGPoint(x: TestLayout.pageSize.width / 2, y: TestLayout.pageSize.height / 2)
        drawMark(in: CGRect(x: c.x - 10, y: c.y - 34, width: 20, height: 20), ctx: ctx)
        drawCentered("This page is intentionally blank.", font: systemFont(10, bold: false), gray: 0.5, center: c, ctx: ctx)
    }

    /// A page as a white RGB bitmap at `scale` pixels per point (for previews and tests).
    public static func render(page: TestLayout.Page, of layout: TestLayout, studentName: String?, enrollmentId: UUID,
                              scale: CGFloat = 2, extra: ((CGContext) -> Void)? = nil) -> CGImage? {
        let w = Int(TestLayout.pageSize.width * scale), h = Int(TestLayout.pageSize.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        draw(page: page, of: layout, studentName: studentName, enrollmentId: enrollmentId, in: ctx)
        extra?(ctx)
        return ctx.makeImage()
    }

    // MARK: QR codes

    /// The modules of a QR code (error correction M), without its quiet zone: true = dark.
    public static func qrModules(_ payload: String) -> [[Bool]]? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { return nil }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var px = [UInt8](repeating: 255, count: w * h)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        context.render(image, toBitmap: &px, rowBytes: w, bounds: image.extent, format: .L8, colorSpace: nil)
        // Trim the generator's quiet zone.
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[y * w + x] < 128 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= minX, maxY >= minY else { return nil }
        // Rows come out top row first (CoreImage renders the top of the image first into the bitmap).
        return (minY...maxY).map { y in (minX...maxX).map { x in px[y * w + x] < 128 } }
    }

    private static let qrCache = NSCache<NSString, QRBox>()
    private final class QRBox { let m: [[Bool]]; init(_ m: [[Bool]]) { self.m = m } }

    static func drawQR(_ payload: String, in rect: CGRect, ctx: CGContext) {
        let modules: [[Bool]]
        if let cached = qrCache.object(forKey: payload as NSString) { modules = cached.m } else {
            guard let m = qrModules(payload) else { return }
            qrCache.setObject(QRBox(m), forKey: payload as NSString)
            modules = m
        }
        let n = CGFloat(modules.count)
        let u = rect.width / n
        ctx.setFillColor(gray: 0, alpha: 1)
        for (y, row) in modules.enumerated() {
            var x = 0
            while x < row.count {
                guard row[x] else { x += 1; continue }
                var end = x
                while end + 1 < row.count && row[end + 1] { end += 1 }
                // Slightly overlapping runs, so no hairline gaps show between modules.
                ctx.fill(CGRect(x: rect.minX + CGFloat(x) * u, y: rect.minY + CGFloat(y) * u, width: CGFloat(end - x + 1) * u, height: u + 0.02))
                x = end + 1
            }
        }
    }

    // MARK: Text

    /// The system font (SF Pro) for text.
    public static func systemFont(_ size: CGFloat, bold: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    /// Space Grotesk Bold for item numbers and bubble letters (the app registers the font; Helvetica Bold otherwise).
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

    static func font(for style: TestLayout.Line.Style, size: CGFloat) -> CTFont {
        switch style {
        case .title: displayFont(size)
        case .number: displayFont(size * 0.85)
        case .section: systemFont(size, bold: true)
        default: systemFont(size, bold: false)
        }
    }

    static func gray(for style: TestLayout.Line.Style) -> CGFloat {
        switch style {
        case .title, .number, .prompt, .option: 0
        case .instructions: 0.2
        case .points, .caption: 0.42
        case .section: 0.42
        }
    }

    static func draw(_ line: TestLayout.Line, ctx: CGContext) {
        let f = font(for: line.style, size: line.size)
        if line.style == .number {
            // Question numbers sit in small ink tiles, like the app's letter tiles and card chips.
            let tile = CGRect(x: line.origin.x, y: line.origin.y - 1, width: 20, height: 18)
            ctx.setFillColor(red: 0.078, green: 0.078, blue: 0.078, alpha: 1)
            ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.fillPath()
            drawCentered(line.text, font: f, gray: 1, center: CGPoint(x: tile.midX, y: tile.midY), ctx: ctx)
            return
        }
        if line.style == .section {
            // Small spaced capitals with a hairline after them.
            let w = drawText(line.text, font: f, gray: gray(for: .section), at: line.origin, boxHeight: 14, ctx: ctx)
            ctx.setStrokeColor(red: 0.89, green: 0.906, blue: 0.906, alpha: 1)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: line.origin.x + w + 10, y: line.origin.y + 7))
            ctx.addLine(to: CGPoint(x: TestLayout.contentRect.maxX, y: line.origin.y + 7))
            ctx.strokePath()
            return
        }
        let box: CGFloat = line.style == .prompt || line.style == .option ? TestLayout.lineHeight : line.size * 1.3
        // The layout wrapped with a width estimate; never let real text run past it.
        let budget = TestLayout.estimateWidth(line.text, line.size, line.style == .title)
        var x = line.origin.x
        if let w = line.alignRightWidth { x = line.origin.x + w - min(width(line.text, font: f), budget) }
        _ = drawText(line.text, font: f, gray: gray(for: line.style), at: CGPoint(x: x, y: line.origin.y), boxHeight: box, maxWidth: budget, ctx: ctx)
    }

    private static func ctLine(_ s: String, font: CTFont, gray: CGFloat) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    }

    static func width(_ s: String, font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(ctLine(s, font: font, gray: 0), nil, nil, nil))
    }

    /// Draws text vertically centred in a line box whose top left is `at`; squeezes it to `maxWidth`. Returns its width.
    @discardableResult
    static func drawText(_ s: String, font: CTFont, gray: CGFloat, at: CGPoint, boxHeight: CGFloat, maxWidth: CGFloat? = nil, ctx: CGContext) -> CGFloat {
        let l = ctLine(s, font: font, gray: gray)
        let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let baseline = at.y + boxHeight / 2 + (ascent - descent) / 2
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

    static func drawCentered(_ s: String, font: CTFont, gray: CGFloat, center: CGPoint, ctx: CGContext) {
        let l = ctLine(s, font: font, gray: gray)
        let b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: center.x - b.midX, y: center.y + b.midY)
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }
}
