import SwiftUI
import DashCardsCore

/// One class's copy of a test: what grading, scanning and printing work on.
struct TestClassTarget: Identifiable, Hashable {
    let testId: UUID
    let classId: UUID
    var id: String { testId.uuidString + classId.uuidString }
}

/// What grading opens on: a test across its whole course (no class), or one class of it.
struct GradingTarget: Identifiable, Hashable {
    let testId: UUID
    var classId: UUID?
    var id: String { testId.uuidString + (classId?.uuidString ?? "course") }
}

extension PaperTest {
    var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled test" : name }
    var summary: String {
        "\(items.count) question\(items.count == 1 ? "" : "s") · \(formatPoints(totalPoints)) point\(totalPoints == 1 ? "" : "s")"
    }
}

extension View {
    /// Grading takes the whole window: a big sheet on the Mac, full screen on iPad and iPhone.
    func gradingPresenter(_ target: Binding<GradingTarget?>) -> some View {
        #if os(macOS)
        sheet(item: target) { t in
            TestGradingView(testId: t.testId, classId: t.classId)
                .frame(minWidth: 1040, idealWidth: 1280, minHeight: 680, idealHeight: 820)
        }
        #else
        fullScreenCover(item: target) { t in TestGradingView(testId: t.testId, classId: t.classId) }
        #endif
    }

    func scanPresenter(_ target: Binding<TestClassTarget?>) -> some View {
        sheet(item: target) { t in TestScanView(testId: t.testId, classId: t.classId) }
    }
}

/// Makes an empty test in a course and returns its id.
@MainActor
func makeNewTest(in courseId: UUID, store: LibraryStore) -> UUID {
    let test = PaperTest(courseId: courseId, name: "")
    store.update { $0.save(test) }
    return test.id
}

// MARK: - Mac and iPad: a course's tests (from the sidebar)

struct CourseTestList: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    @State private var path = [UUID]()
    @State private var grading: GradingTarget?
    @State private var deleting: PaperTest?
    @State private var scanningCourse = false
    @State private var importing = false
    @State private var sharing: ShareChoice?

    var body: some View {
        let lib = store.library
        let tests = lib.tests(in: courseId)
        let classes = lib.classes(in: courseId)
        NavigationStack(path: $path) {
            List {
                ForEach(tests) { test in
                    NavigationLink(value: test.id) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(test.displayName).fontWeight(.medium)
                                Text(test.summary).font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                            }
                            Spacer()
                            if !classes.isEmpty {
                                Button("Grade") { grading = GradingTarget(testId: test.id) }
                                    .buttonStyle(SecondaryButtonStyle())
                                    .disabled(test.items.isEmpty)
                                    .help(classes.count > 1 ? "Grade every class's copies together" : "Grade this test")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .contextMenu {
                        Button("Open") { path = [test.id] }
                        Button { sharing = .test(test.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                        Divider()
                        Button("Delete test…", role: .destructive) { deleting = test }
                    }
                }
                .onDelete { idx in if let i = idx.first { deleting = tests[i] } }
            }
            .overlay {
                if tests.isEmpty {
                    ContentUnavailableView {
                        Label("No tests yet", systemImage: "doc.text")
                    } description: {
                        Text("A paper test is printed for each student, answered with a pen, scanned, and graded here.")
                    } actions: {
                        Button("New test") { path = [makeNewTest(in: courseId, store: store)] }
                    }
                }
            }
            .navigationTitle("\(lib.course(courseId)?.name ?? "") paper tests")
            .navigationDestination(for: UUID.self) { TestPage(testId: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { path = [makeNewTest(in: courseId, store: store)] } label: { Label("New test", systemImage: "plus") }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
                if !tests.isEmpty {
                    ToolbarItem {
                        Menu { Button("Import scans…") { importing = true } } label: { Label("Scan tests", systemImage: "doc.viewfinder") } primaryAction: { scanningCourse = true }
                            .help("Scan a stack of any of this course's tests")
                    }
                }
            }
            .sheet(isPresented: $scanningCourse) { TestScanView(courseId: courseId) }
            .shareSheet($sharing, library: lib)
            .sheet(isPresented: $importing) { ScanImportView(courseId: courseId) }
            .gradingPresenter($grading)
            .confirmationDialog("Delete \(deleting?.displayName ?? "this test") and its scans and grades?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let id = deleting?.id { store.update { $0.deleteTest(id) } }
                    deleting = nil
                }
            }
        }
    }
}

// MARK: - iPhone: the Tests section of a course

struct CourseTestsSection: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    /// Opens a test (the new one, after New test).
    let open: (UUID) -> Void
    @State private var deleting: PaperTest?
    @State private var scanning = false
    @State private var importing = false

    var body: some View {
        let tests = store.library.tests(in: courseId)
        Section {
            ForEach(tests) { test in
                Button { open(test.id) } label: {
                    HStack {
                        Label(test.displayName, systemImage: "doc.text")
                        Spacer()
                        Text("\(test.items.count) questions").foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onDelete { idx in if let i = idx.first { deleting = tests[i] } }
            Button { open(makeNewTest(in: courseId, store: store)) } label: { Label("New test", systemImage: "plus") }
            if !tests.isEmpty {
                Button { scanning = true } label: { Label("Scan tests", systemImage: "doc.viewfinder") }
                Button { importing = true } label: { Label("Import scans…", systemImage: "square.and.arrow.down") }
            }
        } header: { Text("Paper tests") } footer: { Text("Printed one per student, answered with a pen, scanned and graded.") }
        .sheet(isPresented: $scanning) { TestScanView(courseId: courseId) }
        .sheet(isPresented: $importing) { ScanImportView(courseId: courseId) }
        .confirmationDialog("Delete \(deleting?.displayName ?? "this test") and its scans and grades?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = deleting?.id { store.update { $0.deleteTest(id) } }
                deleting = nil
            }
        }
    }
}

// MARK: - A test: the editor, with its classes beside it

struct TestPage: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    let testId: UUID
    @State private var showClasses = false

    var body: some View {
        if sizeClass == .compact {
            TestEditorView(testId: testId)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showClasses = true } label: { Label("Print, scan and grade", systemImage: "checklist") }
                    }
                }
                .sheet(isPresented: $showClasses) {
                    NavigationStack {
                        ScrollView { TestClassesPanel(testId: testId).padding(16) }
                            .background(Theme.canvas)
                            .navigationTitle("Classes")
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showClasses = false } } }
                    }
                }
        } else {
            HStack(spacing: 0) {
                TestEditorView(testId: testId)
                Divider().overlay(Theme.line)
                ScrollView { TestClassesPanel(testId: testId).padding(20) }
                    .frame(width: 320)
                    .background(Theme.canvas)
            }
        }
    }
}

/// Each class that takes the test: progress, then print, scan and grade.
struct TestClassesPanel: View {
    @Environment(LibraryStore.self) private var store
    let testId: UUID
    @State private var grading: GradingTarget?
    @State private var scanning: TestClassTarget?
    @State private var importing = false

    var body: some View {
        let lib = store.library
        if let test = lib.test(testId) {
            let classes = lib.classes(in: test.courseId)
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Classes")
                if classes.isEmpty {
                    Text("Add a class to this course to print and grade this test.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                } else {
                    courseCard(test, classes: classes, lib)
                }
                ForEach(classes) { cls in
                    let roster = lib.roster(cls.id)
                    let subs = lib.submissions(for: testId, in: cls.id)
                    let scanned = subs.filter { !$0.pagesScanned.isEmpty }.count
                    let graded = subs.filter { s in roster.contains { $0.id == s.enrollmentId } && s.score(on: test).graded }.count
                    Panel(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cls.name).font(.system(size: 13, weight: .semibold))
                                Text("\(roster.count) students · \(scanned) scanned · \(graded) graded")
                                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                            }
                            if scanned > 0 { MissingPagesList(testId: testId, classId: cls.id, compact: true) }
                            // Side by side when there's room, stacked when there isn't; labels never wrap.
                            let actions = Group {
                                TestPrintMenu(test: test, classId: cls.id).fixedSize()
                                Button { scanning = TestClassTarget(testId: testId, classId: cls.id) } label: {
                                    Label("Scan", systemImage: "doc.viewfinder").lineLimit(1).fixedSize()
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                if classes.count > 1 {
                                    // The whole course is graded together above; this is one class on its own.
                                    Button { grading = GradingTarget(testId: testId, classId: cls.id) } label: {
                                        Label("Grade class", systemImage: "checkmark.circle").lineLimit(1).fixedSize()
                                    }
                                    .buttonStyle(SecondaryButtonStyle())
                                    .disabled(test.items.isEmpty || roster.isEmpty)
                                    .help("Grade \(cls.name) only")
                                }
                            }
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) { actions }
                                VStack(alignment: .leading, spacing: 8) { actions }
                            }
                        }
                    }
                }
                if !classes.isEmpty {
                    Button { importing = true } label: {
                        Label("Import scans…", systemImage: "square.and.arrow.down").lineLimit(1).fixedSize()
                    }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("Read PDFs or pictures of scanned pages, for any class")
                }
                Text("Students write on the printed test. Bubbles are read when you scan; written answers are graded here, with names hidden.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            .gradingPresenter($grading)
            .scanPresenter($scanning)
            .sheet(isPresented: $importing) { ScanImportView(courseId: test.courseId) }
        }
    }

    /// The whole course at once: one Grade for every class taking the test.
    private func courseCard(_ test: PaperTest, classes: [ClassGroup], _ lib: Library) -> some View {
        let rosters = classes.flatMap { lib.roster($0.id) }
        let ids = Set(rosters.map(\.id))
        let subs = lib.submissions(for: test.id).filter { ids.contains($0.enrollmentId) }
        let scanned = subs.filter { !$0.pagesScanned.isEmpty }.count
        let graded = subs.filter { $0.score(on: test).graded }.count
        let next = scanned > 0 && graded < scanned
        return Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(classes.count > 1 ? "All \(classes.count) classes" : (classes.first?.name ?? "")).font(.system(size: 13, weight: .semibold))
                    Text("\(rosters.count) students · \(scanned) scanned · \(graded) graded")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                }
                Group {
                    if next {
                        // Grading is the next step once pages are in.
                        Button { grading = GradingTarget(testId: test.id) } label: {
                            Label("Grade", systemImage: "checkmark.circle").lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                    } else {
                        Button { grading = GradingTarget(testId: test.id) } label: {
                            Label("Grade", systemImage: "checkmark.circle").lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .disabled(test.items.isEmpty || rosters.isEmpty)
                .help(classes.count > 1 ? "Grade every class's copies together: one anonymous stack, one set of results" : "Grade this test")
            }
        }
    }
}
