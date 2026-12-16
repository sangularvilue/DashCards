import SwiftUI
import DashCardsCore

struct RunView: View {
    @Environment(SessionRunner.self) private var runner
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.setId") private var setId = ""

    var body: some View {
        NavigationStack {
            Group {
                if let controller = runner.controller, runner.inSession, controller.phase == .attendance {
                    SessionAttendanceView(controller: controller) { runner.end() }
                } else if let lesson = runner.lesson, runner.inSession {
                    LessonPresenterView(lesson: lesson) { runner.end() }
                } else if let controller = runner.controller, runner.inSession {
                    LiveSessionView(controller: controller) { runner.end() }
                } else {
                    SessionSetupView(finished: runner.finished) { runner.start($0, resume: $1) }.phoneRootPage()
                }
            }
            .navigationTitle("Run")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .onAppear { runner.pushIdleStatus() }
        .onChange(of: classId) { runner.pushIdleStatus() }
        .onChange(of: setId) { runner.pushIdleStatus() }
    }
}

/// Start, or for a class partway through the quiz, Resume and Start over.
struct StartQuizButtons: View {
    @Environment(LibraryStore.self) private var store
    let set: QuestionSet?
    let classId: UUID?
    var large = false
    let disabled: Bool
    let onStart: (_ config: SessionController.Config, _ resume: Bool) -> Void

    var body: some View {
        let run = set.flatMap { s in classId.flatMap { store.library.resumableRun(of: s, classId: $0) } }
        VStack(spacing: 8) {
            Button { start(resume: run != nil) } label: {
                Label(run.map { "Resume · \($0.next + 1) of \(set?.questions.count ?? 0)" } ?? set.map { "Start \($0.name)" } ?? "Start", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle(large: large))
            .keyboardShortcut(.return, modifiers: .command)
            if run != nil {
                if large {
                    Button("Start over") { start(resume: false) }.buttonStyle(PhoneSecondaryButtonStyle())
                } else {
                    Button("Start over") { start(resume: false) }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .disabled(disabled)
    }

    private func start(resume: Bool) {
        if let config = SessionSetupView.savedConfig(store.library) { onStart(config, resume) }
    }
}

/// A course's quizzes, then its review sets, as a picker's choices.
struct QuizChoices: View {
    let sets: [QuestionSet]

    var body: some View {
        let quizzes = sets.filter { !$0.isReview }, reviews = sets.filter(\.isReview)
        if reviews.isEmpty {
            rows(quizzes)
        } else {
            if !quizzes.isEmpty { Section("Quizzes") { rows(quizzes) } }
            Section("Review sets") { rows(reviews) }
        }
    }

    private func rows(_ list: [QuestionSet]) -> some View {
        ForEach(list) { s in Text("\(s.name) · \(s.questions.count)").tag(s.id.uuidString) }
    }
}

struct SessionSetupView: View {
    /// The class and quiz chosen on this screen, with its options, if they can start a session.
    static func savedConfig(_ lib: Library) -> SessionController.Config? {
        let d = UserDefaults.standard
        let cls = lib.classGroup(UUID(uuidString: d.string(forKey: "run.classId") ?? "") ?? UUID()) ?? lib.classes.first
        guard let cls, !lib.roster(cls.id).isEmpty else { return nil }
        let sets = lib.questionSets(in: cls.courseId)
        guard let set = sets.first(where: { $0.id.uuidString == d.string(forKey: "run.setId") }) ?? sets.first, !set.questions.isEmpty else { return nil }
        let timer = d.integer(forKey: "run.timer"), game = d.bool(forKey: "run.game")
        return .init(classGroup: cls, set: set, title: "\(lib.displayName(cls)) · \(set.name)", timerSec: timer, game: game,
                     speedBonus: game && timer > 0 && d.bool(forKey: "run.speed"),
                     scanMode: ScanMode(rawValue: d.string(forKey: "run.mode") ?? "") ?? .sweep,
                     teamRule: game ? TeamRule(rawValue: d.string(forKey: "run.teamRule") ?? "") : nil,
                     teamSource: TeamSource(rawValue: d.string(forKey: "run.teamSource") ?? "") ?? lib.preferredTeamSource(for: cls.id),
                     teamCount: max(2, d.object(forKey: "run.teamCount") as? Int ?? 2),
                     showWaiting: d.bool(forKey: "run.showWaiting"),
                     shuffleAnswers: d.bool(forKey: "run.shuffle"),
                     themeId: sessionThemeId(lib))
    }

    /// The theme chosen for this session (run.theme), or the teacher's default for quizzes.
    static func sessionThemeId(_ lib: Library) -> String {
        let chosen = UserDefaults.standard.string(forKey: AppSettings.Key.runTheme) ?? ""
        return chosen.isEmpty ? lib.settings.quizThemeId : chosen
    }

    @Environment(LibraryStore.self) private var store
    let finished: Session?
    let onStart: (_ config: SessionController.Config, _ resume: Bool) -> Void
    @AppStorage("run.classId") private var classId = ""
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
    @State private var showOptions = false
    @State private var showSettings = false

    var body: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        let sets = cls.map { lib.questionSets(in: $0.courseId) } ?? []
        let set = sets.first { $0.id.uuidString == setId } ?? sets.first
        PhonePage {
            HStack {
                Wordmark(size: 22)
                Spacer()
                if Device.isPhone {
                    // iPhone: Settings lives here (the iPad and Mac have it in the sidebar and menu).
                    Button { showSettings = true } label: { RoundIconLabel(systemImage: "gearshape") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")
                }
            }
            .padding(.top, 6)
            if Device.isPhone { BackupReminderBanner() }
            // On a phone the main job is often being the Mac's camera, so that comes first.
            if Device.isPhone { PhoneCameraCard(connectFirst: true) }
            if let done = finished, done.endedAt != nil { savedBanner(done) }
            if lib.classes.isEmpty {
                emptyHero
            } else {
                nextUp(lib, cls: cls, sets: sets, set: set)
                projectorNote.padding(.top, -8)
                recent(lib)
            }
            if !Device.isPhone { PhoneCameraCard(connectFirst: false) }
        }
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
            .frame(minWidth: 600, minHeight: 560)
            #endif
        }
        .sheet(isPresented: $showSettings) { SettingsView(inSheet: true) }
    }

    // MARK: Next up

    private func nextUp(_ lib: Library, cls: ClassGroup?, sets: [QuestionSet], set: QuestionSet?) -> some View {
        let rosterCount = cls.map { lib.roster($0.id).count } ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Next up")
            // The class: a big row that opens a menu of every class.
            Menu {
                Picker("Class", selection: Binding(get: { cls?.id.uuidString ?? "" }, set: { classId = $0 })) {
                    ForEach(lib.courses) { course in
                        Section(course.name) {
                            ForEach(lib.classes(in: course.id)) { c in
                                Text("\(c.name) · \(lib.roster(c.id).count) students").tag(c.id.uuidString)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cls?.name ?? "Choose a class").font(Theme.displayScaled(26, relativeTo: .title)).tracking(-0.5)
                            .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                        Text([cls.flatMap { lib.course($0.courseId)?.name }, "\(rosterCount) student\(rosterCount == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.textFaint)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textFaint)
                }
                .frame(minHeight: Theme.touch)
                .contentShape(Rectangle())
            }
            .plainMenu()
            .accessibilityLabel("Class: \(cls.map(lib.displayName) ?? "none")")

            if let cls, lib.hasPlan(cls.courseId) {
                PlanTodayCard(classId: cls.id)
                SectionLabel("Or run any quiz").padding(.top, 4)
            }

            // The quiz: name, size and a peek at its questions.
            VStack(alignment: .leading, spacing: 0) {
                Menu {
                    Picker("Quiz", selection: Binding(get: { set?.id.uuidString ?? "" }, set: { setId = $0 })) {
                        if sets.isEmpty { Text("No quizzes in this course yet").tag("") }
                        QuizChoices(sets: sets)
                    }
                } label: {
                    PhoneRow(title: set?.name ?? "No quizzes yet",
                             subtitle: set.map { "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")" } ?? "Write one for this course",
                             chevron: false) {
                        SymbolTile(systemImage: "list.bullet.rectangle", size: 34)
                    } trailing: {
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textFaint)
                    }
                }
                .plainMenu()
                .accessibilityLabel("Quiz: \(set?.name ?? "none")")
                if let set, !set.questions.isEmpty {
                    RowDivider().padding(.vertical, 4)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(set.questions.prefix(3).enumerated()), id: \.element.id) { i, q in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(i + 1)").font(Theme.displayScaled(14, relativeTo: .subheadline)).monospacedDigit()
                                    .foregroundStyle(Theme.textFaint).frame(width: 18, alignment: .trailing)
                                Text(rich: q.text).font(.subheadline).foregroundStyle(Theme.textMuted).lineLimit(2)
                            }
                        }
                        if set.questions.count > 3 {
                            Text("and \(set.questions.count - 3) more").font(.footnote).foregroundStyle(Theme.textFaint).padding(.leading, 28)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))

            HStack(spacing: 10) {
                if let set {
                    Button(set.questions.isEmpty ? "Add questions" : set.isReview ? "Edit" : "Edit quiz") { editingSet = set.id }
                        .buttonStyle(PhoneSecondaryButtonStyle())
                }
                if let cls {
                    Button { newQuizFor = cls.courseId } label: { Label("New quiz", systemImage: "plus") }
                        .buttonStyle(PhoneSecondaryButtonStyle())
                }
            }

            options(cls: cls, set: set)

            VStack(spacing: 8) {
                StartQuizButtons(set: set, classId: cls?.id, large: true,
                                 disabled: cls == nil || set == nil || set?.questions.isEmpty != false || rosterCount == 0, onStart: onStart)
                Text(startHint(set: set, rosterCount: rosterCount))
                    .font(.footnote).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
    }

    /// Where the class view will show (a TV, or how to reach one).
    private var projectorNote: some View {
        ProjectorDestination().font(.footnote).foregroundStyle(Theme.textFaint)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }

    /// The options, folded under one line that says what's set.
    private func options(cls: ClassGroup?, set: QuestionSet?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy) { showOptions.toggle() } } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Options").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        Text(rich: optionsSummary).font(.footnote).foregroundStyle(Theme.textFaint).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textFaint)
                        .rotationEffect(.degrees(showOptions ? 180 : 0))
                }
                .frame(minHeight: Theme.touch)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(showOptions ? "Hides the options" : "Shows the options")
            if showOptions {
                VStack(alignment: .leading, spacing: 0) {
                    optionRow("Camera") {
                        Picker("Camera", selection: $mode) {
                            Text("Hold and sweep").tag(ScanMode.sweep.rawValue)
                            Text("On a stand").tag(ScanMode.stand.rawValue)
                        }
                    }
                    RowDivider()
                    optionRow("Projector theme") {
                        ProjectorThemeMenu(themeId: Binding(get: { theme.isEmpty ? nil : theme }, set: { theme = $0 ?? "" }),
                                           defaultId: store.library.settings.quizThemeId)
                    }
                    RowDivider()
                    optionRow(timerSec > 0 ? "Countdown (locks answers)" : "Countdown") {
                        Picker("Countdown", selection: $timerSec) {
                            Text("Off").tag(0)
                            ForEach([10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) seconds").tag($0) }
                        }
                    }
                    RowDivider()
                    Toggle("Take attendance first (names appear as cards read)", isOn: $takeAttendance).frame(minHeight: Theme.touch)
                    RowDivider()
                    Toggle("Show who hasn't answered on the projector", isOn: $showWaiting).frame(minHeight: Theme.touch)
                    RowDivider()
                    Toggle("Shuffle answers (new letters each time)", isOn: $shuffleAnswers).frame(minHeight: Theme.touch)
                    ShuffleSummary(questions: set?.questions ?? [], on: shuffleAnswers, size: 13).padding(.bottom, 8)
                    RowDivider()
                    Toggle("Game mode (scores on the projector)", isOn: $game).frame(minHeight: Theme.touch)
                    RowDivider()
                    Toggle("Bonus for answering fast", isOn: Binding(get: { speedBonus && timerSec > 0 }, set: { on in
                        speedBonus = on
                        // The bonus is measured against the countdown, so it needs one.
                        if on && timerSec == 0 { timerSec = 20 }
                    }))
                    .frame(minHeight: Theme.touch)
                    .disabled(!game)
                    if game { TeamGameOptions(classId: cls?.id).padding(.vertical, 8) }
                    Text((mode == ScanMode.sweep.rawValue
                         ? "Point the phone at the class and move it slowly across the room. Each card counts after a few clear frames."
                         : "Put the device on a stand facing the class. A card counts once it's held steady for half a second.")
                         + (timerSec > 0 ? " When the countdown ends, answers lock." : ""))
                        .font(.footnote).foregroundStyle(Theme.textFaint).padding(.vertical, 8)
                }
                .font(.subheadline)
                .toggleStyle(.switch)
                .tint(Theme.accent)
            }
        }
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
    }

    private func optionRow<C: View>(_ label: String, @ViewBuilder control: () -> C) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            control().labelsHidden().pickerStyle(.menu).fixedSize()
        }
        .frame(minHeight: Theme.touch)
    }

    private var optionsSummary: String {
        var parts = [mode == ScanMode.sweep.rawValue ? "Hold and sweep" : "On a stand"]
        parts.append(ProjectorThemeSpec.named(theme.isEmpty ? store.library.settings.quizThemeId : theme).name + " theme")
        parts.append(timerSec > 0 ? "\(timerSec) s countdown" : "no countdown")
        if game { parts.append(speedBonus && timerSec > 0 ? "game, fast bonus" : "game") }
        if shuffleAnswers { parts.append("shuffled") }
        if showWaiting { parts.append("shows who's left") }
        return parts.joined(separator: " · ")
    }

    private func startHint(set: QuestionSet?, rosterCount: Int) -> String {
        if rosterCount == 0 { return "Add students to this class first, under Courses." }
        guard let set else { return "Write a quiz for this course first." }
        if set.questions.isEmpty { return "Add questions to \(set.name) first." }
        return "A phone's volume button moves to the next step, like a clicker."
    }

    // MARK: Other cards

    private var emptyHero: some View {
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Next up")
                Text("Add a course first").font(Theme.displayScaled(24, relativeTo: .title)).foregroundStyle(Theme.text)
                Text("Under Courses, create a course, paste in your students' names, and add some questions.")
                    .font(.subheadline).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                Button("Try it with sample data") { store.replace(with: .sample()) }
                    .buttonStyle(PhoneSecondaryButtonStyle())
            }
        }
    }

    private func savedBanner(_ done: Session) -> some View {
        let answered = done.asked.reduce(0) { $0 + $1.responses.count }
        let possible = done.asked.reduce(0) { $0 + $1.rosterIds.count }
        return HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Circle().fill(Theme.right))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Session saved").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text("\(done.asked.count) questions · \(answered) of \(possible) possible answers").font(.footnote).foregroundStyle(Theme.textMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.accentSoft))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.accentLine))
        .accessibilityElement(children: .combine)
    }

    /// The last few sessions, any class: what, when, and how the class did.
    @ViewBuilder private func recent(_ lib: Library) -> some View {
        let sessions = lib.sessions.filter { $0.endedAt != nil && !$0.asked.isEmpty }.sorted { $0.startedAt > $1.startedAt }.prefix(4)
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Recent").padding(.leading, 4)
                Panel(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { RowDivider(inset: 16) }
                            PhoneRow(title: s.setName,
                                     subtitle: "\(lib.classGroup(s.classId).map(lib.displayName) ?? "Removed class") · \(s.startedAt.formatted(.relative(presentation: .named)))",
                                     chevron: false) {
                                SymbolTile(systemImage: s.lessonId != nil ? "rectangle.on.rectangle" : s.game ? "trophy" : "list.bullet.rectangle", size: 34)
                            } trailing: {
                                ScoreChip(fraction: Trends.share(of: s))
                            }
                            .padding(.horizontal, 16)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

/// The phone camera: connect this iPhone to a Mac or iPad, or pair another iPhone as this device's camera.
struct PhoneCameraCard: View {
    @Environment(RemoteCameraHost.self) private var host
    /// On a phone, being the Mac's camera is the main job: its button comes first.
    var connectFirst: Bool
    @State private var showHost = false
    @AppStorage("accessoryMode") private var accessoryMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if connectFirst {
                Button { accessoryMode = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.accent)
                            .frame(width: 34, height: 34).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect to a Mac or iPad").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                            Text("Be its camera and clicker. Only card numbers and answers go over Bluetooth.")
                                .font(.footnote).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.lineStrong)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RowDivider()
            }
            Button { withAnimation(.snappy) { showHost.toggle() } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "iphone").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hostTitle).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        Text("Use another iPhone as this device's camera").font(.footnote).foregroundStyle(Theme.textFaint)
                    }
                    Spacer(minLength: 4)
                    Circle().fill(host.isConnected ? Theme.right : Theme.lineStrong).frame(width: 8, height: 8).accessibilityHidden(true)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textFaint)
                        .rotationEffect(.degrees(showHost ? 180 : 0))
                }
                .frame(minHeight: Theme.touch)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showHost {
                VStack(alignment: .leading, spacing: 10) {
                    RemoteCameraPanel(host: host).onAppear { host.start() }
                    Text("Connected over Bluetooth, the phone is the camera for the device running the session: it sends only card numbers and answers. Courses, quizzes and results also sync both ways, with no server.")
                        .font(.footnote).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
        .onAppear { if host.isConnected { showHost = true } }
    }

    private var hostTitle: String {
        switch host.link {
        case .connected(let name): "\(name) · camera ready"
        case .reconnecting(let name): "\(name) · reconnecting"
        case .notPaired: "No phone camera"
        case .unavailable: "Bluetooth unavailable"
        }
    }
}

struct ProjectorHint: View {
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        #if os(macOS)
        ProjectorStatus()
        #else
        ExternalDisplayHelp()
        #endif
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}
