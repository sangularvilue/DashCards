import Foundation
import DashCardsCore

/// Results sheets as a US Letter PDF: a page (or more) per student, each in that
/// student's print style. The drawing is TestResultsSheet in DashCardsCore.
enum TestResultsPDF {
    static func make(test: PaperTest, className: String, rows: [ResultRow], fileName: String) throws -> URL {
        TestPDF.registerFonts
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).pdf")
        try TestResultsSheet.write(test: test, title: test.displayName, className: className, rows: rows, to: url)
        return url
    }

    /// The print style a student's sheets use: the one their test was printed with.
    static func style(_ test: PaperTest, studentId: UUID, in lib: Library) -> StudentPrintStyle {
        (test.printSettings ?? .standard).printedStyles[studentId] ?? lib.printStyle(ofStudent: studentId)
    }
}
