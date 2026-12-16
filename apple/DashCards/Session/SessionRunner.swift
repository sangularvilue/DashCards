import Foundation
import Observation
import DashCardsCore
#if os(iOS)
import UIKit
#endif

/// Starts and ends sessions and wires them to the cameras and the phone.
/// One per app; the Mac's class page and the iPhone/iPad Run tab both use it.
@MainActor @Observable
final class SessionRunner {
    private(set) var controller: SessionController?
    /// The lesson being presented, if this session is one (its questions run in `controller`).
    private(set) var lesson: LessonController?
    /// The session that just ended, for a summary.
    private(set) var finished: Session?

    /// Which camera reads the cards in this session.
    enum CameraSource: Equatable { case phone, thisDevice }
    private(set) var cameraSource: CameraSource = .thisDevice
    /// The teacher picked this device's camera ("Use this device's camera"), so a phone that
    /// comes back doesn't take over; they switch back with "Use the phone".
    private(set) var choseThisDevice = false

    private let store: LibraryStore
    private let scanner: CameraScanner
    private let remoteHost: RemoteCameraHost

    init(store: LibraryStore, scanner: CameraScanner, remoteHost: RemoteCameraHost) {
        self.store = store
        self.scanner = scanner
        self.remoteHost = remoteHost
        remoteHost.onControl = { [weak self] control in self?.handle(control) }
    }

    var inSession: Bool { controller.map { $0.phase != .done } ?? false }

    /// `resume`: carries on the class's unfinished run of this quiz, if there is one. Otherwise a new
    /// run; earlier ones stay in history.
    func start(_ config: SessionController.Config, resume: Bool = false) {
        lesson = nil
        let earlier = resume ? store.library.resumableRun(of: config.set, classId: config.classGroup.id)?.session : nil
        run(SessionController(config: config, store: store, resuming: earlier))
    }

    /// Presents a lesson to a class, with the session options in `base` (class, countdown, game, camera…).
    /// With `resume`, the class's earlier run carries on: its answers stay, it opens where they
    /// left off (the start, if that run reached the end) and game scores continue. Without it, a new run.
    func start(lesson: Lesson, base: SessionController.Config, resume: Bool = false) {
        let (l, at) = Self.prepare(lesson: lesson, base: base, resume: resume, store: store)
        l.onChange = { [weak self] in self?.pushSessionStatus() }
        self.lesson = l
        lessonBase = base
        if l.session.phase == .attendance {
            // The presentation opens once attendance is done.
            l.session.onAttendanceDone = { [weak self, weak l] in
                l?.start(at: at)
                self?.pushSessionStatus()
            }
            run(l.session)
        } else {
            run(l.session)
            l.start(at: at)
        }
    }

    /// The presentation's controllers, continuing the class's last run when `resume` (and there
    /// is one), and the step to open at.
    static func prepare(lesson: Lesson, base: SessionController.Config, resume: Bool, store: LibraryStore) -> (LessonController, Int) {
        var plan = LessonPlan(lesson: lesson, library: store.library)
        // Game mode: a lesson that doesn't end with a quiz gets a final "Leaderboard" step.
        if base.game && store.library.settings.finalLeaderboard { plan.addFinalLeaderboardIfNeeded() }
        let earlier = resume ? store.library.lastRun(ofLesson: lesson.id, classId: base.classGroup.id) : nil
        let c = SessionController(config: LessonController.config(for: lesson, plan: plan, base: base), store: store, resuming: earlier)
        return (LessonController(lesson: lesson, plan: plan, session: c), earlier.map { plan.resumePosition(of: $0) } ?? 0)
    }

    /// What ending a run leaves in history. A presentation that asked nothing leaves no session,
    /// unless the teacher stopped partway: then it's kept so the next run with this class resumes there.
    static func keepsSession(_ s: Session) -> Bool {
        guard s.lessonId != nil, s.asked.isEmpty else { return true }
        return s.lessonFinished != true && (s.lessonPosition ?? 0) > 0
    }

    /// The options a presentation was started with, for "Start fresh" partway through.
    private var lessonBase: SessionController.Config?

    /// "Start fresh" during a resumed presentation: the class's earlier answers to it are deleted
    /// from history (so they don't count twice) and the presentation starts again from the top.
    func startFresh() {
        guard let l = lesson, let c = controller, let base = lessonBase else { return }
        let keepThisCamera = choseThisDevice
        c.onPublish = nil
        c.onActiveChange = nil
        c.close()
        store.update { $0.deleteRuns(ofLesson: l.lesson.id, classId: base.classGroup.id) }
        start(lesson: store.library.lesson(l.lesson.id) ?? l.lesson, base: base)
        if keepThisCamera { useThisDeviceCamera() }
    }

    private func run(_ c: SessionController) {
        scanner.setRoster(c.rosterCards)
        scanner.setActive(false)
        c.onActiveChange = { [weak scanner] active in scanner?.setActive(active) }
        scanner.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        remoteHost.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        c.onPublish = { [weak self, weak c] in
            guard let self, let c else { return }
            if c.phase == .done {
                self.wrapUp()
            } else {
                self.pushSessionStatus()
            }
        }
        finished = nil
        controller = c
        c.publish()
        // With a phone as the camera, this device's camera stays off.
        choseThisDevice = false
        cameraSource = remoteHost.isConnected ? .phone : .thisDevice
        if cameraSource == .thisDevice { Task { await scanner.start() } }
        scanner.setActive(c.isReading)
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    /// What the phone shows and its button does, during a quiz or a lesson.
    private func pushSessionStatus() {
        guard let c = controller, c.phase != .done else { return }
        let timeUp = c.lockedByTimer && c.phase == .results ? " · time's up, answers locked" : ""
        if c.phase == .attendance {
            remoteHost.update(roster: c.rosterCards, active: true, counted: c.countedCards, button: c.advanceLabel,
                              caption: "Attendance · \(c.here.count) of \(c.roster.count) here", inSession: true,
                              answered: c.here.count, teacher: TeacherView(phase: .ready, total: c.total),
                              companion: Self.companionInfo(c, lesson: lesson))
        } else if let l = lesson {
            let caption: String
            if l.isAsking {
                caption = (c.config.questionLabels?[safe: c.index] ?? "Question") + timeUp
            } else {
                caption = "\(l.lesson.name) · \(l.position + 1) of \(l.steps.count)"
            }
            remoteHost.update(roster: c.rosterCards, active: c.phase == .open && !c.parked, counted: c.countedCards,
                              button: l.advanceLabel, caption: caption, inSession: true, canGoBack: true,
                              answered: l.isAsking ? c.answers().count : 0, teacher: Self.teacherView(c, onSlide: !l.isAsking),
                              companion: Self.companionInfo(c, lesson: l))
        } else {
            remoteHost.update(roster: c.rosterCards, active: c.phase == .open, counted: c.countedCards,
                              button: c.advanceLabel,
                              caption: c.phase == .ready ? c.config.title : "Question \(c.index + 1) of \(c.total)" + timeUp,
                              inSession: true, answered: c.answers().count, teacher: Self.teacherView(c, onSlide: false),
                              companion: Self.companionInfo(c, lesson: nil))
        }
    }

    /// The phone's compact teacher view: where the question is, the counts after the lock,
    /// the answer once revealed, and whoever is being called on.
    static func teacherView(_ c: SessionController, onSlide: Bool) -> TeacherView {
        guard !onSlide, let q = c.question else { return TeacherView(phase: .slide) }
        let phase: TeacherView.Phase
        switch c.phase {
        case .attendance, .ready, .picture: return TeacherView(phase: .ready, total: c.total)
        case .open: phase = .open
        case .results: phase = .locked
        case .reveal: phase = .revealed
        case .scoreboard, .done: phase = .scores
        }
        // Letters in the order shown, as card edges (A = 0 … D = 3).
        let letters = c.displayOrder.map { opt in ["A", "B", "C", "D"].firstIndex(of: c.letter(opt)) ?? 0 }
        let all = c.counts()
        var v = TeacherView(phase: phase, number: c.index + 1, total: c.total, letters: letters,
                            counts: phase == .open ? [] : c.displayOrder.map { all[$0] },
                            key: phase == .revealed || phase == .scores ? q.correct.flatMap { c.displayOrder.firstIndex(of: $0) } : nil,
                            canCallOn: c.canCallOn)
        if let who = c.callOn {
            v.callOn = who.name
            v.callOnAnswer = c.displayOrder.firstIndex(of: who.answer)
            v.callOnNote = who.intent.shortTitle
        } else if let nobody = c.callOnNobody {
            v.callOnNote = nobody
        }
        return v
    }

    /// For the phone walking the room with the teacher: what's on the projector, what comes next,
    /// the slide's notes and the countdown. (The host adds what the phone may control.)
    static func companionInfo(_ c: SessionController, lesson l: LessonController?) -> CompanionInfo {
        var info = CompanionInfo()
        let asking = c.phase == .open && !(l != nil && c.parked)
        if asking { info.endsAt = c.endsAt }
        if c.phase == .attendance {
            info.now = "Attendance: \(c.here.count) of \(c.roster.count) here"
            info.next = l?.step.map(l!.shortName) ?? c.config.set.questions.first?.text ?? ""
        } else if let l {
            info.now = l.step.map(l.shortName) ?? ""
            info.next = l.nextStep.map(l.shortName) ?? "End of the presentation"
            // Notes only while no question is open: the status goes out on every counted card then.
            // Settings ▸ Presentations can keep speaker notes off the phone.
            if !asking, AppSettings.shared.teaching.speakerNotesToPhone { info.notes = l.notes ?? "" }
        } else {
            let qs = c.config.set.questions
            info.now = c.phase == .ready ? c.config.title : (c.question?.text ?? "")
            let n = c.phase == .ready ? c.index : c.nextIndex
            info.next = n.flatMap { qs[safe: $0]?.text } ?? "End of the quiz"
        }
        return info
    }

    func end() {
        guard let c = controller else { return }
        if c.phase != .done { c.finish() } // publishes .done, which wraps up
        wrapUp()
    }

    private func wrapUp() {
        guard let c = controller else { return }
        finished = c.session
        if !Self.keepsSession(c.session) {
            let id = c.session.id
            store.update { $0.deleteSession(id) }
            finished = nil
        } else {
            // Ticks off what it covered on the class's day in the course plan.
            let s = c.session
            if store.library.today(of: s.classId) != nil { store.update { $0.recordPlanProgress(s) } }
        }
        controller = nil
        lesson = nil
        lessonBase = nil
        scanner.stop()
        scanner.onReads = nil
        remoteHost.onReads = nil
        pushIdleStatus()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    /// A phone connected mid-session: it takes over as the camera, unless the teacher chose
    /// this device's camera (then the session shows "The phone is back · Use the phone").
    func phoneConnectionChanged(_ connected: Bool) {
        if connected, inSession, !choseThisDevice {
            cameraSource = .phone
            scanner.stop()
        }
        if !inSession { pushIdleStatus() }
    }

    /// "Use this device's camera": the Mac's or iPad's own camera starts now and reads the cards.
    /// Kept for the rest of the session, even if the phone reconnects.
    func useThisDeviceCamera() {
        choseThisDevice = true
        cameraSource = .thisDevice
        if let c = controller { scanner.setRoster(c.rosterCards) }
        Task { await scanner.start() }
    }

    /// "Use the phone": back to the phone as the camera; this device's camera stops.
    func usePhoneCamera() {
        choseThisDevice = false
        cameraSource = .phone
        scanner.stop()
    }

    /// Between sessions the phone's button starts one with the class and quiz chosen here.
    func pushIdleStatus() {
        guard !inSession else { return }
        let config = SessionSetupView.savedConfig(store.library)
        remoteHost.update(roster: [], active: false, counted: [],
                          button: config.map { store.library.resumableRun(of: $0.set, classId: $0.classGroup.id) == nil ? "Start" : "Resume" } ?? "",
                          caption: config?.title ?? "Choose a class and a quiz with questions on the Mac or iPad",
                          inSession: false)
    }

    /// A button pressed on the phone that's the camera.
    private func handle(_ control: RemoteControl) {
        switch control {
        case .advance:
            if let lesson, inSession {
                lesson.advance()
            } else if let controller, inSession {
                controller.advance()
            } else if let config = SessionSetupView.savedConfig(store.library) {
                start(config, resume: true)
            }
        case .endSession:
            if inSession { end() }
        case .back:
            if inSession { lesson?.back() }
        case .callOn:
            guard inSession, let c = controller, c.canCallOn else { return }
            if c.callOn == nil { c.callOnSomeone() } else { c.callOnAnother() }
        case .blankOn, .blankOff:
            break // RemoteCameraHost blanks the projector itself
        }
    }
}
