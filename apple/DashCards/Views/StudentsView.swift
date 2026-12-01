import SwiftUI
import DashCardsCore

/// Every student across all classes. Tap one for their history; "Merge" to join two entries that are the same person.
struct StudentsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var mergePair: [Student] = []
    @State private var merging = false
    @State private var showHouses = false

    var body: some View {
        let lib = store.library
        let students = lib.students
            .filter { search.isEmpty || ([$0.name] + lib.enrollments(of: $0.id).map(\.name)).contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        NavigationStack {
            List {
                Section {
                    ForEach(students) { s in
                        let label = VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            let rows = lib.enrollments(of: s.id).compactMap { e in lib.classGroup(e.classId).map { "\(lib.displayName($0)) · #\(e.card)" + (e.name != s.name ? " as \(e.name)" : "") } }
                            Text(rows.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                        }
                        if merging {
                            Button {
                                if selection.contains(s.id) { selection.remove(s.id) } else if selection.count < 2 { selection.insert(s.id) }
                            } label: {
                                HStack {
                                    Image(systemName: selection.contains(s.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selection.contains(s.id) ? Color.accentColor : .secondary)
                                    label
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink(value: s.id) { label }
                        }
                    }
                } footer: {
                    if merging {
                        Text("Pick two entries that are the same person (for example Will Thomas in Latin II and William C. Thomas in Greek I). Each class keeps its own name and card.")
                    }
                }
                if !lib.merges.isEmpty {
                    Section("Recent merges") {
                        ForEach(lib.merges.suffix(5).reversed()) { m in
                            HStack {
                                Text("\(m.removed.name) → \(lib.student(m.kept)?.name ?? "?")")
                                Spacer()
                                Button("Undo") { store.update { $0.undoMerge(m.id) } }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search students")
            .overlay { if lib.students.isEmpty { ContentUnavailableView("No students yet", systemImage: "person.2", description: Text("Add students to a class under Courses.")) } }
            .navigationTitle(merging ? "Pick two to merge" : "Students")
            .navigationDestination(for: UUID.self) { StudentHistoryView(studentId: $0) }
            .sheet(isPresented: $showHouses) { HousesEditor() }
            .toolbar {
                if merging {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { merging = false; selection = [] }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Merge") { mergePair = lib.students.filter { selection.contains($0.id) } }
                            .disabled(selection.count != 2)
                    }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Merge…") { merging = true }.disabled(lib.students.count < 2)
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Houses…") { showHouses = true }
                    }
                }
            }
            .confirmationDialog("Which name should they go by?", isPresented: Binding(get: { mergePair.count == 2 }, set: { if !$0 { mergePair = [] } }), titleVisibility: .visible) {
                ForEach(mergePair) { keep in
                    Button("Keep “\(keep.name)”") {
                        let remove = mergePair.first { $0.id != keep.id }!
                        store.update { try $0.mergeStudents(keep: keep.id, remove: remove.id) }
                        selection = []
                        mergePair = []
                        merging = false
                    }
                }
            } message: {
                Text("Their classes and history come together as one student. You can undo this.")
            }
        }
    }
}

/// One student's answers across every class they're in.
struct StudentHistoryView: View {
    @Environment(LibraryStore.self) private var store
    let studentId: UUID

    private struct Row: Identifiable {
        let id: String
        let date: Date
        let className: String
        let question: Question
        let response: StudentResponse
    }

    var body: some View {
        let lib = store.library
        if let student = lib.student(studentId) {
            let enrollments = lib.enrollments(of: studentId)
            let mine = Set(enrollments.map(\.id))
            let rows: [Row] = lib.sessions.flatMap { s in
                s.asked.compactMap { a -> Row? in
                    guard let r = a.responses.first(where: { mine.contains($0.enrollmentId) }) else { return nil }
                    let cls = lib.classGroup(s.classId).map(lib.displayName) ?? "Removed class"
                    return Row(id: "\(s.id)-\(a.question.id)-\(a.openedAt.timeIntervalSince1970)", date: a.openedAt, className: cls, question: a.question, response: r)
                }
            }
            .sorted { $0.date > $1.date }
            let keyed = rows.filter { $0.question.correct != nil }
            let right = keyed.filter { $0.response.answer == $0.question.correct }.count
            List {
                Section {
                    TextField("Name", text: Binding(get: { student.name }, set: { v in store.update { l in
                        if let i = l.students.firstIndex(where: { $0.id == studentId }) { l.students[i].name = v }
                    } }))
                    ForEach(enrollments) { e in
                        if let c = lib.classGroup(e.classId) {
                            LabeledContent(lib.displayName(c), value: "card \(e.card)" + (e.name != student.name ? " · as \(e.name)" : ""))
                        }
                    }
                }
                Section {
                    Toggle("Large print", isOn: printStyle(\.largePrint))
                    Toggle("Dyslexia-friendly font (OpenDyslexic)", isOn: printStyle(\.dyslexicFont))
                } header: { Text("Printing") } footer: {
                    Text("Used on everything printed for \(student.name). Copies already handed out still scan.")
                }
                Section {
                    LabeledContent("Questions answered", value: "\(rows.count)")
                    if !keyed.isEmpty {
                        LabeledContent("Right", value: "\(right) of \(keyed.count) (\(Int((100 * Double(right) / Double(keyed.count)).rounded()))%)")
                    }
                    let tags = Dictionary(grouping: keyed.flatMap { r in r.question.tags.map { ($0, r.response.answer == r.question.correct) } }, by: \.0)
                    ForEach(tags.keys.sorted(), id: \.self) { tag in
                        let list = tags[tag] ?? []
                        LabeledContent(tag, value: "\(list.filter(\.1).count) of \(list.count)")
                    }
                } header: { Text("Summary") }
                let missed = lib.missedDays(of: studentId)
                if !missed.isEmpty {
                    Section {
                        ForEach(missed, id: \.record.id) { m in
                            LabeledContent(m.record.date.formatted(date: .abbreviated, time: .omitted),
                                           value: "\(m.status.name) · \(lib.classGroup(m.record.classId).map(lib.displayName) ?? "")")
                        }
                    } header: {
                        Text("Attendance: \(missed.filter { $0.status == .absent }.count) absent, \(missed.filter { $0.status == .late }.count) late")
                    }
                }
                Section {
                    if rows.isEmpty { Text("No answers yet.").foregroundStyle(.secondary) }
                    ForEach(rows) { r in
                        let q = r.question
                        VStack(alignment: .leading, spacing: 3) {
                            Text(q.text)
                            HStack(spacing: 6) {
                                let ok = q.correct.map { $0 == r.response.answer }
                                Image(systemName: ok == nil ? "circle" : ok! ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(ok == nil ? Color.secondary : ok! ? .green : .red)
                                Text("\(q.letter(r.response.answer)). \(q.options[safe: r.response.answer] ?? "")" + (r.response.manual ? " (entered by hand)" : ""))
                                if let c = q.correct, c != r.response.answer { Text("· answer \(q.letter(c))").foregroundStyle(.secondary) }
                            }
                            .font(.callout)
                            Text("\(r.className) · \(r.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Answers, newest first") }
            }
            .navigationTitle(student.name)
        } else {
            ContentUnavailableView("Student removed", systemImage: "person.slash")
        }
    }

    /// One switch of the student's print style.
    private func printStyle(_ key: WritableKeyPath<StudentPrintStyle, Bool>) -> Binding<Bool> {
        Binding(get: { store.library.printStyle(ofStudent: studentId)[keyPath: key] }, set: { on in
            store.update { lib in
                var style = lib.printStyle(ofStudent: studentId)
                style[keyPath: key] = on
                lib.setPrintStyle(style, forStudent: studentId)
            }
        })
    }
}
