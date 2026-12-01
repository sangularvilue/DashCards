import CoreGraphics
import CoreText
import Foundation
import DashCardsCore

/// Printable answer cards as a US Letter PDF: the same design as the web app.
enum CardPDF {
    enum Size: String, CaseIterable, Identifiable {
        case standard, large
        var id: String { rawValue }
        /// Card side in inches.
        var inches: CGFloat { self == .standard ? 5.25 : 8 }
        var perPage: Int { self == .standard ? 2 : 1 }
        var label: String { self == .standard ? "Standard, 2 per page (5.25 in)" : "Large, 1 per page (8 in)" }
    }

    struct Card {
        var number: Int
        var label: String
        /// Printed large under the card when it has a page to itself, so students can find their own.
        var name: String? = nil
    }

    static func make(for roster: [Enrollment], size: Size, title: String) throws -> URL {
        try make(cards: roster.sorted { $0.card < $1.card }.map { Card(number: $0.card, label: "\($0.card) · \($0.name)", name: $0.name) },
                 size: size, fileName: "\(title) cards")
    }

    static func make(cards: [Card], size: Size, fileName: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).pdf")
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &page, [kCGPDFContextTitle as String: fileName] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let side = size.inches * 72
        let margin = CardArt.marginCells(cardCm: Double(size.inches * 2.54))
        let gap = (page.height - side * CGFloat(size.perPage)) / CGFloat(size.perPage + 1)
        for (i, card) in cards.enumerated() {
            let slot = i % size.perPage
            if slot == 0 { ctx.beginPDFPage(nil) }
            ctx.saveGState()
            // Work top-down (y grows downwards) like the screen.
            ctx.translateBy(x: 0, y: page.height)
            ctx.scaleBy(x: 1, y: -1)
            let origin = CGPoint(x: (page.width - side) / 2, y: gap + CGFloat(slot) * (side + gap))
            draw(card, in: CGRect(origin: origin, size: CGSize(width: side, height: side)), marginCells: margin, ctx: ctx)
            if size.perPage == 1, let name = card.name {
                let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
                let below = CGPoint(x: page.width / 2, y: origin.y + side + gap / 2)
                drawText("\(name) · card \(card.number)", font: font, gray: 0.35, center: below, degrees: 0, ctx: ctx)
            }
            ctx.restoreGState()
            if slot == size.perPage - 1 || i == cards.count - 1 { ctx.endPDFPage() }
        }
        ctx.closePDF()
        return url
    }

    /// Draws one card into `rect` of a top-down context.
    static func draw(_ card: Card, in rect: CGRect, marginCells m: CGFloat, ctx: CGContext) {
        let cells = CGFloat(CodeFamily.standard.size) + 2 * m
        let unit = rect.width / cells
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        // Cut line
        ctx.setStrokeColor(CGColor(gray: 0.72, alpha: 1))
        ctx.setLineWidth(0.75)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.stroke(rect)
        ctx.setLineDash(phase: 0, lengths: [])
        // Code
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: unit, y: unit)
        ctx.addPath(CardArt.codePath(card: card.number, origin: CGPoint(x: m, y: m)))
        ctx.setFillColor(CGColor(gray: 0.067, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
        // Answer letters, light grey, each upright when its edge is on top
        let letterFont = CTFontCreateWithName("Helvetica-Bold" as CFString, min(0.75, m * 0.36) * unit, nil)
        for p in CardArt.letterPlacements(marginCells: m) {
            let at = CGPoint(x: rect.minX + p.center.x * unit, y: rect.minY + p.center.y * unit)
            drawText(p.letter, font: letterFont, gray: 0.71, center: at, degrees: p.degrees, ctx: ctx)
        }
        // Card number and name, small, in the top-left corner
        let labelFont = CTFontCreateWithName("Helvetica" as CFString, 0.34 * unit, nil)
        drawText(card.label, font: labelFont, gray: 0.6, topLeft: CGPoint(x: rect.minX + 0.4 * unit, y: rect.minY + 0.3 * unit), ctx: ctx)
    }

    private static func line(_ s: String, font: CTFont, gray: CGFloat) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    }

    private static func drawText(_ s: String, font: CTFont, gray: CGFloat, center: CGPoint, degrees: CGFloat, ctx: CGContext) {
        let l = line(s, font: font, gray: gray)
        let b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: degrees * .pi / 180)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1) // upright text in a top-down context
        ctx.textPosition = CGPoint(x: -b.midX, y: b.midY)
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }

    private static func drawText(_ s: String, font: CTFont, gray: CGFloat, topLeft: CGPoint, ctx: CGContext) {
        let l = line(s, font: font, gray: gray)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: topLeft.x, y: topLeft.y + CTFontGetAscent(font))
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }
}
