import SwiftUI
import DashCardsCore

struct RunView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @State private var controller: SessionController?
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.setId") private var setId = ""

    var body: some View {
        NavigationStack {
            Group {
                if let controller, controller.phase != .done {
                    LiveSessionView(controller: controller) { end() }
                } else {
                    SessionSetupView(finished: controller) { start($0) }
                }
            }
            .navigationTitle("Run")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(macOS)
        // A Mac is usually the host: be ready for a phone camera from the start.
        .onAppear { remoteHost.start() }
        #endif
        .onChange(of: remoteHost.isConnected) { _, connected in
            // A phone took over as the camera mid-session: this device's camera isn't needed.
            if connected, inSession { scanner.stop() }
            if !inSession { pushIdleStatus() }
        }
        .onAppear {
            remoteHost.onControl = { control in handle(control) }
            if !inSession { pushIdleStatus() }
        }
        .onChange(of: classId) { if !inSession { pushIdleStatus() } }
        .onChange(of: setId) { if !inSession { pushIdleStatus() } }
    }

    private var inSession: Bool { controller.map { $0.phase != .done } ?? false }

    /// A button pressed on the phone that's the camera.
    private func handle(_ control: RemoteControl) {
        switch control {
        case .advance:
            if let controller, inSession {
                controller.advance()
            } else if let config = SessionSetupView.savedConfig(store.library) {
                start(config)
            }
        case .endSession:
            if inSession { end() }
        }
    }

    /// Between sessions the phone's button starts one with the choices on this screen.
    private func pushIdleStatus() {
        let config = SessionSetupView.savedConfig(store.library)
        remoteHost.update(roster: [], active: false, counted: [],
                          button: config == nil ? "" : "Start",
                          caption: config?.title ?? "Choose a class and a quiz with questions on the Mac or iPad",
                          inSession: false)
    }

    private func start(_ config: SessionController.Config) {
        let c = SessionController(config: config, store: store)
        scanner.setRoster(c.rosterCards)
        scanner.setActive(false)
        c.onActiveChange = { [weak scanner] active in scanner?.setActive(active) }
        scanner.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        remoteHost.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        c.onPublish = { [weak c, weak remoteHost] in
            guard let c, let remoteHost else { return }
            if c.phase == .done {
                pushIdleStatus()
            } else {
                remoteHost.update(roster: c.rosterCards, active: c.phase == .open, counted: c.countedCards,
                                  button: c.advanceLabel, caption: c.phase == .ready ? c.config.title : "Question \(c.index + 1) of \(c.total)",
                                  inSession: true)
            }
        }
        c.publish()
        controller = c
        // With a phone as the camera, this device's camera stays off.
        if !remoteHost.isConnected { Task { await scanner.start() } }
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    private func end() {
        controller?.finish()
        scanner.stop()
        scanner.onReads = nil
        remoteHost.onReads = nil
        pushIdleStatus()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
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
                     scanMode: ScanMode(rawValue: d.string(forKey: "run.mode") ?? "") ?? .sweep)
    }

    @Environment(LibraryStore.self) private var store
    let finished: SessionController?
    let onStart: (SessionController.Config) -> Void
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.setId") private var setId = ""
    @AppStorage("run.timer") private var timerSec = 0
    @AppStorage("run.game") private var game = false
    @AppStorage("run.speed") private var speedBonus = false
    @AppStorage("run.mode") private var mode = ScanMode.sweep.rawValue
    @State private var editingSet: UUID?

    var body: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        let sets = cls.map { lib.questionSets(in: $0.courseId) } ?? []
        let set = sets.first { $0.id.uuidString == setId } ?? sets.first
        Form {
            if let done = finished?.session, done.endedAt != nil {
                Section {
                    let answered = done.asked.reduce(0) { $0 + $1.responses.count }
                    let possible = done.asked.reduce(0) { $0 + $1.rosterIds.count }
                    Label("Session saved: \(done.asked.count) questions, \(answered) of \(possible) possible answers.", systemImage: "checkmark.circle")
                }
            }
            if lib.classes.isEmpty {
                // A phone that's only the camera for a Mac doesn't need any courses of its own.
                PhoneCameraSection()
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
                        Button {
                            if let new = store.update({ $0.addQuestionSet(to: cls.courseId, name: "Quiz \(sets.count + 1)") }) {
                                setId = new.id.uuidString
                                editingSet = new.id
                            }
                        } label: { Label("Write a new quiz", systemImage: "plus") }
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
                    Toggle("Game mode (scores on the projector)", isOn: $game)
                    Toggle("Bonus for answering fast", isOn: Binding(get: { speedBonus && timerSec > 0 }, set: { on in
                        speedBonus = on
                        // The bonus is measured against the countdown, so it needs one.
                        if on && timerSec == 0 { timerSec = 20 }
                    }))
                    .disabled(!game)
                } footer: {
                    Text(mode == ScanMode.sweep.rawValue
                         ? "Point the phone at the class and move it slowly across the room. Each card counts after a few clear frames."
                         : "Put the device on a stand facing the class. A card counts once it's held steady for half a second.")
                }
                Section {
                    Button {
                        guard let cls, let set else { return }
                        onStart(.init(classGroup: cls, set: set, title: "\(lib.displayName(cls)) · \(set.name)", timerSec: timerSec,
                                      game: game, speedBonus: game && timerSec > 0 && speedBonus, scanMode: ScanMode(rawValue: mode) ?? .sweep))
                    } label: {
                        Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(cls == nil || set == nil || set?.questions.isEmpty != false || lib.roster(cls?.id ?? UUID()).isEmpty)
                } footer: {
                    ProjectorHint()
                }
            }
            if !lib.classes.isEmpty { PhoneCameraSection() }
        }
        .formStyle(.grouped)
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
        HStack {
            Text("Open the projector window, drag it to the projector, and make it full screen.")
            Button("Open projector window") { openWindow(id: "projector") }
        }
        #else
        if display.connected {
            Label("Projector connected. It shows the class view.", systemImage: "tv")
        } else {
            Text("To show questions on the projector, connect it with an HDMI adapter, or use Screen Mirroring to an Apple TV. DashCards shows the class view there and keeps your controls on this screen.")
        }
        #endif
    }
}

/// Pairing a phone as the camera (on a Mac or iPad), or making this phone the camera.
struct PhoneCameraSection: View {
    @Environment(RemoteCameraHost.self) private var host
    #if os(iOS)
    @State private var showHost = false
    @State private var beCamera = false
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
                Button { beCamera = true } label: {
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
        .fullScreenCover(isPresented: $beCamera) { BeCameraView() }
        .onAppear { if host.isConnected { showHost = true } }
        #endif
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}
