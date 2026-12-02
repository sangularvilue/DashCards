import UniformTypeIdentifiers
import CoreGraphics
import ImageIO
import PDFKit
import SwiftUI
import DashCardsCore

/// "Show the paper": one student's own copy of a test with their answers marked
/// on it (see TestMarkSheet in DashCardsCore), as a PDF to look at, print or share.
enum TestMarkSheetPDF {
    /// The sheet for one student. `label` replaces their name while grading is anonymous.
    static func sheet(test: PaperTest, enrollment e: Enrollment, label: String?, library lib: Library) -> TestMarkSheet {
        let className = lib.classGroup(e.classId).map(lib.displayName)
        return TestMarkSheet(test: test, layout: TestPDF.layout(test, studentId: e.studentId, in: lib),
                             submission: lib.submission(test: test.id, enrollment: e.id),
                             studentName: label == nil ? e.name : nil, className: label ?? className)
    }

    static func make(test: PaperTest, enrollment e: Enrollment, label: String?, library lib: Library) throws -> URL {
        TestPDF.registerFonts
        let sheet = sheet(test: test, enrollment: e, label: label, library: lib)
        let name = "\(test.displayName) - \(label ?? e.name) - marked"
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        try sheet.writePDF(to: url, title: name, image: answerImage(for: sheet))
        return url
    }

    /// Loads a written answer's picture from TestScanStore. An answer that runs over several pages
    /// is stored part by part ("<submission>/<item>-partN.jpg") and stacked as the item's picture;
    /// each part goes in its own box (cut from the stacked picture if the parts aren't there).
    static func answerImage(for sheet: TestMarkSheet) -> TestMarkSheet.AnswerImage {
        let submission = sheet.submission
        return { itemId, part, count in
            guard let s = submission, let rel = s.responses[itemId]?.image else { return nil }
            guard count > 1 else { return load(rel) }
            func partPath(_ i: Int) -> String { "\(s.id.uuidString)/\(itemId.uuidString)-part\(i + 1).jpg" }
            if let img = load(partPath(part)) { return img }
            // Parts are stored but not this one: it wasn't scanned.
            if (0..<count).contains(where: { FileManager.default.fileExists(atPath: TestScanStore.url(for: partPath($0)).path) }) { return nil }
            return load(rel).flatMap { TestMarkSheet.slice($0, part: part, heights: sheet.partHeights(itemId)) }
        }
    }

    private static func load(_ rel: String) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(TestScanStore.url(for: rel) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// The system print dialog for a PDF, in colour (right and wrong are coloured). `actualSize` prints at 100%
    /// instead of fitting the page to the printable area, for marks that must land on printed paper.
    @MainActor
    static func print(_ url: URL, jobName: String, actualSize: Bool = false) {
        #if os(macOS)
        guard let doc = PDFDocument(url: url) else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        if actualSize {
            // The tests were printed on US Letter; the marks must land where the questions are.
            info.paperSize = NSSize(width: 612, height: 792)
            info.isHorizontallyCentered = false
            info.isVerticallyCentered = false
        }
        guard let op = doc.printOperation(for: info, scalingMode: actualSize ? .pageScaleNone : .pageScaleToFit, autoRotate: false) else { return }
        op.jobTitle = jobName
        op.showsPrintPanel = true
        if let window = NSApp.keyWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = jobName
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
        #endif
    }
}

/// Which student's paper to show.
struct MarkSheetTarget: Identifiable, Hashable {
    let testId: UUID
    let enrollmentId: UUID
    /// "Student 7" while grading is anonymous; nil shows their name.
    var label: String?
    var id: String { testId.uuidString + enrollmentId.uuidString }
}

extension View {
    func markSheetPresenter(_ target: Binding<MarkSheetTarget?>) -> some View {
        sheet(item: target) { t in
            TestMarkSheetView(target: t)
            #if os(macOS)
                .frame(minWidth: 760, idealWidth: 860, minHeight: 700, idealHeight: 900)
            #endif
        }
    }
}

/// "Show the paper" in a grading view: a small icon button.
struct ShowPaperButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "doc.text.magnifyingglass").font(.system(size: 14)).frame(width: 28, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.textMuted)
            .help("Show the paper: their copy with answers, points and your comments")
            .accessibilityLabel("Show the paper")
    }
}

/// The marked paper, page by page: zoomable, with Print… and Share PDF (for a parent meeting).
struct TestMarkSheetView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: MarkSheetTarget
    @State private var url: URL?
    @State private var error: String?

    var body: some View {
        let lib = store.library
        let test = lib.test(target.testId)
        let e = lib.enrollments.first { $0.id == target.enrollmentId }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DashCardsMark(size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.label ?? e?.name ?? "Student").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(test.map { "\($0.displayName) · marked paper" } ?? "").font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
                }
                Spacer(minLength: 12)
                if let url {
                    Button { TestMarkSheetPDF.print(url, jobName: url.deletingPathExtension().lastPathComponent) } label: {
                        Label("Print…", systemImage: "printer")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut("p", modifiers: .command)
                    ExportButton("Save PDF", systemImage: "square.and.arrow.down", type: .pdf,
                                 fileName: url.deletingPathExtension().lastPathComponent) { url }
                }
                Button("Done") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Theme.window)
            Divider().overlay(Theme.line)
            Group {
                if let url {
                    PDFPages(url: url)
                } else if let error {
                    ContentUnavailableView("Couldn't draw the paper", systemImage: "doc.text", description: Text(error))
                } else if test == nil || e == nil {
                    ContentUnavailableView("This test or student was deleted", systemImage: "doc.text")
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        }
        .task(id: target) {
            guard let test, let e else { return }
            do { url = try TestMarkSheetPDF.make(test: test, enrollment: e, label: target.label, library: lib) } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// PDF pages, zoomable (pinch, or ⌘+ and ⌘− on the Mac).
private struct PDFPages: View {
    let url: URL
    var body: some View { Representable(url: url) }

    #if os(macOS)
    struct Representable: NSViewRepresentable {
        let url: URL
        func makeNSView(context: Context) -> PDFView { configure(PDFView()) }
        func updateNSView(_ view: PDFView, context: Context) { load(view) }
    }
    #else
    struct Representable: UIViewRepresentable {
        let url: URL
        func makeUIView(context: Context) -> PDFView { configure(PDFView()) }
        func updateUIView(_ view: PDFView, context: Context) { load(view) }
    }
    #endif
}

extension PDFPages.Representable {
    func configure(_ view: PDFView) -> PDFView {
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.minScaleFactor = 0.25
        view.maxScaleFactor = 6
        #if os(macOS)
        view.backgroundColor = NSColor(Theme.canvas)
        #else
        view.backgroundColor = UIColor(Theme.canvas)
        #endif
        load(view)
        return view
    }

    func load(_ view: PDFView) {
        guard view.document?.documentURL != url else { return }
        view.document = PDFDocument(url: url)
        view.autoScales = true
    }
}
