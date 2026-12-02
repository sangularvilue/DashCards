import UniformTypeIdentifiers
import SwiftUI
import DashCardsCore

struct ClassDetailView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let classId: UUID
    @State private var showAdd = false
    @State private var editing: Enrollment?
    @State private var confirmDelete = false
    @State private var showTeams = false
    @State private var checkingRoom = false
    @State private var takingAttendance = false
    @State private var showAttendance = false
    @State private var scanningTests = false
    @State private var draft: String?
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        if let cls = lib.classGroup(classId) {
            let roster = lib.roster(classId)
            List {
                Section {
                    TextField("Class name", text: Binding(get: { draft ?? cls.name }, set: { draft = $0 }))
                        .onSubmit(saveName)
                        .onDisappear(perform: saveName)
                } footer: {
                    Text("In \(lib.course(cls.courseId)?.name ?? "its course"), which shares its quizzes and tests with its other classes.")
                }
                Section {
                    ForEach(roster) { e in
                        Button { editing = e } label: {
                            HStack {
                                CardChip(number: e.card).frame(width: 36, alignment: .leading)
                                Text(e.name)
                                if let nick = e.nickname, !nick.isEmpty { Text("“\(nick)”").foregroundStyle(.secondary) }
                                Spacer()
                                let others = lib.enrollments(of: e.studentId).filter { $0.classId != classId }.compactMap { lib.classGroup($0.classId) }
                                if !others.isEmpty {
                                    Text("also in " + others.map(lib.displayName).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { idx in store.update { l in idx.forEach { l.unenroll(roster[$0].id) } } }
                    Button { showAdd = true } label: { Label("Add students", systemImage: "person.badge.plus") }
                    if !roster.isEmpty {
                        Button { takingAttendance = true } label: { Label("Take attendance", systemImage: "person.crop.circle.badge.checkmark") }
                        Button { checkingRoom = true } label: { Label("Check the room", systemImage: "camera.viewfinder") }
                    }
                    Button { showAttendance = true } label: { Label("Attendance history", systemImage: "calendar") }
                    if !roster.isEmpty && !lib.tests(in: cls.courseId).isEmpty {
                        Button { scanningTests = true } label: { Label("Scan paper tests", systemImage: "doc.viewfinder") }
                    }
                    Button { showTeams = true } label: {
                        Label(lib.teams(in: classId).isEmpty ? "Make teams" : "Teams (\(lib.teams(in: classId).count))", systemImage: "person.3")
                    }
                } header: {
                    Text("\(roster.count) students · card number and name")
                } footer: {
                    Text("Removing a student keeps their past answers in History.")
                }
                if !roster.isEmpty {
                    Section {
                        printMenu(roster: roster, title: lib.displayName(cls))
                    } footer: {
                        Text("One page per student puts each name under its card, so students can find their own.")
                    }
                }
                Section {
                    if lib.courses.count > 1 {
                        Button { action = .moveClass(classId) } label: { Label("Move to another course…", systemImage: "arrow.right.square") }
                    }
                    if lib.hasCallOnCounts(classId) {
                        Button { action = .resetCallOns(classId) } label: { Label("Reset call-on counts…", systemImage: "arrow.counterclockwise") }
                    }
                    Button("Delete class", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(lib.displayName(cls))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if !roster.isEmpty { printMenu(roster: roster, title: lib.displayName(cls)) }
                }
            }
            .sheet(isPresented: $showAdd) { AddStudentsSheet(classId: classId) }
            .sheet(isPresented: $showTeams) { TeamsEditor(classId: classId) }
            .sheet(isPresented: $checkingRoom) { RoomCheckView(classId: classId) }
            .sheet(isPresented: $takingAttendance) { RoomCheckView(classId: classId, mode: .attendance) }
            .sheet(isPresented: $showAttendance) { AttendanceHistoryView(classId: classId) }
            .sheet(isPresented: $scanningTests) { TestScanView(courseId: cls.courseId, classId: classId) }
            .sheet(item: $editing) { e in EditEnrollmentSheet(enrollment: e) }
            .courseActions($action)
            .confirmationDialog("Delete this class and its history?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    store.update { $0.deleteClass(classId) }
                }
            }
        }
    }

    private func printMenu(roster: [Enrollment], title: String) -> some View {
        PrintCardsMenu(roster: roster, title: title)
    }

    /// Saves the name typed, unless it's empty (then the old name stays).
    private func saveName() {
        guard let draft else { return }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { store.update { try $0.renameClass(classId, to: draft) } }
        self.draft = nil
    }
}

/// Print a class's cards: one student per page, or two to a page.
struct PrintCardsMenu: View {
    let roster: [Enrollment]
    let title: String

    var body: some View {
        // A click prints one student per page; the menu has the smaller size and Save PDF.
        Menu {
            Section("One student per page (8 in)") {
                Button("Print…", systemImage: "printer") { printCards(.large) }
                saveButton(.large)
            }
            Section("Two per page (5.25 in)") {
                Button("Print…", systemImage: "printer") { printCards(.standard) }
                saveButton(.standard)
            }
        } label: { Label("Print cards", systemImage: "printer") } primaryAction: { printCards(.large) }
        .disabled(roster.isEmpty)
    }

    private func file(_ size: CardPDF.Size) -> URL? {
        try? CardPDF.make(for: roster, size: size, title: size == .large ? title : "\(title) small")
    }

    private func printCards(_ size: CardPDF.Size) {
        guard let url = file(size) else { return }
        TestMarkSheetPDF.print(url, jobName: "\(title) cards", actualSize: true)
    }

    @ViewBuilder private func saveButton(_ size: CardPDF.Size) -> some View {
        #if os(macOS)
        Button("Save PDF…", systemImage: "square.and.arrow.down") {
            guard let url = file(size) else { return }
            Task { try? await ExportButton.saveWithPanel(url, fileName: "\(title) cards\(size == .large ? "" : " small")", type: .pdf) }
        }
        #else
        if let url = file(size) { ShareLink(item: url) { Label("Save or share the PDF", systemImage: "square.and.arrow.up") } }
        #endif
    }
}

struct EditEnrollmentSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var enrollment: Enrollment

    var body: some View {
        let lib = store.library
        // A student has one card in all their classes, so it must be free in each of them.
        let classes = Set(lib.enrollments(of: enrollment.studentId).map(\.classId)).union([enrollment.classId])
        let clashIn = classes.filter { c in lib.roster(c).contains { $0.card == enrollment.card && $0.studentId != enrollment.studentId } }
        let clash = !clashIn.isEmpty
        NavigationStack {
            Form {
                TextField("Name in this class", text: $enrollment.name)
                Stepper("Card \(enrollment.card)", value: $enrollment.card, in: 1...CodeFamily.standard.cardCount)
                if clash {
                    Text("Card \(enrollment.card) is taken in \(clashIn.compactMap { lib.classGroup($0).map(lib.displayName) }.sorted().joined(separator: ", ")).")
                        .foregroundStyle(Theme.wrong)
                } else if classes.count > 1 {
                    Text("This is their card in all \(classes.count) of their classes.").font(.caption).foregroundStyle(Theme.textFaint)
                }
                if let note = lib.cardNote(for: enrollment.studentId) { Text(note).font(.caption).foregroundStyle(Theme.textFaint) }
                TextField("Scoreboard nickname (optional)", text: Binding(get: { enrollment.nickname ?? "" }, set: { enrollment.nickname = $0.isEmpty ? nil : $0 }))
            }
            .formStyle(.grouped)
            .navigationTitle("Student")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let e = enrollment
                        store.update { l in
                            let oldCard = l.enrollment(e.id)?.card
                            var kept = e
                            kept.card = oldCard ?? e.card
                            l.updateEnrollment(kept)
                            if oldCard != e.card { l.setCard(e.card, forStudent: e.studentId) }
                        }
                        dismiss()
                    }
                    .disabled(clash || enrollment.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 260)
        #endif
    }
}

/// Paste new names, or pick students who are already in another class.
/// Names that look like an existing student offer to link them; nothing is linked automatically.
struct AddStudentsSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let classId: UUID
    @State private var names = ""
    /// For each pasted line index: the existing student to use instead of a new one.
    @State private var links = [Int: UUID]()
    @State private var search = ""
    @State private var picked = Set<UUID>()

    var body: some View {
        let lib = store.library
        let pasted = Library.parseNames(names)
        let inClass = Set(lib.roster(classId).map(\.studentId))
        let others = lib.students
            .filter { !inClass.contains($0.id) }
            .filter { search.isEmpty || ([$0.name] + lib.enrollments(of: $0.id).map(\.name)).contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.name < $1.name }
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $names).frame(minHeight: 120).font(.body.monospaced())
                } header: { Text("New names, one per line") }
                if !pasted.isEmpty {
                    Section {
                        ForEach(Array(pasted.enumerated()), id: \.offset) { i, name in
                            let matches = lib.likelyMatches(for: name, excluding: inClass)
                            if matches.isEmpty {
                                LabeledContent(name, value: "new student")
                            } else {
                                Picker(name, selection: Binding(get: { links[i] }, set: { links[i] = $0 })) {
                                    Text("New student").tag(UUID?.none)
                                    ForEach(matches) { m in
                                        Text("Same as \(m.name) (\(classesText(m.id)))").tag(UUID?.some(m.id))
                                    }
                                }
                            }
                        }
                    } header: { Text("Check") } footer: { Text("If someone is already in another of your classes, choose them so their history stays together.") }
                }
                if !lib.students.isEmpty {
                    Section {
                        TextField("Search your other students", text: $search)
                        ForEach(others.prefix(50)) { s in
                            Toggle(isOn: Binding(get: { picked.contains(s.id) }, set: { if $0 { picked.insert(s.id) } else { picked.remove(s.id) } })) {
                                VStack(alignment: .leading) {
                                    Text(s.name)
                                    Text(classesText(s.id)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Text("Or add students from your other classes") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add students")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(pasted.count + picked.count)") {
                        store.update { l in
                            for (i, name) in pasted.enumerated() {
                                if let sid = links[i] { try l.enroll(studentId: sid, in: classId, name: name) } else { try l.enroll(names: [name], in: classId) }
                            }
                            for sid in picked { try l.enroll(studentId: sid, in: classId) }
                        }
                        dismiss()
                    }
                    .disabled(pasted.isEmpty && picked.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private func classesText(_ studentId: UUID) -> String {
        let lib = store.library
        let names = lib.enrollments(of: studentId).compactMap { lib.classGroup($0.classId) }.map(lib.displayName)
        return names.isEmpty ? "no classes" : names.joined(separator: ", ")
    }
}
