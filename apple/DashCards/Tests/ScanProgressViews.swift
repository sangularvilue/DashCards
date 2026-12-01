import SwiftUI
import DashCardsCore

/// One page saved while scanning or importing: "Ada Lovelace · Chapter 4 Test · page 2 ✓".
struct ScanLogEntry: Identifiable, Hashable {
    let id = UUID()
    var testId: UUID
    var classId: UUID
    var studentName: String
    var card: Int
    var testName: String
    var page: Int
    var pageCount: Int
    /// The page had been scanned before; this scan replaced it.
    var replaced: Bool
    var time = Date()

    var target: TestClassTarget { TestClassTarget(testId: testId, classId: classId) }
    var label: String { "\(studentName) · \(testName) · page \(page)" }
}

extension TestPageReader {
    /// Records a read page and describes it for a log. Nil if it couldn't be saved.
    @MainActor
    static func recordAndDescribe(_ read: TestPageRead, owner: Owner, store: LibraryStore) -> ScanLogEntry? {
        let before = store.library.submission(test: owner.test.id, enrollment: owner.enrollment.id)?.pagesScanned.contains(read.page) ?? false
        guard record(read, owner: owner, store: store) != nil else { return nil }
        return ScanLogEntry(testId: owner.test.id, classId: owner.classId, studentName: owner.enrollment.name, card: owner.enrollment.card,
                            testName: owner.test.displayName, page: read.page, pageCount: owner.layout.pageCount, replaced: before)
    }
}

/// Plain words for pages that can't be read or don't belong.
enum ScanWords {
    static func failure(_ f: TestPageReadFailure, courseId: UUID, in lib: Library) -> String {
        switch f {
        case .noCodes: "No DashCards codes on this page. Is it a blank back or another sheet?"
        case .tooFewCorners(let n): "Show all four corner codes (\(n) of 4 found)."
        case .noLayout(let id): unknownPage(id, courseId: courseId, in: lib)
        case .noSuchPage(let id):
            if let t = lib.test(number: id.testNumber, in: courseId) {
                "\(t.displayName) has no page \(id.page) any more. Was it changed after printing?"
            } else {
                "That page doesn't match its test. Was the test changed after printing?"
            }
        }
    }

    /// Why a page with good codes doesn't belong to anyone in this course.
    static func unknownPage(_ id: TestPageID, courseId: UUID, in lib: Library) -> String {
        let numbers = "test \(id.testNumber), period \(id.period), card \(id.card)"
        let here = lib.test(number: id.testNumber, in: courseId)
        let cls = lib.classGroup(period: id.period, in: courseId)
        let student = cls.flatMap { c in lib.roster(c.id).first { $0.card == id.card } }
        if here == nil || cls == nil || student == nil {
            // The same numbers make sense in another course: say which.
            let other = lib.courses.first { c in
                guard c.id != courseId, lib.test(number: id.testNumber, in: c.id) != nil,
                      let oc = lib.classGroup(period: id.period, in: c.id) else { return false }
                return lib.roster(oc.id).contains { $0.card == id.card }
            }
            if let other { return "That page looks like it's from \(other.name), not this course (\(numbers))." }
        }
        guard let here else { return "That page is from a test this course doesn't have (\(numbers))." }
        guard let cls else { return "That page is from a class this course doesn't have (\(here.displayName), period \(id.period))." }
        return "No student has card \(id.card) in \(cls.name) (period \(id.period)). Were cards changed after printing?"
    }
}

/// How long each student's copy is (large print and the like make it longer).
enum TestPageCounts {
    static func progress(test: PaperTest, classId: UUID, in lib: Library) -> ScanProgress {
        _ = TestPDF.registerFonts // Layouts measure text with the fonts they were printed with.
        let settings = test.printSettings ?? .standard
        var byStyle = [StudentPrintStyle: Int]()
        return lib.scanProgress(test: test.id, classId: classId) { e in
            let style = settings.printedStyles[e.studentId] ?? lib.printStyle(ofStudent: e.studentId)
            if let n = byStyle[style] { return n }
            let n = TestLayout(test: test, settings: settings, style: style).pageCount
            byStyle[style] = n
            return n
        }
    }
}

/// Who's missing which pages of one class's copies: "Will Grannis — page 4 not scanned",
/// "Not handed in: 3 students".
struct MissingPagesList: View {
    @Environment(LibraryStore.self) private var store
    let testId: UUID
    let classId: UUID
    /// A couple of lines for the test page, instead of a row per student.
    var compact = false
    @State private var showAbsent = false

    var body: some View {
        let lib = store.library
        if let test = lib.test(testId) {
            let p = TestPageCounts.progress(test: test, classId: classId, in: lib)
            if compact { compactBody(p) } else { fullBody(p) }
        }
    }

    @ViewBuilder private func compactBody(_ p: ScanProgress) -> some View {
        let partial = p.partial, absent = p.notHandedIn
        if p.students.contains(where: \.handedIn) {
            VStack(alignment: .leading, spacing: 3) {
                if partial.isEmpty && absent.isEmpty {
                    Label("Every page scanned", systemImage: "checkmark").foregroundStyle(Theme.right)
                }
                ForEach(partial.prefix(3)) { s in
                    Text("\(s.enrollment.name) — \(describePages(s.missing)) not scanned").foregroundStyle(Theme.wrong)
                }
                if partial.count > 3 {
                    Text("\(partial.count - 3) more students missing pages").foregroundStyle(Theme.wrong)
                }
                if !absent.isEmpty {
                    Text("Not handed in: \(absent.count) student\(absent.count == 1 ? "" : "s")")
                        .foregroundStyle(Theme.textMuted)
                        .help(absent.map(\.enrollment.name).joined(separator: ", "))
                }
            }
            .font(.system(size: 12))
            .lineLimit(1)
        }
    }

    @ViewBuilder private func fullBody(_ p: ScanProgress) -> some View {
        let partial = p.partial, absent = p.notHandedIn
        VStack(alignment: .leading, spacing: 6) {
            if partial.isEmpty && absent.isEmpty {
                Label("All \(p.students.count) students: every page scanned", systemImage: "checkmark")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.right)
            }
            ForEach(partial) { s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CardChip(number: s.enrollment.card)
                    Text("\(s.enrollment.name) — \(describePages(s.missing)) not scanned")
                        .font(.system(size: 13)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if !absent.isEmpty {
                Button { withAnimation(.easeOut(duration: 0.15)) { showAbsent.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showAbsent ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                        Text("Not handed in: \(absent.count) student\(absent.count == 1 ? "" : "s")")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Theme.textMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showAbsent {
                    Text(absent.map { "\($0.enrollment.name) (\($0.enrollment.card))" }.joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
