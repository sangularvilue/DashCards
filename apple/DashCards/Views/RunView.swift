import SwiftUI
import DashCardsCore

struct RunView: View {
    @Environment(SessionRunner.self) private var runner
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.setId") private var setId = ""

    var body: some View {
        NavigationStack {
            Group {
                if let lesson = runner.lesson, runner.inSession {
                    LessonPresenterView(lesson: lesson) { runner.end() }
                } else if let controller = runner.controller, runner.inSession {
                    LiveSessionView(controller: controller) { runner.end() }
                } else {
                    SessionSetupView(finished: runner.finished) { runner.start($0) }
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
                     shuffleAnswers: d.bool(forKey: "run.shuffle"))
    }

    @Environment(LibraryStore.self) private var store
    let finished: Session?
    let onStart: (SessionController.Config) -> Void
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.setId") private var setId = ""
    @AppStorage("run.timer") private var timerSec = 0
    @AppStorage("run.game") private var game = false
    @AppStorage("run.speed") private var speedBonus = false
    @AppStorage("run.mode") private var mode = ScanMode.sweep.rawValue
    @AppStorage("run.showWaiting") private var showWaiting = false
    @AppStorage("run.shuffle") private var shuffleAnswers = false
    @State private var editingSet: UUID?
    @State private var newQuizFor: UUID?

    var body: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        let sets = cls.map { lib.questionSets(in: $0.courseId) } ?? []
        let set = sets.first { $0.id.uuidString == setId } ?? sets.first
        Form {
            Section {
                Wordmark(size: 20)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 0, trailing: 4))
            #if os(iOS)
            // On a phone the main job is being the Mac's camera, so that comes first.
            if UIDevice.current.userInterfaceIdiom == .phone { PhoneCameraSection() }
            #endif
            if let done = finished, done.endedAt != nil {
                Section {
                    let answered = done.asked.reduce(0) { $0 + $1.responses.count }
                    let possible = done.asked.reduce(0) { $0 + $1.rosterIds.count }
                    Label("Session saved: \(done.asked.count) questions, \(answered) of \(possible) possible answers.", systemImage: "checkmark.circle")
                }
            }
            if lib.classes.isEmpty {
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom != .phone { PhoneCameraSection() }
                #endif
                Section {
                    ContentUnavailableView("Add a course first", systemImage: "books.vertical", description: Text("Under Courses, create a course, paste in your students' names, and add some questions."))
                }
            } else {
                Section("Class and questions") {
                    Picker("Class", selection: Binding(get: { cls?.id.uuidString ?? "" }, set: { classId = $0 })) {
                        ForEach(lib.courses) { course in
                            ForEach(lib.classes(in: course.id)) { c in
                                Text("\(lib.displayName(c)) (\(lib.roster(c.id).count))").tag(c.id.uuidString)
                            }
                        }
                    }
                    Picker("Quiz", selection: Binding(get: { set?.id.uuidString ?? "" }, set: { setId = $0 })) {
                        if sets.isEmpty { Text("No quizzes in this course yet").tag("") }
                        ForEach(sets) { s in Text("\(s.name) (\(s.questions.count))").tag(s.id.uuidString) }
                    }
                    if let set {
                        Button { editingSet = set.id } label: {
                            Label(set.questions.isEmpty ? "Add questions to \(set.name)" : "Edit \(set.name)", systemImage: "square.and.pencil")
                        }
                    }
                    if let cls {
                        Button { newQuizFor = cls.courseId } label: { Label("New quiz", systemImage: "plus") }
                    }
                }
                Section {
                    Picker("Camera", selection: $mode) {
                        Text("Hold and sweep").tag(ScanMode.sweep.rawValue)
                        Text("On a stand").tag(ScanMode.stand.rawValue)
                    }
                    Picker("Countdown", selection: $timerSec) {
                        Text("Off (I'll lock answers)").tag(0)
                        ForEach([10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) seconds").tag($0) }
                    }
                    Toggle("Show who hasn't answered on the projector", isOn: $showWaiting)
                    Toggle("Shuffle answers (new letters each time)", isOn: $shuffleAnswers)
                    Toggle("Game mode (scores on the projector)", isOn: $game)
                    Toggle("Bonus for answering fast", isOn: Binding(get: { speedBonus && timerSec > 0 }, set: { on in
                        speedBonus = on
                        // The bonus is measured against the countdown, so it needs one.
                        if on && timerSec == 0 { timerSec = 20 }
                    }))
                    .disabled(!game)
                    if game { TeamGameOptions(classId: cls?.id) }
                } footer: {
                    Text((mode == ScanMode.sweep.rawValue
                         ? "Point the phone at the class and move it slowly across the room. Each card counts after a few clear frames."
                         : "Put the device on a stand facing the class. A card counts once it's held steady for half a second.")
                         + (timerSec > 0 ? " When the countdown ends, answers lock." : ""))
                }
                Section {
                    Button {
                        if let config = SessionSetupView.savedConfig(store.library) { onStart(config) }
                    } label: {
                        Text(set.map { "Start \($0.name)" } ?? "Start")
                    }
                    .buttonStyle(PrimaryButtonStyle(large: true))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .disabled(cls == nil || set == nil || set?.questions.isEmpty != false || lib.roster(cls?.id ?? UUID()).isEmpty)
                } footer: {
                    ProjectorDestination()
                }
            }
            #if os(iOS)
            if !lib.classes.isEmpty && UIDevice.current.userInterfaceIdiom != .phone { PhoneCameraSection() }
            #else
            if !lib.classes.isEmpty { PhoneCameraSection() }
            #endif
        }
        .formStyle(.grouped)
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
    }
}

struct ProjectorHint: View {
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var display = ExternalDisplay.shared

    var body: some View {
        #if os(macOS)
        ProjectorStatus()
        #else
        if display.connected {
            Label("TV or projector connected. It shows the class view; your controls stay here.", systemImage: "tv")
        } else {
            Label("To show questions on a TV, turn on Screen Mirroring in Control Center (or plug in an HDMI adapter). DashCards shows the class view there and keeps your controls here.", systemImage: "tv.slash")
        }
        #endif
    }
}

/// Pairing a phone as the camera (on a Mac or iPad), or making this phone the camera.
struct PhoneCameraSection: View {
    @Environment(RemoteCameraHost.self) private var host
    #if os(iOS)
    @State private var showHost = false
    @AppStorage("accessoryMode") private var accessoryMode = false
    #endif

    var body: some View {
        #if os(macOS)
        Section {
            RemoteCameraPanel(host: host)
        } header: {
            Text("Camera")
        } footer: {
            Text("Without a phone, DashCards uses this Mac's camera.")
        }
        #else
        Section {
            if UIDevice.current.userInterfaceIdiom == .phone {
                Button { accessoryMode = true } label: {
                    Label("Connect to a Mac or iPad", systemImage: "camera.viewfinder")
                }
            }
            DisclosureGroup("Use an iPhone as this device's camera", isExpanded: $showHost) {
                RemoteCameraPanel(host: host).onAppear { host.start() }
            }
        } header: {
            Text("Phone camera")
        } footer: {
            Text("Connected over Bluetooth, the phone is the camera for the device running the session: it sends only card numbers and answers. Courses, quizzes and results also sync both ways, with no server.")
        }
        .onAppear { if host.isConnected { showHost = true } }
        #endif
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}
