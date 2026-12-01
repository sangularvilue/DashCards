import CoreGraphics
import CoreText
import Foundation
import DashCardsCore

/// Printable paper tests as a US Letter PDF: one named copy per student, with
/// their name and identifying codes on every page. See TestLayout for where
/// everything goes and TestPageArt for how a page is drawn.
enum TestPDF {
    /// Every student's copy back to back. Each copy starts on a new sheet: copies are
    /// padded to an even number of pages so double-sided printing never mixes students.
    static func make(test: PaperTest, roster: [Enrollment], className: String) throws -> URL {
        let copies = roster.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { (name: Optional($0.name), enrollment: $0.id) }
        return try write(test: test, copies: copies, className: className, fileName: "\(test.name) - \(className)", padToEven: true)
    }

    /// One unnamed copy, to look over before printing (its codes say "no student").
    static func blank(test: PaperTest) throws -> URL {
        try write(test: test, copies: [(nil, TestPageCode.blank)], className: nil, fileName: "\(test.name) - blank", padToEven: false)
    }

    private static func write(test: PaperTest, copies: [(name: String?, enrollment: UUID)], className: String?,
                              fileName: String, padToEven: Bool) throws -> URL {
        registerFonts
        let safe = fileName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).pdf")
        var box = CGRect(origin: .zero, size: TestLayout.pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: fileName, kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let layout = TestLayout(test: test)
        for copy in copies {
            for page in layout.pages {
                begin(ctx)
                TestPageArt.draw(page: page, of: layout, studentName: copy.name, className: className, enrollmentId: copy.enrollment, in: ctx)
                end(ctx)
            }
            if padToEven && layout.pageCount % 2 == 1 {
                begin(ctx)
                TestPageArt.drawBlankPage(in: ctx)
                end(ctx)
            }
        }
        ctx.closePDF()
        return url
    }

    /// Pages are drawn top-down, like the screen.
    private static func begin(_ ctx: CGContext) {
        ctx.beginPDFPage(nil)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: TestLayout.pageSize.height)
        ctx.scaleBy(x: 1, y: -1)
    }

    private static func end(_ ctx: CGContext) {
        ctx.restoreGState()
        ctx.endPDFPage()
    }

    /// Space Grotesk for item numbers and bubble letters.
    private static let registerFonts: Void = {
        if let url = Bundle.main.url(forResource: "SpaceGrotesk", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
}
