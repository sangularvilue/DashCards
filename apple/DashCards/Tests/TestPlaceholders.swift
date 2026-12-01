import SwiftUI
import DashCardsCore

// Placeholders so the test editor and grading compile on their own. They're
// replaced (delete this file) when the printing and scanning work merges, which
// brings the real TestPrintMenu and TestScanView with the same signatures.

/// Prints one PDF of the test per student in a class (placeholder).
struct TestPrintMenu: View {
    let test: PaperTest
    let classId: UUID

    var body: some View {
        Button("Print…") {}
            .disabled(true)
            .help("Printing arrives in the next build")
    }
}

/// Scans the class's answered tests with the camera (placeholder).
struct TestScanView: View {
    let testId: UUID
    let classId: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView("Scanning arrives in the next build", systemImage: "doc.viewfinder")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }
}
