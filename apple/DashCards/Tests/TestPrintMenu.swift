import CoreTransferable
import PDFKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// "Print tests": one named copy per student in the class, or a blank copy to look over first.
struct TestPrintMenu: View {
    let test: PaperTest
    let classId: UUID

    @Environment(LibraryStore.self) private var store
    @State private var preview: URL?
    @State private var error: String?

    private var roster: [Enrollment] { store.library.roster(classId) }
    private var className: String { store.library.classGroup(classId).map(store.library.displayName) ?? "" }

    var body: some View {
        Menu {
            Button {
                printCopies()
            } label: { Label("Print tests (one per student)", systemImage: "printer") }
            .disabled(roster.isEmpty)
            ShareLink(item: TestCopiesFile(test: test, classId: classId, library: store.library),
                      preview: SharePreview("\(test.name) - \(className)", image: Image(systemName: "doc.richtext"))) {
                Label("Share as PDF…", systemImage: "square.and.arrow.up")
            }
            .disabled(roster.isEmpty)
            Divider()
            Button {
                do { preview = try TestPDF.blank(test: test, library: store.library) } catch { self.error = error.localizedDescription }
            } label: { Label("Preview a blank copy", systemImage: "doc.text.magnifyingglass") }
        } label: {
            Label("Print tests", systemImage: "printer")
        }
        .help(roster.isEmpty ? "Add students to this class to print their tests." : "Each student's copy has their name and codes the scanner reads.")
        .quickLookPreview($preview)
        .alert("Couldn't make the PDF", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func printCopies() {
        do {
            guard let lib = TestPDF.prepare(testId: test.id, classId: classId, store: store), let test = lib.test(test.id) else { return }
            let url = try TestPDF.make(test: test, classId: classId, library: lib)
            Self.print(url, jobName: "\(test.name) - \(className)")
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Opens the system print dialog for a PDF, at actual size.
    static func print(_ url: URL, jobName: String) {
        #if os(macOS)
        guard let doc = PDFDocument(url: url) else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
        info.jobDisposition = .spool
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        guard let op = doc.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false) else { return }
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
        info.outputType = .grayscale
        info.jobName = jobName
        info.duplex = .longEdge
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
        #endif
    }
}

/// The class's copies as a PDF, made only when it's shared.
struct TestCopiesFile: Transferable {
    let test: PaperTest
    let classId: UUID
    let library: Library

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { file in
            SentTransferredFile(try TestPDF.make(test: file.test, classId: file.classId, library: file.library))
        }
    }
}
