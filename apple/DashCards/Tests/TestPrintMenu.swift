import PDFKit
import SwiftUI
import DashCardsCore

/// "Print tests": opens the print sheet (options and a live preview) for the whole class,
/// or for a make-up copy or two.
struct TestPrintMenu: View {
    let test: PaperTest
    let classId: UUID

    private enum Mode: String, Identifiable {
        case all, makeUp
        var id: String { rawValue }
    }
    @State private var mode: Mode?

    var body: some View {
        Menu {
            Button { mode = .all } label: { Label("Print tests…", systemImage: "printer") }
            Button { mode = .makeUp } label: { Label("Print a make-up copy…", systemImage: "person.crop.circle.badge.plus") }
        } label: {
            Label("Print tests", systemImage: "printer")
        } primaryAction: {
            mode = .all
        }
        .help("Each student's copy has their name and codes the scanner reads.")
        .sheet(item: $mode) { m in
            TestPrintSheet(test: test, classId: classId, makeUp: m == .makeUp)
                .printSheetSizing()
        }
    }

    /// Opens the system print dialog for a PDF, at actual size.
    static func print(_ url: URL, jobName: String, doubleSided: Bool = true) {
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
        info.duplex = doubleSided ? .longEdge : .none
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
        #endif
    }
}

private extension View {
    /// The print sheet wants room for its preview: a page-sized sheet on iPad.
    @ViewBuilder func printSheetSizing() -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
        #else
        self
        #endif
    }
}
