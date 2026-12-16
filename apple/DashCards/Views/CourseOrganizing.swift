import SwiftUI
import DashCardsCore

// Organising courses and classes: rename, add a class, move a class to another
// course, combine two courses (Library.combineCourses in CourseCombine.swift),
// delete. The sidebar (Mac, iPad), the course list (iPhone) and the class and
// course pages all ask for these through `.courseActions($action)`.

/// Something the teacher asked to do to a course or class.
enum CourseAction: Identifiable, Hashable {
    case renameCourse(UUID)
    case renameClass(UUID)
    case addClass(UUID)
    case combine(UUID)
    case moveClass(UUID)
    case settings(UUID)
    case deleteCourse(UUID)
    case deleteClass(UUID)
    /// "Reset call-on counts": everyone in the class back to never called on.
    case resetCallOns(UUID)
    /// The whole course's quizzes, tests and presentations as one .dashcards file.
    case shareCourse(UUID)

    var id: Self { self }
    /// Asks first, in a confirmation (no sheet).
    var isDelete: Bool {
        switch self {
        case .deleteCourse, .deleteClass, .resetCallOns: true
        default: false
        }
    }
}

extension View {
    /// Presents the sheet or confirmation for a course action.
    func courseActions(_ action: Binding<CourseAction?>) -> some View {
        modifier(CourseActionsModifier(action: action))
    }
}

private struct CourseActionsModifier: ViewModifier {
    @Environment(LibraryStore.self) private var store
    @Binding var action: CourseAction?

    func body(content: Content) -> some View {
        let lib = store.library
        content
            .sheet(item: Binding(get: { action?.isDelete == false ? action : nil }, set: { if $0 == nil { action = nil } })) { a in
                switch a {
                case .renameCourse(let id):
                    RenameSheet(title: "Rename course", label: "Course name", name: lib.course(id)?.name ?? "") { name in
                        store.update { try $0.renameCourse(id, to: name) }
                    }
                case .renameClass(let id):
                    RenameSheet(title: "Rename class", label: "Class name", name: lib.classGroup(id)?.name ?? "",
                                hint: "Just the class's own part, e.g. A1 or 3rd Period: the course name is shown beside it.") { name in
                        store.update { try $0.renameClass(id, to: name) }
                    }
                case .addClass(let id): AddClassSheet(courseId: id)
                case .combine(let id): CourseMoveSheet(mode: .combine(id))
                case .moveClass(let id): CourseMoveSheet(mode: .moveClass(id))
                case .settings(let id): CourseSettingsSheet(courseId: id)
                case .shareCourse(let id): ShareSheet(courseId: id, wholeCourse: true)
                case .deleteCourse, .deleteClass, .resetCallOns: EmptyView()
                }
            }
            .confirmationDialog(deleteTitle(lib), isPresented: Binding(get: { action?.isDelete == true }, set: { if !$0 { action = nil } }),
                                titleVisibility: .visible) {
                Button(isReset ? "Reset" : "Delete", role: .destructive) {
                    switch action {
                    case .deleteCourse(let id)?: store.update { $0.deleteCourse(id) }
                    case .deleteClass(let id)?: store.update { $0.deleteClass(id) }
                    case .resetCallOns(let id)?: store.update { $0.resetCallOnCounts(id) }
                    default: break
                    }
                    action = nil
                }
            } message: {
                Text(isReset ? "Call on someone then treats everyone in the class as never called on, for example at the start of a new term."
                             : "This can't be undone. Save a backup first if you might want it back.")
            }
    }

    private func deleteTitle(_ lib: Library) -> String {
        switch action {
        case .deleteCourse(let id)?: "Delete \(lib.course(id)?.name ?? "this course") with its classes, quizzes, tests and history?"
        case .deleteClass(let id)?: "Delete \(lib.classGroup(id)?.name ?? "this class") with its roster and history?"
        case .resetCallOns(let id)?: "Reset how often each student in \(lib.classGroup(id)?.name ?? "this class") has been called on?"
        default: ""
        }
    }

    private var isReset: Bool { if case .resetCallOns? = action { true } else { false } }
}

/// The menu items for a course (its "⋯" menu and right-click).
struct CourseMenuItems: View {
    let courseId: UUID
    @Binding var action: CourseAction?
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Button("Rename course…") { action = .renameCourse(courseId) }
        Button("Add a class…") { action = .addClass(courseId) }
        Button("Combine with another course…") { action = .combine(courseId) }
            .disabled(store.library.courses.count < 2)
        Button("Course settings…") { action = .settings(courseId) }
        Button("Share course…") { action = .shareCourse(courseId) }
            .help("Every quiz, test and presentation in one .dashcards file. Classes, students and grades stay here.")
        Divider()
        Button("Delete course…", role: .destructive) { action = .deleteCourse(courseId) }
    }
}

/// The menu items for a class (right-click in the sidebar, its page's "⋯").
struct ClassMenuItems: View {
    let classId: UUID
    @Binding var action: CourseAction?
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Button("Rename…") { action = .renameClass(classId) }
        Button("Move to course…") { action = .moveClass(classId) }
            .disabled(store.library.courses.count < 2)
        Button("Reset call-on counts…") { action = .resetCallOns(classId) }
            .disabled(!store.library.hasCallOnCounts(classId))
        Divider()
        Button("Delete…", role: .destructive) { action = .deleteClass(classId) }
    }
}

// MARK: - Rename

/// A small sheet with one name field. Save is off while the name is empty.
struct RenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let label: String
    @State var name: String
    var hint: String?
    let save: (String) -> Void

    init(title: String, label: String, name: String, hint: String? = nil, save: @escaping (String) -> Void) {
        self.title = title
        self.label = label
        _name = State(initialValue: name)
        self.hint = hint
        self.save = save
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(label, text: $name).onSubmit(done)
                } footer: {
                    if let hint { Text(hint) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Rename", action: done).disabled(trimmed.isEmpty) }
            }
        }
        #if os(macOS)
        .frame(width: 400, height: hint == nil ? 150 : 180)
        #endif
    }

    private func done() {
        guard !trimmed.isEmpty else { return }
        save(trimmed)
        dismiss()
    }
}

// MARK: - New course

/// A course and its classes in one go (e.g. PHIL 109 with A1, A3, B1, B3).
struct NewCourseSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rows = [ClassRow()]

    struct ClassRow: Identifiable {
        let id = UUID()
        var name = ""
        var names = ""
        var pasting = false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Course name", text: $name, prompt: Text("e.g. PHIL 109"))
                } footer: {
                    Text("A course holds its classes (periods or sections) and shares its quizzes and tests between them.")
                }
                Section {
                    ForEach($rows) { $row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Class name", text: $row.name, prompt: Text("Class name, e.g. A1 or 3rd Period"))
                                    .labelsHidden()
                                Button(row.pasting ? "Hide names" : (row.names.isEmpty ? "Paste names…" : "Names (\(Library.parseNames(row.names).count))")) {
                                    row.pasting.toggle()
                                }
                                .buttonStyle(.borderless)
                                if rows.count > 1 {
                                    Button { rows.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(Theme.textFaint)
                                        .accessibilityLabel("Remove class")
                                }
                            }
                            if row.pasting {
                                TextEditor(text: $row.names).frame(minHeight: 110).font(.body.monospaced())
                                Text("One name per line. Each student gets the next card number.").font(.caption).foregroundStyle(Theme.textFaint)
                            }
                        }
                    }
                    Button { rows.append(ClassRow()) } label: { Label("Add another class", systemImage: "plus") }
                        .buttonStyle(.borderless)
                } header: {
                    Text("Classes")
                } footer: {
                    Text("One per period or section. You can add students now or later.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New course")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        store.update { $0.addCourse(name: name, classes: rows.map { ($0.name, $0.names) }) }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 460)
        #endif
    }
}

// MARK: - Combine and move

/// Combine a course into another, or move one class: pick where, see what will happen, then do it.
struct CourseMoveSheet: View {
    enum Mode: Hashable {
        case combine(UUID)
        case moveClass(UUID)
    }

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    let mode: Mode
    @State private var targetId: UUID?
    /// Moving the only class of a course: bring the course's quizzes and tests too and remove it (a combine).
    @State private var bringEverything = true
    @State private var done: CourseMoveReport?
    @State private var before: Library?

    var body: some View {
        let lib = store.library
        NavigationStack {
            Group {
                if let done { result(done) } else { form(lib) }
            }
            .navigationTitle(title(lib))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if done == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(actionTitle) { apply() }.disabled(targetId == nil || preview(lib) == nil)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 620)
        #endif
        .onAppear { if targetId == nil { targetId = targets(lib).first?.id } }
    }

    // MARK: What's moving

    private var sourceCourseId: UUID? {
        switch mode {
        case .combine(let id): id
        case .moveClass(let id): store.library.classGroup(id)?.courseId
        }
    }

    private var movingClassId: UUID? { if case .moveClass(let id) = mode { id } else { nil } }

    /// Moving the course's only class.
    private func isLastClass(_ lib: Library) -> Bool {
        guard let c = movingClassId, let s = sourceCourseId else { return false }
        return lib.classes(in: s).map(\.id) == [c]
    }

    private func combines(_ lib: Library) -> Bool { movingClassId == nil || (isLastClass(lib) && bringEverything) }

    private func targets(_ lib: Library) -> [Course] {
        lib.courses.filter { $0.id != sourceCourseId }.sorted { $0.createdAt < $1.createdAt }
    }

    private func title(_ lib: Library) -> String {
        switch mode {
        case .combine: "Combine \(lib.course(sourceCourseId ?? UUID())?.name ?? "course")"
        case .moveClass(let id): "Move \(lib.classGroup(id)?.name ?? "class")"
        }
    }

    private var actionTitle: String { movingClassId == nil || combines(store.library) ? "Combine" : "Move" }

    private func preview(_ lib: Library) -> CourseMoveReport? {
        guard let t = targetId, let s = sourceCourseId else { return nil }
        if combines(lib) { return try? lib.previewCombine(s, into: t) }
        guard let c = movingClassId else { return nil }
        return try? lib.previewMoveClass(c, to: t)
    }

    /// "PHIL 109 · B-1, B-3", so two courses with the same name can be told apart.
    static func describe(_ c: Course, in lib: Library) -> String {
        let names = lib.classes(in: c.id).map(\.name)
        return names.isEmpty ? c.name : "\(c.name) · \(names.joined(separator: ", "))"
    }

    // MARK: The form

    private func form(_ lib: Library) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(intro(lib)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(movingClassId == nil ? "Combine into" : "Move to")
                    VStack(spacing: 0) {
                        ForEach(targets(lib)) { c in
                            Button { targetId = c.id } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: targetId == c.id ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(targetId == c.id ? Theme.accent : Theme.lineStrong)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                        Text(summary(c, lib)).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(targetId == c.id ? Theme.accentSoft : Color.clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if c.id != targets(lib).last?.id { Divider().overlay(Theme.line) }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
                }

                if isLastClass(lib), let s = sourceCourseId.flatMap(lib.course) {
                    Toggle(isOn: $bringEverything) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bring \(s.name)'s quizzes and tests too, and remove the empty course")
                            Text("It's \(s.name)'s only class. Off: the class moves alone and \(s.name) stays, with no classes.")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        }
                    }
                    .toggleStyle(.switch)
                }

                if let p = preview(lib), let t = targetId.flatMap(lib.course) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("What will happen")
                        Panel { ReportList(report: p, targetName: t.name, future: true) }
                    }
                }

                HStack(spacing: 10) {
                    Image(systemName: "externaldrive").foregroundStyle(Theme.textFaint)
                    Text("Combining changes a lot at once. You can undo it right after, or keep a backup to be sure.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Save a backup first…") { BackupMenu.shared.saving = true }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(20)
        }
        .background(Theme.canvas)
    }

    private func intro(_ lib: Library) -> String {
        let source = sourceCourseId.flatMap(lib.course)?.name ?? "This course"
        if let c = movingClassId.flatMap(lib.classGroup), !combines(lib) {
            return "\(c.name) moves with its students, cards, attendance and history. Quizzes and tests it has used come along: matched to the same ones in the other course, or copied there."
        }
        return "\(source)'s classes join the course you pick, with their students, cards, attendance and history. Quizzes and tests that are the same in both become one, so every class shares them. The combined course keeps the name of the one you pick (you can rename it after)."
    }

    private func summary(_ c: Course, _ lib: Library) -> String {
        let classes = lib.classes(in: c.id).map(\.name)
        let q = lib.questionSets(in: c.id).count, t = lib.tests(in: c.id).count
        var parts = [classes.isEmpty ? "No classes" : classes.joined(separator: ", ")]
        parts.append("\(q) quiz\(q == 1 ? "" : "zes")")
        parts.append("\(t) test\(t == 1 ? "" : "s")")
        return parts.joined(separator: " · ")
    }

    // MARK: Doing it

    private func apply() {
        let lib = store.library
        guard let t = targetId, let s = sourceCourseId else { return }
        let combine = combines(lib)
        before = lib
        let report = store.update { l -> CourseMoveReport in
            if combine { return try l.combineCourses(s, into: t) }
            return try l.moveClass(movingClassId!, to: t)
        }
        guard let report else { return }
        done = report
        if let before, let undoManager {
            let name = combine ? "Combine Courses" : "Move Class"
            undoManager.registerUndo(withTarget: store) { store in
                MainActor.assumeIsolated { store.replace(with: before) }
            }
            undoManager.setActionName(name)
        }
    }

    private func result(_ r: CourseMoveReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.right)
                    Text(r.deletedSource ? "\(r.sourceName) is now part of \(r.targetName)." : "\(r.classes.first?.name ?? "The class") is now in \(r.targetName).")
                        .font(.system(size: 15, weight: .semibold))
                }
                Panel { ReportList(report: r, targetName: r.targetName, future: false) }
                if !r.cardChanges.isEmpty {
                    Text(LibraryStore.describe(r.cardChanges, why: "Two students shared a card, so")).foregroundStyle(Theme.textMuted)
                }
                HStack {
                    Button("Undo") {
                        if let before { store.replace(with: before) }
                        undoManager?.removeAllActions(withTarget: store)
                        dismiss()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Spacer()
                }
            }
            .padding(20)
        }
        .background(Theme.canvas)
    }
}

/// What a combine or move does (or did), as short lines.
struct ReportList: View {
    let report: CourseMoveReport
    let targetName: String
    /// Worded as what will happen (the preview) rather than what happened.
    let future: Bool

    var body: some View {
        let r = report
        VStack(alignment: .leading, spacing: 10) {
            if !r.classes.isEmpty {
                line("person.2", "\(future ? "Moves" : "Moved") \(r.classes.map { "\($0.name) (\($0.students) student\($0.students == 1 ? "" : "s"))" }.joined(separator: ", ")) to \(targetName)")
            }
            if !r.mergedQuizzes.isEmpty {
                line("list.bullet.rectangle", "\(count(r.mergedQuizzes.count, "quiz", "quizzes")) \(r.mergedQuizzes.count == 1 ? "is" : "are") the same in both: \(names(r.mergedQuizzes)). \(future ? "Their history joins" : "Their history joined") \(targetName)'s copies.")
            }
            if !r.mergedTests.isEmpty {
                line("doc.text", "\(count(r.mergedTests.count, "test", "tests")) \(r.mergedTests.count == 1 ? "is" : "are") the same in both: \(names(r.mergedTests)). Scans and grades \(future ? "join" : "joined") \(targetName)'s copy.")
            }
            if !r.movedQuizzes.isEmpty {
                line("plus.rectangle.on.rectangle", "\(r.copiedMaterial ? (future ? "Copies" : "Copied") : (future ? "Moves" : "Moved")) \(count(r.movedQuizzes.count, "quiz", "quizzes")) over: \(names(r.movedQuizzes))")
            }
            if !r.movedTests.isEmpty {
                line("plus.rectangle.on.rectangle", "\(r.copiedMaterial ? (future ? "Copies" : "Copied") : (future ? "Moves" : "Moved")) \(count(r.movedTests.count, "test", "tests")) over: \(names(r.movedTests))")
            }
            if !r.renamed.isEmpty {
                line("character.cursor.ibeam", "Renamed because \(targetName) has a different one by that name: \(r.renamed.joined(separator: "; "))")
            }
            ForEach(r.reprints, id: \.self) { line("printer", $0 + " Copies already scanned are kept.", warn: true) }
            ForEach(r.notes, id: \.self) { line("info.circle", $0) }
            if r.deletedSource {
                line("trash", "\(r.sourceName) \(future ? "is then removed" : "was removed"): nothing is left in it.")
            }
            if r.classes.isEmpty && r.mergedQuizzes.isEmpty && r.movedQuizzes.isEmpty && r.mergedTests.isEmpty && r.movedTests.isEmpty {
                line("info.circle", "Nothing to move.")
            }
        }
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    private func names(_ list: [String]) -> String {
        list.count > 6 ? list.prefix(5).joined(separator: ", ") + " and \(list.count - 5) more" : list.joined(separator: ", ")
    }

    private func line(_ icon: String, _ text: String, warn: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(warn ? Theme.wrong : Theme.textFaint)
            Text(text).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
    }
}

// MARK: - Course overview

/// A course at a glance (Mac and iPad): its classes with student counts, its quizzes and its tests.
struct CourseOverview: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    var open: (HubRootView.SidebarItem) -> Void = { _ in }
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        if let course = lib.course(courseId) {
            let classes = lib.classes(in: courseId)
            let students = Set(classes.flatMap { lib.roster($0.id).map(\.studentId) }).count
            let quizzes = lib.questionSets(in: courseId).filter { !$0.isReview }, reviews = lib.questionSets(in: courseId).filter(\.isReview), tests = lib.tests(in: courseId)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(course.name).font(.system(size: 22, weight: .bold)).tracking(-0.2)
                            Text("\(classes.count) class\(classes.count == 1 ? "" : "es") · \(students) student\(students == 1 ? "" : "s") · \(quizzes.count) quiz\(quizzes.count == 1 ? "" : "zes") · \(tests.count) test\(tests.count == 1 ? "" : "s")")
                                .foregroundStyle(Theme.textFaint)
                        }
                        Spacer()
                        Button("Rename…") { action = .renameCourse(courseId) }.buttonStyle(SecondaryButtonStyle())
                        Menu { CourseMenuItems(courseId: courseId, action: $action) } label: { Image(systemName: "ellipsis.circle") }
                            #if os(macOS)
                            .menuStyle(.borderlessButton)
                            #endif
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .accessibilityLabel("More")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("Classes")
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(classes) { c in
                                    Button { open(.classGroup(c.id)) } label: {
                                        row(c.name, detail: "\(lib.roster(c.id).count) students", icon: "person.2")
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { ClassMenuItems(classId: c.id, action: $action) }
                                    Divider().overlay(Theme.line)
                                }
                                Button { action = .addClass(courseId) } label: {
                                    Label("Add a class", systemImage: "plus").foregroundStyle(Theme.accentText)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("Each class is a period or section with its own roster and cards. Every class shares the quizzes and tests below.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }

                    HStack(alignment: .top, spacing: 16) {
                        list("Quizzes", items: quizzes.map { ($0.name, "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")") },
                             empty: "No quizzes yet") { open(.quizzes(courseId)) }
                        list("Review sets", items: reviews.map { ($0.name, "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")") },
                             empty: "None") { open(.reviews(courseId)) }
                        list("Paper tests", items: tests.map { ($0.name, "\($0.items.count) question\($0.items.count == 1 ? "" : "s")") },
                             empty: "No tests yet") { open(.tests(courseId)) }
                    }
                }
                .padding(24)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .courseActions($action)
        } else {
            ContentUnavailableView("Course removed", systemImage: "books.vertical")
        }
    }

    private func row(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.textFaint).frame(width: 18)
            Text(title).fontWeight(.medium).foregroundStyle(Theme.text)
            Spacer()
            Text(detail).monospacedDigit().foregroundStyle(Theme.textFaint)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.lineStrong)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func list(_ title: String, items: [(String, String)], empty: String, open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(title)
                Spacer()
                Button("Open") { open() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accentText)
            }
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    if items.isEmpty {
                        Text(empty).foregroundStyle(Theme.textFaint).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                        HStack {
                            Text(item.0).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer()
                            Text(item.1).monospacedDigit().foregroundStyle(Theme.textFaint)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        if i < items.count - 1 { Divider().overlay(Theme.line) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
