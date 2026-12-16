import SwiftUI
import DashCardsCore

/// The Mac and iPad app (design bible §7, "Mac: library"): sidebar → class →
/// "Next up" panel. A running session takes over the whole window. (iPhones
/// use the tabs in RootView instead.)
struct HubRootView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @State private var selection: SidebarItem?
    @AppStorage("welcome.done") private var welcomeDone = false
    @State private var showWelcome = false

    enum SidebarItem: Hashable {
        case students, history, cards, modules, settings
        case course(UUID)
        case classGroup(UUID)
        case quizzes(UUID)
        case reviews(UUID)
        case tests(UUID)
        case lessons(UUID)
        case plan(UUID)
    }

    var body: some View {
        Group {
            if let controller = runner.controller, runner.inSession, controller.phase == .attendance {
                SessionAttendanceView(controller: controller) { runner.end() }
            } else if let lesson = runner.lesson, runner.inSession {
                LessonPresenterView(lesson: lesson) { runner.end() }
            } else if let controller = runner.controller, runner.inSession {
                LiveSessionView(controller: controller) { runner.end() }
            } else if showWelcome {
                WelcomeView()
            } else {
                NavigationSplitView {
                    HubSidebar(selection: $selection)
                        .navigationSplitViewColumnWidth(240)
                } detail: {
                    detail
                        // Settings ▸ Backups ▸ Remind me: a small banner when a backup is due.
                        .safeAreaInset(edge: .top, spacing: 0) {
                            BackupReminderBanner().padding(.horizontal, 16).padding(.top, 8)
                        }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 960, minHeight: 640)
        #endif
        // A presentation just added from a shared file: show its course's presentations (which opens it).
        .onChange(of: AppNavigator.shared.lessonToOpen) { _, t in if let t { selection = .lessons(t.courseId) } }
        // "Open the plan" from a class's Today card.
        .onChange(of: AppNavigator.shared.planToOpen) { _, id in
            if let id { selection = .plan(id); AppNavigator.shared.planToOpen = nil }
        }
        .backupFlows(saving: Bindable(BackupMenu.shared).saving, restoring: Bindable(BackupMenu.shared).restoring)
        // View ▸ Pair a Phone… (⇧⌘K), any time, including during a session.
        .sheet(isPresented: Bindable(PairingMenu.shared).showing) { PairingSheet(host: remoteHost) }
        .onChange(of: welcomeDone) { _, isDone in
            if isDone {
                showWelcome = false
                if let first = store.library.classes.first { selection = .classGroup(first.id) }
            }
        }
        .onAppear {
            showWelcome = !welcomeDone && store.library.courses.isEmpty
            remoteHost.start()
            if selection == nil, let first = store.library.classes.first { selection = .classGroup(first.id) }
            // For screenshots and demos: launch with -startSession YES.
            if UserDefaults.standard.bool(forKey: "startSession"), let config = SessionSetupView.savedConfig(store.library) { runner.start(config) }
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .classGroup(let id) where store.library.classGroup(id) != nil:
            ClassPage(classId: id)
        case .course(let id) where store.library.course(id) != nil:
            CourseOverview(courseId: id) { selection = $0 }
        case .quizzes(let id) where store.library.course(id) != nil:
            CourseQuizList(courseId: id)
        case .reviews(let id) where store.library.course(id) != nil:
            CourseQuizList(courseId: id, review: true)
        case .tests(let id) where store.library.course(id) != nil:
            CourseTestList(courseId: id)
        case .lessons(let id) where store.library.course(id) != nil:
            CourseLessonList(courseId: id)
        case .plan(let id) where store.library.course(id) != nil:
            CoursePlanView(courseId: id)
        case .students:
            StudentsView()
        case .history:
            HistoryView()
        case .cards:
            CardsView()
        case .modules:
            NavigationStack { ModulesView() }
        case .settings:
            SettingsView()
        default:
            if store.library.courses.isEmpty {
                ContentUnavailableView {
                    Label("No courses yet", systemImage: "books.vertical")
                } description: {
                    Text("A course (like Latin II) holds your quizzes. Each class period of it has its own roster.")
                } actions: {
                    Button("Try it with sample data") { store.replace(with: .sample()) }
                }
            } else {
                ContentUnavailableView("Choose a class", systemImage: "sidebar.left")
            }
        }
    }
}

// MARK: - Sidebar

private struct HubSidebar: View {
    @Environment(LibraryStore.self) private var store
    @Binding var selection: HubRootView.SidebarItem?
    @State private var showNewCourse = false
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        List(selection: $selection) {
            Section {
                Label("All students", systemImage: "person.2").tag(HubRootView.SidebarItem.students)
                Label("History", systemImage: "chart.bar").tag(HubRootView.SidebarItem.history)
                Label("Print cards", systemImage: "printer").tag(HubRootView.SidebarItem.cards)
                Label("Modules", systemImage: "square.grid.2x2").tag(HubRootView.SidebarItem.modules)
                #if os(iOS)
                // On a Mac, Settings is DashCards ▸ Settings… (⌘,).
                Label("Settings", systemImage: "gearshape").tag(HubRootView.SidebarItem.settings)
                #endif
            }
            ForEach(lib.courses.sorted { $0.createdAt < $1.createdAt }) { course in
                Section {
                    ForEach(lib.classes(in: course.id)) { cls in
                        ClassRow(cls: cls, count: lib.roster(cls.id).count, action: $action)
                        .tag(HubRootView.SidebarItem.classGroup(cls.id))
                        #if os(iOS)
                        .contextMenu { ClassMenuItems(classId: cls.id, action: $action) }
                        #endif
                    }
                    Button { action = .addClass(course.id) } label: {
                        Label { Text("Add a class") } icon: { Image(systemName: "plus").imageScale(.small) }
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                    .buttonStyle(.plain)
                    HStack {
                        Text("Plan")
                        Spacer()
                        let days = lib.plan(for: course.id).days.count
                        Text(days == 0 ? "" : "\(days) day\(days == 1 ? "" : "s")").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(HubRootView.SidebarItem.plan(course.id))
                    HStack {
                        Text("Quizzes")
                        Spacer()
                        Text("\(lib.questionSets(in: course.id).filter { !$0.isReview }.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(HubRootView.SidebarItem.quizzes(course.id))
                    HStack {
                        Text("Review sets")
                        Spacer()
                        Text("\(lib.questionSets(in: course.id).filter(\.isReview).count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(HubRootView.SidebarItem.reviews(course.id))
                    HStack {
                        Text("Paper tests")
                        Spacer()
                        Text("\(lib.tests(in: course.id).count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(HubRootView.SidebarItem.tests(course.id))
                    HStack {
                        Text("Presentations")
                        Spacer()
                        Text("\(lib.lessons(in: course.id).count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(HubRootView.SidebarItem.lessons(course.id))
                } header: {
                    CourseHeader(course: course, selected: selection == .course(course.id), action: $action) {
                        selection = .course(course.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        #if os(macOS)
        // Right-click a class for its menu; double-click it to rename.
        .contextMenu(forSelectionType: HubRootView.SidebarItem.self) { items in
            if items.count == 1, case .classGroup(let id)? = items.first { ClassMenuItems(classId: id, action: $action) }
        } primaryAction: { items in
            if items.count == 1, case .classGroup(let id)? = items.first { action = .renameClass(id) }
        }
        #endif
        .safeAreaInset(edge: .top) {
            Wordmark(size: 17).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 6)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Button { showNewCourse = true } label: { Label("New course", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(Theme.accentText)
                PhoneStatusRow()
            }
            .padding(12)
        }
        .sheet(isPresented: $showNewCourse) { NewCourseSheet() }
        .courseActions($action)
    }
}

/// A course's name above its classes: click it for the course overview, double-click (Mac) to rename.
/// "+" adds a class and "⋯" has everything else; on the Mac they show while the pointer is over the header.
/// A class in the sidebar: its name and student count, with the same ⋯ menu as a course
/// (shown on hover on the Mac, always on iPad).
struct ClassRow: View {
    let cls: ClassGroup
    let count: Int
    @Binding var action: CourseAction?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(cls.name).lineLimit(1)
            Spacer(minLength: 4)
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            Menu { ClassMenuItems(classId: cls.id, action: $action) } label: {
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 18).contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #endif
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Theme.textFaint)
            .help("Rename, move, delete")
            .accessibilityLabel("\(cls.name) options")
            #if os(macOS)
            .opacity(hovering ? 1 : 0)
            #endif
        }
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
    }
}

struct CourseHeader: View {
    let course: Course
    var selected = false
    @Binding var action: CourseAction?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(course.name)
                .foregroundStyle(selected ? Theme.accentText : Theme.textMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                #if os(macOS)
                .onTapGesture(count: 2) { action = .renameCourse(course.id) }
                #endif
                .onTapGesture { open() }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Rename") { action = .renameCourse(course.id) }
            Group {
                Button { action = .addClass(course.id) } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add a class")
                .accessibilityLabel("Add a class to \(course.name)")
                Menu { CourseMenuItems(courseId: course.id, action: $action) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 18).contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Rename, combine, settings")
                .accessibilityLabel("\(course.name) options")
            }
            .foregroundStyle(Theme.textFaint)
            #if os(macOS)
            .opacity(hovering ? 1 : 0)
            #endif
        }
        .contextMenu { CourseMenuItems(courseId: course.id, action: $action) }
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
    }
}

/// The phone's state at the bottom of the sidebar. Click it for the pairing code.
private struct PhoneStatusRow: View {
    @Environment(RemoteCameraHost.self) private var host
    @State private var showPairing = false

    var body: some View {
        Button { showPairing = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "iphone").font(.system(size: 18)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                Spacer(minLength: 0)
                Circle().fill(host.isConnected ? Theme.right : Theme.lineStrong).frame(width: 8, height: 8)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.window))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A sheet, not a popover: a popover from the sidebar gets squeezed on iPad.
        .sheet(isPresented: $showPairing) { PairingSheet(host: host) }
    }

    private var title: String {
        switch host.state {
        case .connected(let name): "\(name) · camera ready"
        case .waiting: host.pairedPhone.map { "\($0) · reconnecting" } ?? "No phone connected"
        case .unavailable: "Bluetooth unavailable"
        case .off: "Phone camera off"
        }
    }

    private var detail: String {
        switch host.state {
        case .connected: host.sync.summary ?? "Connected"
        case .waiting: host.pairedPhone == nil ? "Click to pair an iPhone" : "Open DashCards on it, or click to pair again"
        case .unavailable(let why): why
        case .off: "Starting Bluetooth…"
        }
    }
}

/// Rename or delete a course.
struct CourseSettingsSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    @State private var name: String?
    @State private var confirmDelete = false

    var body: some View {
        let course = store.library.course(courseId)
        let field = Binding(get: { name ?? course?.name ?? "" }, set: { name = $0 })
        let trimmed = field.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section {
                    TextField("Course name", text: field)
                } footer: {
                    Text("Classes in it: \(store.library.classes(in: courseId).map(\.name).joined(separator: ", ")). They share its quizzes and tests.")
                }
                Section {
                    Button("Delete course", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Deletes its classes, quizzes, tests and history.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Course settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let name, trimmed != course?.name { store.update { try $0.renameCourse(courseId, to: name) } }
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
            .confirmationDialog("Delete \(course?.name ?? "this course"), its classes, quizzes, tests and history?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    store.update { $0.deleteCourse(courseId) }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 260)
        #endif
    }
}

// MARK: - Class page

private struct ClassPage: View {
    @Environment(LibraryStore.self) private var store
    let classId: UUID
    @State private var selected = Set<UUID>()
    @State private var editing: Enrollment?
    @State private var showAdd = false
    @State private var showInspector = true
    @State private var showTeams = false
    @State private var checkingRoom = false
    @State private var takingAttendance = false
    @State private var showAttendance = false
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        if let cls = lib.classGroup(classId) {
            let roster = lib.roster(classId)
            HStack(spacing: 0) {
            VStack(spacing: 0) {
                header(cls, roster: roster)
                Divider().overlay(Theme.line)
                Table(roster, selection: $selected) {
                    TableColumn("Card") { e in CardChip(number: e.card) }.width(56)
                    TableColumn("Name") { e in
                        HStack(spacing: 6) {
                            Text(e.name).fontWeight(.medium)
                            if let nick = e.nickname, !nick.isEmpty { Text("“\(nick)”").foregroundStyle(Theme.textFaint) }
                        }
                    }
                    TableColumn("Team") { e in
                        Text(lib.teams(in: classId).first { $0.id == e.teamId }?.name ?? "").foregroundStyle(Theme.textMuted)
                    }
                    .width(min: 60, ideal: 110)
                    TableColumn("Also in") { e in
                        let others = lib.enrollments(of: e.studentId).filter { $0.classId != classId }.compactMap { lib.classGroup($0.classId) }
                        Text(others.map(lib.displayName).joined(separator: ", ")).foregroundStyle(Theme.textFaint)
                    }
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if ids.count == 1, let e = roster.first(where: { ids.contains($0.id) }) {
                        Button("Edit…") { editing = e }
                    }
                    Button("Remove from class", role: .destructive) {
                        store.update { l in ids.forEach { l.unenroll($0) } }
                    }
                } primaryAction: { ids in
                    if let e = roster.first(where: { ids.contains($0.id) }) { editing = e }
                }
                .overlay {
                    if roster.isEmpty {
                        ContentUnavailableView {
                            Label("No students yet", systemImage: "person.badge.plus")
                        } actions: {
                            Button("Add students") { showAdd = true }
                        }
                    }
                }
                Divider().overlay(Theme.line)
                footer(cls, roster: roster)
            }
            .background(Theme.window)
            // A plain column, not .inspector: an inspector beside a Table in a split view
            // sent AppKit into a constraint loop at launch.
            if showInspector {
                Divider().overlay(Theme.line)
                NextUpPanel(classId: classId).frame(width: 340)
            }
            }
            .toolbar {
                ToolbarItem {
                    Button { showInspector.toggle() } label: { Label("Next up", systemImage: "sidebar.right") }
                }
            }
            .navigationTitle("")
            .sheet(isPresented: $showAdd) { AddStudentsSheet(classId: classId) }
            .sheet(isPresented: $showTeams) { TeamsEditor(classId: classId) }
            .sheet(isPresented: $checkingRoom) { RoomCheckView(classId: classId) }
            .sheet(isPresented: $takingAttendance) { RoomCheckView(classId: classId, mode: .attendance) }
            .sheet(isPresented: $showAttendance) { AttendanceHistoryView(classId: classId) }
            .sheet(item: $editing) { e in EditEnrollmentSheet(enrollment: e) }
            .courseActions($action)
        }
    }

    private func header(_ cls: ClassGroup, roster: [Enrollment]) -> some View {
        let lib = store.library
        let cards = roster.map(\.card)
        var sub = [lib.course(cls.courseId)?.name ?? "", "\(roster.count) student\(roster.count == 1 ? "" : "s")"]
        if let lo = cards.min(), let hi = cards.max() { sub.append(lo == hi ? "card \(lo)" : "cards \(lo)–\(hi)") }
        return VStack(alignment: .leading, spacing: 2) {
            Text(cls.name).font(.system(size: 22, weight: .bold))
            Text(sub.filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(_ cls: ClassGroup, roster: [Enrollment]) -> some View {
        HStack(spacing: 10) {
            Text("Double-click a student to edit their name, card or nickname.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            Spacer()
            Button("Add students") { showAdd = true }.buttonStyle(SecondaryButtonStyle())
            Button("Teams…") { showTeams = true }.buttonStyle(SecondaryButtonStyle())
            if !roster.isEmpty { Button("Take attendance…") { takingAttendance = true }.buttonStyle(SecondaryButtonStyle()) }
            if !roster.isEmpty { PrintCardsMenu(roster: roster, title: store.library.displayName(cls)).fixedSize() }
            Menu {
                Button("Check the room…") { checkingRoom = true }.disabled(roster.isEmpty)
                Button("Attendance history…") { showAttendance = true }
                Divider()
                Button("Rename class…") { action = .renameClass(classId) }
                Button("Move to course…") { action = .moveClass(classId) }.disabled(store.library.courses.count < 2)
                Button("Reset call-on counts…") { action = .resetCallOns(classId) }.disabled(!store.library.hasCallOnCounts(classId))
                Divider()
                Button("Delete class…", role: .destructive) { action = .deleteClass(classId) }
            } label: { Image(systemName: "ellipsis.circle") }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .fixedSize()
                .accessibilityLabel("More")
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}

// MARK: - Next up

/// The inspector: pick a quiz and options for this class, then Start.
private struct NextUpPanel: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    let classId: UUID
    @AppStorage("run.classId") private var savedClassId = ""
    @AppStorage("run.setId") private var setId = ""
    @AppStorage("run.timer") private var timerSec = 0
    @AppStorage("run.game") private var game = false
    @AppStorage("run.speed") private var speedBonus = false
    @AppStorage("run.mode") private var mode = ScanMode.sweep.rawValue
    @AppStorage("run.attendance") private var takeAttendance = true
    @AppStorage("run.showWaiting") private var showWaiting = false
    @AppStorage("run.shuffle") private var shuffleAnswers = false
    @AppStorage("run.theme") private var theme = ""
    @State private var editingSet: UUID?
    @State private var newQuizFor: UUID?
    @State private var showAll = false

    var body: some View {
        let lib = store.library
        let cls = lib.classGroup(classId)
        let sets = cls.map { lib.questionSets(in: $0.courseId) } ?? []
        let set = sets.first { $0.id.uuidString == setId } ?? sets.first
        let rosterCount = lib.roster(classId).count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let cls, lib.hasPlan(cls.courseId) {
                    PlanTodayCard(classId: classId) { AppNavigator.shared.planToOpen = cls.courseId }
                }
                SectionLabel(cls.map { lib.hasPlan($0.courseId) } == true ? "Or run any quiz" : "Next up")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quiz").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    Picker("Quiz", selection: Binding(get: { set?.id.uuidString ?? "" }, set: { setId = $0 })) {
                        if sets.isEmpty { Text("No quizzes in this course yet").tag("") }
                        QuizChoices(sets: sets)
                    }
                    .labelsHidden()
                    HStack(spacing: 12) {
                        if let set { Button(set.questions.isEmpty ? "Add questions" : set.isReview ? "Edit" : "Edit quiz") { editingSet = set.id } }
                        if let cls {
                            Button("New quiz") { newQuizFor = cls.courseId }
                        }
                    }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
                }
                if let set, !set.questions.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(set.questions.enumerated().prefix(showAll || set.questions.count <= 10 ? .max : 5)), id: \.element.id) { i, q in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(i + 1)" + (q.tags.isEmpty ? "" : " · " + q.tags.joined(separator: ", ")))
                                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                                Text(rich: q.text).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                Text(rich: q.options.indices.map { k in "\(q.letter(k)) \(q.options[k])" + (q.correct == k ? " ✓" : "") }.joined(separator: " · "))
                                    .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                                ShuffleNote(options: q.options)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
                        }
                        if !showAll && set.questions.count > 10 {
                            Button("Show all \(set.questions.count)") { showAll = true }
                                .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
                        }
                    }
                }

                SectionLabel("Options").padding(.top, 4)
                VStack(spacing: 10) {
                    optionRow("Projector theme") {
                        ProjectorThemeMenu(themeId: Binding(get: { theme.isEmpty ? nil : theme }, set: { theme = $0 ?? "" }),
                                           defaultId: lib.settings.quizThemeId)
                    }
                    optionRow(timerSec > 0 ? "Countdown (locks answers)" : "Countdown") {
                        Picker("Countdown", selection: $timerSec) {
                            Text("Off").tag(0)
                            ForEach([10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) seconds").tag($0) }
                        }
                    }
                    optionRow("Take attendance first") {
                        Toggle("Take attendance first", isOn: $takeAttendance)
                    }
                    optionRow("Show who hasn't answered on the projector") {
                        Toggle("Show who hasn't answered on the projector", isOn: $showWaiting)
                    }
                    optionRow("Shuffle answers (new letters each time)") {
                        Toggle("Shuffle answers (new letters each time)", isOn: $shuffleAnswers)
                    }
                    ShuffleSummary(questions: set?.questions ?? [], on: shuffleAnswers)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    optionRow("Game scores on the projector") {
                        Toggle("Game scores on the projector", isOn: $game)
                    }
                    optionRow("Bonus for answering fast") {
                        Toggle("Bonus for answering fast", isOn: Binding(get: { speedBonus && timerSec > 0 }, set: { on in
                            speedBonus = on
                            if on && timerSec == 0 { timerSec = 20 }
                        }))
                    }
                    .disabled(!game)
                    if game { TeamGameOptions(classId: classId) }
                    optionRow("Camera") {
                        Picker("Camera", selection: $mode) {
                            Text("Hold and sweep").tag(ScanMode.sweep.rawValue)
                            Text("On a stand").tag(ScanMode.stand.rawValue)
                        }
                    }
                }
                .toggleStyle(.switch).controlSize(.small)

                VStack(spacing: 8) {
                    StartQuizButtons(set: set, classId: classId, disabled: set?.questions.isEmpty != false || rosterCount == 0) {
                        runner.start($0, resume: $1)
                    }
                    Text(startHint(set: set, rosterCount: rosterCount))
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.top, 8)
                ProjectorButton().padding(.top, 4)
            }
            .padding(20)
        }
        .background(Theme.canvas)
        .onAppear { claimClass() }
        .onChange(of: classId) { claimClass() }
        .onChange(of: setId) { showAll = false; runner.pushIdleStatus() }
        .sheet(item: $newQuizFor) { courseId in
            NewQuizSheet(courseId: courseId) { id, _ in
                setId = id.uuidString
                editingSet = id
            }
        }
        .sheet(item: $editingSet) { id in
            NavigationStack {
                QuestionSetEditor(setId: id)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingSet = nil } } }
            }
            #if os(macOS)
            .frame(minWidth: 640, minHeight: 600)
            #endif
        }
    }

    private func optionRow<C: View>(_ label: String, @ViewBuilder control: () -> C) -> some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
    }

    /// The class on screen is the one the phone's Start button starts.
    private func claimClass() {
        savedClassId = classId.uuidString
        runner.pushIdleStatus()
    }

    private func startHint(set: QuestionSet?, rosterCount: Int) -> String {
        if rosterCount == 0 { return "Add students to this class first." }
        guard let set else { return "Write a quiz for this course first." }
        if set.questions.isEmpty { return "Add questions to \(set.name) first." }
        return "⌘↩ here, or the button on the phone"
    }
}

/// Opens the projector window (Mac); on an iPad, says how to connect one.
private struct ProjectorButton: View {
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    var body: some View {
        #if os(macOS)
        macBody
        #else
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Projector")
            ProjectorHint().font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
        #endif
    }

    #if os(macOS)
    private var macBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Projector")
            ProjectorDestination()
            Text("Shows only what the class should see. ⇧⌘P puts it full screen on the projector from anywhere.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }
    #endif
}

// MARK: - Quizzes

private struct CourseQuizList: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    var review = false
    @State private var path = [UUID]()
    @State private var showNewQuiz = false
    @State private var sharing = false
    @State private var sharingOne: ShareChoice?

    var body: some View {
        let lib = store.library
        let sets = lib.questionSets(in: courseId).filter { $0.isReview == review }
        NavigationStack(path: $path) {
            List {
                ForEach(sets) { set in
                    NavigationLink(value: set.id) {
                        LabeledContent(set.name, value: "\(set.questions.count) question\(set.questions.count == 1 ? "" : "s")")
                    }
                    .contextMenu { Button { sharingOne = .quiz(set.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                }
                .onDelete { idx in store.update { l in idx.forEach { l.deleteQuestionSet(sets[$0].id) } } }
            }
            .overlay {
                if sets.isEmpty && review {
                    ContentUnavailableView("No review sets", systemImage: "list.bullet.rectangle")
                } else if sets.isEmpty {
                    ContentUnavailableView("No quizzes yet", systemImage: "list.bullet.rectangle", description: Text("Every class of \(lib.course(courseId)?.name ?? "this course") can use its quizzes."))
                }
            }
            .navigationTitle("\(lib.course(courseId)?.name ?? "") \(review ? "review sets" : "quizzes")")
            .navigationDestination(for: UUID.self) { QuestionSetEditor(setId: $0) }
            .sheet(isPresented: $showNewQuiz) { NewQuizSheet(courseId: courseId, review: review) { id, _ in path = [id] } }
            .sheet(isPresented: $sharing) { ShareSheet(courseId: courseId) }
            .shareSheet($sharingOne, library: lib)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNewQuiz = true } label: { Label(review ? "New review set" : "New quiz", systemImage: "plus") }
                }
                ToolbarItem {
                    Button { sharing = true } label: { Label("Share as a module…", systemImage: "square.and.arrow.up") }
                        .disabled(sets.allSatisfy { $0.questions.isEmpty })
                }
            }
        }
    }
}
