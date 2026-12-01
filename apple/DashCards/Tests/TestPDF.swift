import CoreGraphics
import CoreText
import Foundation
import DashCardsCore

/// Printable paper tests as a US Letter PDF: one named copy per student, with
/// their name and identifying codes on every page. See TestLayout for where
/// everything goes and TestPageArt for how a page is drawn.
enum TestPDF {
    /// Gives the test and class their numbers (printed as codes) and notes each student's print style,
    /// so the scanner lays pages out exactly as they were printed. Call before printing a class's copies.
    /// `settings` replaces the test's print settings (keeping the styles already printed); `only` limits
    /// the styles noted to these enrollments, for make-up copies.
    @MainActor @discardableResult
    static func prepare(testId: UUID, classId: UUID, store: LibraryStore, settings new: TestPrintSettings? = nil, only: Set<UUID>? = nil) -> Library? {
        store.update { lib -> Library in
            _ = lib.testNumber(of: testId)
            _ = lib.periodNumber(of: classId)
            if var t = lib.test(testId) {
                var settings = t.printSettings ?? .standard
                if var new {
                    new.printedStyles = settings.printedStyles
                    settings = new
                }
                for e in lib.roster(classId) where only?.contains(e.id) ?? true {
                    settings.printedStyles[e.studentId] = lib.printStyle(ofStudent: e.studentId)
                }
                t.printSettings = settings
                lib.save(t)
            }
            return lib
        }
    }

    /// The layout of one student's copy: the test's print settings and the style the student was printed with.
    static func layout(_ test: PaperTest, studentId: UUID?, in lib: Library) -> TestLayout {
        let settings = test.printSettings ?? .standard
        let style = studentId.map { settings.printedStyles[$0] ?? lib.printStyle(ofStudent: $0) } ?? .standard
        return TestLayout(test: test, settings: settings, style: style)
    }

    /// Every student's copy back to back (or just `only` these, for make-up copies). With double-sided
    /// printing each copy is padded to an even number of pages so students never share a sheet.
    static func make(test: PaperTest, classId: UUID, library lib: Library, only: Set<UUID>? = nil) throws -> URL {
        var lib = lib
        let number = lib.testNumber(of: test.id) ?? 1, period = lib.periodNumber(of: classId) ?? 1
        let test = lib.test(test.id) ?? test
        let className = lib.classGroup(classId).map(lib.displayName) ?? ""
        let roster = lib.roster(classId).filter { only?.contains($0.id) ?? true }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let copies = roster.map { Copy(name: $0.name, card: $0.card, period: period, layout: layout(test, studentId: $0.studentId, in: lib)) }
        return try write(test: test, testNumber: number, copies: copies, className: className, fileName: "\(test.name) - \(className)")
    }

    /// One unnamed copy to look over; it has no student or class codes, so it can't be scanned.
    static func blank(test: PaperTest, library lib: Library) throws -> URL {
        let copy = Copy(name: nil, card: nil, period: nil, layout: layout(test, studentId: nil, in: lib))
        return try write(test: test, testNumber: test.number ?? 1, copies: [copy], className: nil, fileName: "\(test.name) - blank")
    }

    struct Copy {
        var name: String?
        var card: Int?
        var period: Int?
        var layout: TestLayout
    }

    static func write(test: PaperTest, testNumber: Int, copies: [Copy], className: String?, fileName: String) throws -> URL {
        registerFonts
        let safe = fileName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).pdf")
        var box = CGRect(origin: .zero, size: TestLayout.pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: fileName, kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let padToEven = (test.printSettings ?? .standard).doubleSided && copies.count > 1
        for copy in copies {
            for page in copy.layout.pages {
                begin(ctx)
                defer { end(ctx) }
                try TestPageArt.draw(page: page, of: copy.layout, testNumber: testNumber, card: copy.card, period: copy.period,
                                     studentName: copy.name, className: className, in: ctx)
            }
            if padToEven && copy.layout.pageCount % 2 == 1 {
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

    /// Space Grotesk for item numbers and bubble letters; OpenDyslexic for students who print with it.
    static let registerFonts: Void = {
        for (name, ext) in [("SpaceGrotesk", "ttf"), ("OpenDyslexic-Regular", "otf"), ("OpenDyslexic-Bold", "otf")] {
            if let url = Bundle.main.url(forResource: name, withExtension: ext) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()
}
