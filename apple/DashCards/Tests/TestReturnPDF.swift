import CoreGraphics
import Foundation
import DashCardsCore

/// Handing graded tests back: every student's marked paper in one PDF (or a PDF each), for one
/// class or several, and the marks alone, to print onto one class's original stack. Each student's
/// grade uses the curve that applies to them (their class's own, else the course's). The drawing is TestMarkSheet and
/// TestReturnOverlay in DashCardsCore.
enum TestReturnPDF {
    /// The class in the order its copies were printed (TestPDF.make: by name).
    static func printedOrder(_ classId: UUID, in lib: Library) -> [Enrollment] {
        lib.roster(classId).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// "B+", or "Curved to 88% · B+", for a fully graded student.
    static func gradeLine(_ test: PaperTest, _ s: TestSubmission?, scale: GradingScale, curve: TestCurve?) -> String? {
        guard let p = TestResults.percent(test, s) else { return nil }
        if let c = TestResults.curvedPercent(test, s, curve: curve) {
            return "Curved to \(formatPoints((c * 10).rounded() / 10))% · \(scale.label(for: c))"
        }
        return scale.label(for: p)
    }

    /// The classes' students in the order their copies were printed, class after class.
    static func printedOrder(_ classIds: [UUID], in lib: Library) -> [Enrollment] { classIds.flatMap { printedOrder($0, in: lib) } }

    /// "3rd Period Logic".
    static func className(_ classId: UUID, in lib: Library) -> String { lib.classGroup(classId).map(lib.displayName) ?? "" }

    /// One student's marked paper, with the key and their grade.
    static func sheet(_ test: PaperTest, _ e: Enrollment, in lib: Library, className: String, scale: GradingScale, curve: TestCurve?) -> TestMarkSheet {
        let s = lib.submission(test: test.id, enrollment: e.id)
        var sheet = TestMarkSheet(test: test, layout: TestPDF.layout(test, studentId: e.studentId, in: lib), submission: s,
                                  studentName: e.name, className: className)
        sheet.includeKey = true
        sheet.gradeLine = gradeLine(test, s, scale: scale, curve: curve)
        return sheet
    }

    /// Every scanned student's marked paper in these classes, back to back (class by class, by name), each starting on a new page.
    static func gradedTests(test: PaperTest, classIds: [UUID], library lib: Library, fileName: String) throws -> URL {
        TestPDF.registerFonts
        let scale = lib.gradingScale(course: test.courseId)
        let sheets = printedOrder(classIds, in: lib).filter { lib.submission(test: test.id, enrollment: $0.id) != nil }
            .map { sheet(test, $0, in: lib, className: className($0.classId, in: lib), scale: scale, curve: test.curve(forClass: $0.classId)?.curve) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(ExportButton.safeName(fileName)).pdf")
        var box = CGRect(origin: .zero, size: TestMarkSheet.pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: fileName, kCGPDFContextCreator as String: "DashCards"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { ctx.closePDF() }
        for sheet in sheets {
            let image = TestMarkSheetPDF.answerImage(for: sheet)
            for i in 0..<sheet.pageCount {
                ctx.beginPDFPage(nil)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: TestMarkSheet.pageSize.height)
                ctx.scaleBy(x: 1, y: -1)
                defer { ctx.restoreGState(); ctx.endPDFPage() }
                try sheet.draw(page: i, image: image, in: ctx)
            }
        }
        if sheets.isEmpty { ctx.beginPDFPage(nil); ctx.endPDFPage() }
        return url
    }

    /// A folder with a PDF per scanned student ("Ada Lovelace.pdf"), to send one by one.
    static func gradedTestsFolder(test: PaperTest, classIds: [UUID], library lib: Library, folderName: String) throws -> URL {
        TestPDF.registerFonts
        let scale = lib.gradingScale(course: test.courseId)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(ExportButton.safeName(folderName), isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var used = Set<String>()
        for e in printedOrder(classIds, in: lib) where lib.submission(test: test.id, enrollment: e.id) != nil {
            let cls = className(e.classId, in: lib)
            let sheet = sheet(test, e, in: lib, className: cls, scale: scale, curve: test.curve(forClass: e.classId)?.curve)
            var name = ExportButton.safeName("\(e.name) - \(test.displayName)")
            // The same name twice (in two periods, or two students alike): add the class, then the card.
            if used.contains(name) { name = ExportButton.safeName("\(e.name) - \(test.displayName) - \(lib.classGroup(e.classId)?.name ?? "")") }
            if used.contains(name) { name += " (\(e.card))" }
            used.insert(name)
            try sheet.writePDF(to: dir.appendingPathComponent("\(name).pdf"), title: name, image: TestMarkSheetPDF.answerImage(for: sheet))
        }
        return dir
    }

    /// How the stack of originals is sorted when it goes back in the printer.
    enum StackOrder: String, CaseIterable, Identifiable {
        /// By name, as the class's copies were printed.
        case printed
        /// In the order the students' papers were last scanned.
        case scanned
        var id: String { rawValue }
        var title: String { self == .printed ? "By name, as printed" : "As scanned" }
    }

    /// The scanned students, in the stack's order.
    static func stack(_ test: PaperTest, classId: UUID, in lib: Library, order: StackOrder) -> [Enrollment] {
        let scanned = printedOrder(classId, in: lib).compactMap { e in lib.submission(test: test.id, enrollment: e.id).map { (e, $0.scannedAt) } }
        switch order {
        case .printed: return scanned.map(\.0)
        case .scanned: return scanned.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 < $1.element.1 : $0.offset < $1.offset }.map(\.element.0)
        }
    }

    /// The marks alone, page for page with the stack of scanned students' originals (see TestReturnOverlay).
    /// `firstPageOnly` makes one page, to try the printer with.
    static func overlay(test: PaperTest, classId: UUID, library lib: Library, order: StackOrder, fileName: String, firstPageOnly: Bool = false) throws -> URL {
        TestPDF.registerFonts
        let scale = lib.gradingScale(course: test.courseId), curve = test.curve(forClass: classId)?.curve
        let copies = stack(test, classId: classId, in: lib, order: order).map { e in
            let s = lib.submission(test: test.id, enrollment: e.id)
            return TestReturnOverlay(test: test, layout: TestPDF.layout(test, studentId: e.studentId, in: lib), submission: s,
                                     gradeLine: gradeLine(test, s, scale: scale, curve: curve))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(ExportButton.safeName(fileName)).pdf")
        try TestReturnOverlay.write(copies, doubleSided: (test.printSettings ?? .standard).doubleSided, firstPageOnly: firstPageOnly,
                                    title: fileName, to: url)
        return url
    }

    /// Pages in the stack of scanned students' originals, for the instructions.
    static func stackPages(test: PaperTest, classId: UUID, library lib: Library) -> Int {
        let copies = stack(test, classId: classId, in: lib, order: .printed).map {
            TestReturnOverlay(test: test, layout: TestPDF.layout(test, studentId: $0.studentId, in: lib), submission: nil)
        }
        return TestReturnOverlay.pageCount(copies, doubleSided: (test.printSettings ?? .standard).doubleSided)
    }
}
