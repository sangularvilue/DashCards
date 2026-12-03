import SwiftUI
import DashCardsCore

/// Every student across all classes, by class (each class's students by surname) or A to Z by surname.
/// Tap one for their history; "Merge" to join two entries that are the same person.
struct StudentsView: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage("students.order") private var order = Order.byClass
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var mergePair: [Student] = []
    @State private var merging = false
    @State private var showHouses = false

    var body: some View {
        if Device.isPhone { phoneBody } else { listBody }
    }

    // MARK: iPhone

    /// The phone: Panel cards per class on the canvas, each student with their score and a sparkline.
    private var phoneBody: some View {
        let lib = store.library
        let students = lib.students
            .filter { search.isEmpty || ([$0.name] + lib.enrollments(of: $0.id).map(\.name)).contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { NameOrder.precedes($0.name, $1.name) }
        let owner = Dictionary(lib.enrollments.map { ($0.id, $0.studentId) }, uniquingKeysWith: { a, _ in a })
        let trends = Trends.perSession(lib.sessions) { owner[$0] }
        return NavigationStack {
            PhonePage(spacing: 16) {
                PhonePageHeader(title: merging ? "Pick two to merge" : "Students",
                                subtitle: merging ? "\(selection.count) of 2 picked" : "\(students.count) student\(students.count == 1 ? "" : "s"), by surname") {
                    if !merging {
                        Menu {
                            Button("Merge…", systemImage: "arrow.triangle.merge") { merging = true }.disabled(lib.students.count < 2)
                            Button("Houses…", systemImage: "house") { showHouses = true }
                        } label: { RoundIconLabel(systemImage: "ellipsis") }
                        .plainMenu()
                        .accessibilityLabel("More")
                    }
                }
                if lib.students.isEmpty {
                    Panel(padding: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No students yet").font(Theme.displayScaled(22, relativeTo: .title2)).foregroundStyle(Theme.text)
                            Text("Add students to a class under Courses.").font(.subheadline).foregroundStyle(Theme.textMuted)
                        }
                    }
                } else {
                    PhoneSearchField(prompt: "Search students", text: $search)
                    Picker("Show", selection: $order) {
                        ForEach(Order.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if merging {
                    Text("Pick two entries that are the same person (for example Will Thomas in Latin II and William C. Thomas in Greek I). Each class keeps its own name and card.")
                        .font(.footnote).foregroundStyle(Theme.textFaint).padding(.horizontal, 4)
                }
                ForEach(groups(students, lib), id: \.id) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = group.title {
                            HStack {
                                SectionLabel(title)
                                Spacer()
                                Text("\(group.students.count)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
                            }
                            .padding(.horizontal, 4)
                        }
                        Panel(padding: 0) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(group.students.enumerated()), id: \.element.id) { i, s in
                                    if i > 0 { RowDivider(inset: group.classId == nil ? 14 : 58) }
                                    phoneRow(s, lib, group: group, trend: trends[s.id] ?? [])
                                }
                            }
                        }
                    }
                }
                if !lib.merges.isEmpty && !merging {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("Recent merges").padding(.horizontal, 4)
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(lib.merges.suffix(5).reversed().enumerated()), id: \.element.id) { i, m in
                                    if i > 0 { RowDivider(inset: 14) }
                                    HStack {
                                        Text("\(m.removed.name) → \(lib.student(m.kept)?.name ?? "?")").font(.subheadline)
                                        Spacer()
                                        Button("Undo") { store.update { $0.undoMerge(m.id) } }
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentText)
                                            .frame(minHeight: Theme.touch)
                                    }
                                    .padding(.horizontal, 14)
                                }
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if merging {
                    HStack(spacing: 10) {
                        Button("Cancel") { merging = false; selection = [] }.buttonStyle(PhoneSecondaryButtonStyle())
                        Button("Merge") { mergePair = lib.students.filter { selection.contains($0.id) } }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(selection.count != 2)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.window.ignoresSafeArea())
                }
            }
            .phoneRootPage()
            .navigationTitle("Students")
            .navigationDestination(for: UUID.self) { StudentHistoryView(studentId: $0) }
            .sheet(isPresented: $showHouses) { HousesEditor() }
            .modifier(mergeDialog(lib))
        }
    }

    @ViewBuilder private func phoneRow(_ s: Student, _ lib: Library, group: ClassSection, trend: [Double]) -> some View {
        let card = group.classId.flatMap { c in lib.roster(c).first { $0.studentId == s.id }?.card }
        let row = HStack(spacing: 12) {
            if merging {
                Image(systemName: selection.contains(s.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selection.contains(s.id) ? Theme.accent : Theme.lineStrong)
            }
            if let card { CardChip(number: card).frame(width: 32, alignment: .leading) }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                let line = phoneDetail(s, lib, in: group.classId)
                if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(Theme.textFaint).lineLimit(2) }
            }
            Spacer(minLength: 4)
            if !merging && !trend.isEmpty {
                Sparkline(values: trend.suffix(8).map { $0 }, width: 44, height: 18)
                ScoreChip(fraction: trend.reduce(0, +) / Double(trend.count))
            }
            if !merging {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.lineStrong).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: Theme.touch + 6)
        .contentShape(Rectangle())
        if merging {
            Button {
                if selection.contains(s.id) { selection.remove(s.id) } else if selection.count < 2 { selection.insert(s.id) }
            } label: { row }
            .buttonStyle(PressableStyle())
            .accessibilityAddTraits(selection.contains(s.id) ? .isSelected : [])
        } else {
            NavigationLink(value: s.id) { row }.buttonStyle(PressableStyle())
        }
    }

    /// Under a class: "as Bill · also in Greek I · 4th Period". In the A–Z list: each class, on one line.
    private func phoneDetail(_ s: Student, _ lib: Library, in classId: UUID?) -> String {
        let all = lib.enrollments(of: s.id).compactMap { e in lib.classGroup(e.classId).map { (e: e, c: $0) } }
        if let classId, let here = all.first(where: { $0.c.id == classId }) {
            var parts = [String]()
            if here.e.name != s.name { parts.append("as \(here.e.name)") }
            let others = all.filter { $0.c.id != classId }
            if !others.isEmpty { parts.append("also in " + others.map { lib.displayName($0.c) }.joined(separator: ", ")) }
            return parts.joined(separator: " · ")
        }
        return all.map { "\(lib.displayName($0.c)), card \($0.e.card)" }.joined(separator: " · ")
    }

    private func mergeDialog(_ lib: Library) -> MergeDialog {
        MergeDialog(mergePair: $mergePair) { keep, remove in
            store.update { try $0.mergeStudents(keep: keep.id, remove: remove.id) }
            selection = []
            mergePair = []
            merging = false
        }
    }

    private struct MergeDialog: ViewModifier {
        @Binding var mergePair: [Student]
        let merge: (Student, Student) -> Void
        func body(content: Content) -> some View {
            content.confirmationDialog("Which name should they go by?", isPresented: Binding(get: { mergePair.count == 2 }, set: { if !$0 { mergePair = [] } }), titleVisibility: .visible) {
                ForEach(mergePair) { keep in
                    Button("Keep “\(keep.name)”") { merge(keep, mergePair.first { $0.id != keep.id }!) }
                }
            } message: {
                Text("Their classes and history come together as one student. You can undo this.")
            }
        }
    }

    // MARK: Mac and iPad

    @ViewBuilder private var listBody: some View {
        let lib = store.library
        let students = lib.students
            .filter { search.isEmpty || ([$0.name] + lib.enrollments(of: $0.id).map(\.name)).contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { NameOrder.precedes($0.name, $1.name) }
        NavigationStack {
            List {
                ForEach(groups(students, lib), id: \.id) { group in
                Section {
                    ForEach(group.students) { s in
                        let label = VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            Text(classes(of: s, lib, in: group.classId)).font(.caption).foregroundStyle(.secondary)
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
                } header: {
                    if let title = group.title {
                        HStack {
                            Text(title)
                            Spacer()
                            Text("\(group.students.count)").monospacedDigit()
                        }
                    }
                } footer: {
                    if merging && group.id == groups(students, lib).last?.id {
                        Text("Pick two entries that are the same person (for example Will Thomas in Latin II and William C. Thomas in Greek I). Each class keeps its own name and card.")
                    }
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
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    Picker("Show", selection: $order) {
                        ForEach(Order.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("By class: a section for each class, students by surname. A–Z: everyone by surname.")
                    Spacer()
                    Text("\(students.count) student\(students.count == 1 ? "" : "s"), by surname").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar)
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

    enum Order: String, CaseIterable {
        case byClass, alphabetical
        var title: String { self == .byClass ? "By class" : "A–Z" }
    }

    struct ClassSection {
        var id: String
        var title: String?
        var students: [Student]
        /// The class this section is, when it's one.
        var classId: UUID?
    }

    /// Under a class's section: "Card 7 · also in PHIL 109 · B1". In the A–Z list: "PHIL 109 · A1, card 7", a line per class.
    private func classes(of s: Student, _ lib: Library, in classId: UUID?) -> String {
        let order = Dictionary(uniqueKeysWithValues: lib.courses.map { ($0.id, $0.createdAt) })
        let all = lib.enrollments(of: s.id).compactMap { e in lib.classGroup(e.classId).map { (e: e, c: $0) } }
            .sorted { a, b in
                let x = order[a.c.courseId] ?? .distantPast, y = order[b.c.courseId] ?? .distantPast
                return x != y ? x < y : a.c.name.localizedStandardCompare(b.c.name) == .orderedAscending
            }
        func label(_ e: Enrollment, _ c: ClassGroup) -> String {
            "\(lib.course(c.courseId)?.name ?? "") · \(c.name)" + (e.name != s.name ? " as \(e.name)" : "")
        }
        if let classId, let here = all.first(where: { $0.c.id == classId }) {
            let others = all.filter { $0.c.id != classId }
            var text = "Card \(here.e.card)" + (here.e.name != s.name ? " · as \(here.e.name)" : "")
            if !others.isEmpty { text += " · also in " + others.map { label($0.e, $0.c) }.joined(separator: ", ") }
            return text
        }
        return all.map { label($0.e, $0.c) + ", card \($0.e.card)" }.joined(separator: "\n")
    }

    /// By class: a section per class (courses in the order they were made, classes by name), each by surname;
    /// a student in two classes is in both. A–Z: one list by surname.
    private func groups(_ students: [Student], _ lib: Library) -> [ClassSection] {
        guard order == .byClass else { return [ClassSection(id: "all", title: nil, students: students)] }
        var out = [ClassSection]()
        var placed = Set<UUID>()
        for course in lib.courses.sorted(by: { $0.createdAt < $1.createdAt }) {
            for cls in lib.classes(in: course.id) {
                let ids = Set(lib.roster(cls.id).map(\.studentId))
                let mine = students.filter { ids.contains($0.id) }
                guard !mine.isEmpty else { continue }
                placed.formUnion(ids)
                out.append(ClassSection(id: cls.id.uuidString, title: "\(course.name) · \(cls.name)", students: mine, classId: cls.id))
            }
        }
        let rest = students.filter { !placed.contains($0.id) }
        if !rest.isEmpty { out.append(ClassSection(id: "none", title: "Not in a class", students: rest)) }
        return out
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
            // Quick checks that don't count toward scores stay in the list but out of the percentages.
            let keyed = rows.filter { $0.question.countsTowardScores }
            let right = keyed.filter { $0.response.answer == $0.question.correct }.count
            List {
                if !keyed.isEmpty {
                    Section {
                        let trend = Trends.perSession(lib.sessions) { mine.contains($0) ? studentId : nil }[studentId] ?? []
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("\(Int((100 * Double(right) / Double(keyed.count)).rounded()))%")
                                    .font(Theme.displayScaled(44, relativeTo: .largeTitle)).monospacedDigit().foregroundStyle(Theme.text)
                                Text("\(right) of \(keyed.count) right").font(.subheadline).foregroundStyle(Theme.textFaint)
                            }
                            Spacer(minLength: 8)
                            if trend.count > 1 {
                                VStack(alignment: .trailing, spacing: 4) {
                                    Sparkline(values: trend, width: 120, height: 40)
                                    Text("last \(trend.count) sessions").font(.caption).foregroundStyle(Theme.textFaint)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                    }
                }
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
                            Text(rich: q.text)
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
            .onPhone { $0.phoneFormStyle() }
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
