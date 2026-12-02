import UniformTypeIdentifiers
import SwiftUI
import DashCardsCore

struct ClassDetailView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let classId: UUID
    @State private var showAdd = false
    @State private var editing: Enrollment?
    @State private var removing: Enrollment?
    @State private var showTeams = false
    @State private var checkingRoom = false
    @State private var takingAttendance = false
    @State private var showAttendance = false
    @State private var scanningTests = false
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        if let cls = lib.classGroup(classId) {
            let roster = lib.roster(classId)
            let teams = lib.teams(in: classId)
            PhonePage {
                PhonePageHeader(title: cls.name, subtitle: subtitle(cls, roster: roster), eyebrow: lib.course(cls.courseId)?.name) {
                    Menu { ClassMenuItems(classId: classId, action: $action) } label: { RoundIconLabel(systemImage: "ellipsis") }
                        .plainMenu()
                        .accessibilityLabel("\(cls.name) options")
                }

                // What a teacher does with a class, as big tiles.
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    if !roster.isEmpty {
                        tile("Take attendance", "person.crop.circle.badge.checkmark") { takingAttendance = true }
                        tile("Check the room", "camera.viewfinder") { checkingRoom = true }
                        PrintCardsMenu(roster: roster, title: lib.displayName(cls), tile: true)
                    }
                    tile(teams.isEmpty ? "Make teams" : "Teams (\(teams.count))", "person.3") { showTeams = true }
                    tile("Attendance history", "calendar") { showAttendance = true }
                    if !roster.isEmpty && !lib.tests(in: cls.courseId).isEmpty {
                        tile("Scan paper tests", "doc.viewfinder") { scanningTests = true }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SectionLabel("Roster")
                        Spacer()
                        Text("Tap to edit").font(.footnote).foregroundStyle(Theme.textFaint)
                    }
                    .padding(.horizontal, 4)
                    Panel(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(roster.enumerated()), id: \.element.id) { i, e in
                                if i > 0 { RowDivider(inset: 58) }
                                Button { editing = e } label: { studentRow(e, lib: lib, teams: teams) }
                                    .buttonStyle(PressableStyle())
                                    .contextMenu {
                                        Button("Edit…", systemImage: "pencil") { editing = e }
                                        Button("Remove from class", systemImage: "person.badge.minus", role: .destructive) { removing = e }
                                    }
                                    .accessibilityAction(named: "Remove from class") { removing = e }
                            }
                            if !roster.isEmpty { RowDivider() }
                            AddRow(title: "Add students", systemImage: "person.badge.plus") { showAdd = true }
                                .padding(.horizontal, 14)
                        }
                    }
                    Text("Removing a student keeps their past answers in History. Touch and hold a student to remove them.")
                        .font(.footnote).foregroundStyle(Theme.textFaint).padding(.horizontal, 4)
                }
                if !roster.isEmpty {
                    Text("Print cards: one page per student puts each name under its card, so students can find their own.")
                        .font(.footnote).foregroundStyle(Theme.textFaint).padding(.horizontal, 4)
                }
            }
            .phonePushedPage()
            .sheet(isPresented: $showAdd) { AddStudentsSheet(classId: classId) }
            .sheet(isPresented: $showTeams) { TeamsEditor(classId: classId) }
            .sheet(isPresented: $checkingRoom) { RoomCheckView(classId: classId) }
            .sheet(isPresented: $takingAttendance) { RoomCheckView(classId: classId, mode: .attendance) }
            .sheet(isPresented: $showAttendance) { AttendanceHistoryView(classId: classId) }
            .sheet(isPresented: $scanningTests) { TestScanView(courseId: cls.courseId, classId: classId) }
            .sheet(item: $editing) { e in EditEnrollmentSheet(enrollment: e) }
            .courseActions($action)
            .confirmationDialog("Remove \(removing?.name ?? "this student") from \(cls.name)?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let id = removing?.id { store.update { $0.unenroll(id) } }
                    removing = nil
                }
            } message: { Text("Their past answers stay in History.") }
        } else {
            // Deleted (from its ⋯ menu): back to the list.
            Color.clear.onAppear { dismiss() }
        }
    }

    private func subtitle(_ cls: ClassGroup, roster: [Enrollment]) -> String {
        let cards = roster.map(\.card)
        var parts = ["\(roster.count) student\(roster.count == 1 ? "" : "s")"]
        if let lo = cards.min(), let hi = cards.max() { parts.append(lo == hi ? "card \(lo)" : "cards \(lo)–\(hi)") }
        return parts.joined(separator: " · ")
    }

    private func tile(_ title: String, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { ActionTile(title: title, systemImage: systemImage) }.buttonStyle(PressableStyle())
    }

    private func studentRow(_ e: Enrollment, lib: Library, teams: [Team]) -> some View {
        let others = lib.enrollments(of: e.studentId).filter { $0.classId != classId }.compactMap { lib.classGroup($0.classId) }
        var details = [String]()
        if let nick = e.nickname, !nick.isEmpty { details.append("“\(nick)”") }
        if let team = teams.first(where: { $0.id == e.teamId }) { details.append(team.name) }
        if !others.isEmpty { details.append("also in " + others.map(lib.displayName).joined(separator: ", ")) }
        return HStack(spacing: 12) {
            CardChip(number: e.card).frame(width: 32, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                if !details.isEmpty { Text(details.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.textFaint).lineLimit(2) }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.lineStrong).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: Theme.touch + 6)
        .contentShape(Rectangle())
    }
}

/// Print a class's cards: one student per page, or two to a page.
struct PrintCardsMenu: View {
    let roster: [Enrollment]
    let title: String
    /// The phone's class page: an action tile.
    var tile = false

    var body: some View {
        if tile { menu.buttonStyle(PressableStyle()) } else { menu }
    }

    private var menu: some View {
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
        } label: {
            if tile { ActionTile(title: "Print cards", systemImage: "printer") } else { Label("Print cards", systemImage: "printer") }
        } primaryAction: { printCards(.large) }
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
