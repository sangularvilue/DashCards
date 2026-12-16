import Foundation
import Observation
import DashCardsCore

/// Runs one class session: open a question, collect answers, lock, show
/// results, reveal the answer, show scores. Port of the web app's src/session.ts.
@MainActor @Observable
final class SessionController {
    /// `attendance`: before anything else, the class holds up their cards and each name appears on the
    /// projector as it reads. `picture`: a question's wide picture on its own, before the question opens.
    enum Phase: Equatable { case attendance, ready, picture, open, results, reveal, scoreboard, done }

    struct Config {
        var classGroup: ClassGroup
        var set: QuestionSet
        var title: String
        var timerSec: Int
        var game: Bool
        var speedBonus: Bool
        var scanMode: ScanMode
        /// A team game with this rule, if the source gives teams. Needs `game`.
        var teamRule: TeamRule? = nil
        var teamSource: TeamSource = .random
        /// How many teams when they're random.
        var teamCount: Int = 2
        /// Team games: students count toward their team only once they've answered (`TeamGame.onlyAnswering`).
        var teamOnlyAnswering: Bool = UserDefaults.standard.object(forKey: "run.teamOnlyAnswering") as? Bool ?? true
        /// Start by taking attendance: only the students found here are expected to answer.
        var takeAttendance: Bool = UserDefaults.standard.object(forKey: "run.attendance") as? Bool ?? true
        /// List who hasn't answered yet on the projector.
        var showWaiting = false
        /// Give the options new letters, at random, each time a question is shown.
        /// Answers are still saved against the question's own options, so sessions compare.
        var shuffleAnswers = false
        /// Presenting a lesson: the session is saved against it (`set` is then its questions, with the lesson's id and name).
        var lessonId: UUID? = nil
        /// Lessons: what the projector's top line says for each question ("Week 3 review · 2 of 5", "Question").
        var questionLabels: [String]? = nil
        /// Lessons: when a game shows the scoreboard (`LessonPlan.scoreboardAfter`).
        var scoreboardPacing: ScoreboardPacing = .endOfQuiz
        /// Lessons: the questions after which a game shows the scoreboard. nil (a quiz): after every question that scores.
        var scoreboardAfter: Set<Int>? = nil
        /// The projector's look (`ProjectorThemeSpec.id`); nil = the teacher's default.
        var themeId: String? = nil
    }

    struct LiveAnswer { var answer: Int; var rtMs: Int; var changes: Int; var manual: Bool }

    let config: Config
    let roster: [Enrollment]
    private(set) var session: Session
    private(set) var phase: Phase = .ready
    private(set) var index = 0
    private(set) var endsAt: Date?
    /// Cards seen this question that aren't on the roster (likely a wrong card).
    private(set) var strangers = Set<Int>()
    /// The countdown ran out and locked the question (rather than the teacher).
    private(set) var lockedByTimer = false

    private var tracker: AnswerTracker?
    private var overrides = [UUID: Int?]()
    private let byCard: [Int: Enrollment]
    private let store: LibraryStore
    private var timerTask: Task<Void, Never>?
    /// Tells the camera whether a question is open.
    var onActiveChange: ((Bool) -> Void)?
    /// Called whenever what's shown changes (a phone camera mirrors some of it).
    var onPublish: (() -> Void)?
    /// Lessons: called instead of moving on to the next question, so the lesson decides what comes next.
    var onNext: (() -> Void)?
    /// Lessons: what the button says when it leaves a question ("Next slide", "Finish lesson").
    var nextLabel: String?
    /// Lessons: a slide (or a look back at an earlier question) is showing, so the projector belongs to the lesson.
    private(set) var parked = false
    /// Lessons: attendance is done, so the presentation can open (instead of the first question).
    var onAttendanceDone: (() -> Void)?

    // MARK: Attendance

    /// Card reads while attendance was being taken.
    private var attendanceReads = [Int: Int]()
    /// Set by hand, or a student who turned up after attendance (late).
    private var marked = [UUID: AttendanceStatus]()
    /// Who's here, in the order they were found (the projector adds names as they come).
    private(set) var arrivals = [UUID]()
    /// Taking attendance, or took it: then only the students here are expected to answer.
    private(set) var tookAttendance = false
    /// Saved to the class's attendance for today.
    private var attendanceRecordId = UUID()
    private var attendanceDate = Date()
    /// Two reads say someone's here, as in Take attendance (RoomCheckView).
    private static let readsToBeHere = 2

    func attendanceStatus(_ e: Enrollment) -> AttendanceStatus {
        if let m = marked[e.id] { return m }
        return (attendanceReads[e.card] ?? 0) >= Self.readsToBeHere ? .present : .absent
    }

    /// The students expected to answer: everyone, or with attendance, those here.
    var here: [Enrollment] {
        guard tookAttendance else { return roster }
        let ids = Set(arrivals)
        return roster.filter { ids.contains($0.id) }
    }

    /// Tap a student while taking attendance: present → late → absent.
    func cycleAttendance(_ e: Enrollment) {
        let order: [AttendanceStatus] = [.present, .late, .absent]
        let s = attendanceStatus(e)
        marked[e.id] = order[((order.firstIndex(of: s) ?? 0) + 1) % order.count]
        refreshArrivals()
        publish()
    }

    private func refreshArrivals() {
        let ids = Set(roster.filter { attendanceStatus($0) != .absent }.map(\.id))
        arrivals.removeAll { !ids.contains($0) }
        for e in roster where ids.contains(e.id) && !arrivals.contains(e.id) { arrivals.append(e.id) }
    }

    /// Someone not marked here answered (came in late, or their card didn't read at the start).
    private func arrived(_ id: UUID) {
        guard tookAttendance, phase != .attendance, !arrivals.contains(id) else { return }
        marked[id] = .late
        arrivals.append(id)
        seat([id])
        saveAttendance()
    }

    /// Students who weren't there when the teams were made join one.
    private func seat(_ ids: [UUID]) {
        guard let g = session.teamGame, ids.contains(where: { g.teamOf[$0] == nil }) else { return }
        session.teamGame?.seat(ids, current: store.library.teamGame(for: config.classGroup.id, rule: g.rule, source: config.teamSource, randomCount: config.teamCount))
    }

    private func saveAttendance() {
        let statuses = Dictionary(uniqueKeysWithValues: roster.map { ($0.id, attendanceStatus($0)) })
        let record = AttendanceRecord(id: attendanceRecordId, classId: config.classGroup.id, date: attendanceDate, statuses: statuses)
        store.update { $0.save(record) }
    }

    /// "Everyone's here": attendance is saved, the teams are made from who's here, and the first question
    /// (or the presentation) opens.
    private func finishAttendance() {
        saveAttendance()
        if config.game, let rule = config.teamRule, !resumed || session.teamGame == nil {
            var g = store.library.teamGame(for: config.classGroup.id, rule: rule, source: config.teamSource,
                                           randomCount: config.teamCount, among: Set(arrivals))
            g?.onlyAnswering = config.teamOnlyAnswering ? true : nil
            session.teamGame = g
            save()
        } else if session.teamGame != nil {
            seat(arrivals)
            save()
        }
        phase = .ready
        onActiveChange?(false)
        if let onAttendanceDone { onAttendanceDone() } else { present() }
    }

    /// `resuming`: an earlier run of the same presentation or quiz with this class, continued (its
    /// answers stay, and game scores carry on from them) instead of starting a new session.
    init(config: Config, store: LibraryStore, resuming: Session? = nil) {
        self.config = config
        self.store = store
        roster = store.library.roster(config.classGroup.id)
        byCard = Dictionary(roster.map { ($0.card, $0) }, uniquingKeysWith: { a, _ in a })
        if var earlier = resuming {
            // Keep the teams the game started with; follow today's choice of game mode.
            if !config.game { earlier.teamGame = nil } else if earlier.teamGame == nil {
                earlier.teamGame = config.teamRule.flatMap {
                    store.library.teamGame(for: config.classGroup.id, rule: $0, source: config.teamSource, randomCount: config.teamCount)
                }
                earlier.teamGame?.onlyAnswering = config.teamOnlyAnswering ? true : nil
            }
            earlier.game = config.game
            earlier.speedBonus = config.speedBonus
            earlier.setName = config.set.name
            earlier.lessonFinished = nil
            session = earlier
            resumed = true
            if config.lessonId == nil { index = config.set.nextUnasked(in: earlier) ?? 0 }
            boardBase = earlier.asked.count // the first scoreboard after resuming shows today's gains
        } else {
            var teamGame = config.game ? config.teamRule.flatMap {
                store.library.teamGame(for: config.classGroup.id, rule: $0, source: config.teamSource, randomCount: config.teamCount)
            } : nil
            teamGame?.onlyAnswering = config.teamOnlyAnswering ? true : nil
            session = Session(classId: config.classGroup.id, setId: config.set.id, setName: config.set.name, game: config.game,
                              speedBonus: config.speedBonus, teamGame: teamGame)
            session.lessonId = config.lessonId
        }
        if config.takeAttendance {
            tookAttendance = true
            phase = .attendance
            // Taken already today (Take attendance, or an earlier session): start from it and keep it up to date.
            if let today = store.library.attendanceToday(in: config.classGroup.id) {
                attendanceRecordId = today.id
                attendanceDate = today.date
                for e in roster { if let s = today.statuses[e.id] { marked[e.id] = s } }
            }
            refreshArrivals()
        }
        if resumed && !config.takeAttendance { seat(roster.map(\.id)) }
        store.update { $0.save(session) }
        publish()
    }

    /// Reading cards now: taking attendance, or a question is open.
    var isReading: Bool { phase == .attendance || phase == .open }

    /// This session continues an earlier run (a presentation resumed with the same class).
    private(set) var resumed = false

    /// Presentations: remember where the teacher is, so presenting again to this class resumes here.
    func recordLessonPosition(_ position: Int, stepId: String?, finished: Bool = false) {
        guard session.lessonPosition != position || session.lessonStepId != stepId || (session.lessonFinished == true) != finished else { return }
        session.lessonPosition = position
        session.lessonStepId = stepId
        session.lessonFinished = finished ? true : nil
        save()
    }

    var rosterCards: Set<Int> { Set(roster.map(\.card)) }

    /// Cards whose answer has counted for the open question (taking attendance: the cards of those here).
    var countedCards: Set<Int> {
        if phase == .attendance { return Set(here.map(\.card)) }
        guard phase == .open else { return [] }
        let ids = answers()
        return Set(roster.filter { ids[$0.id] != nil }.map(\.card))
    }
    var total: Int { config.set.questions.count }
    var question: Question? { config.set.questions.indices.contains(index) ? config.set.questions[index] : nil }
    /// The question after this one: the first not asked yet (a resumed quiz may have been edited since).
    var nextIndex: Int? {
        let asked = Set(session.asked.map(\.question.id))
        return config.set.questions.indices.first { $0 != index && !asked.contains(config.set.questions[$0].id) }
    }
    var isLast: Bool { nextIndex == nil }

    /// What the class answered to question `i`, once it's been asked.
    func asked(_ i: Int) -> AskedQuestion? {
        guard config.set.questions.indices.contains(i) else { return nil }
        let id = config.set.questions[i].id
        return session.asked.last { $0.question.id == id }
    }

    /// The question's options in the order they're shown (indices into `question.options`).
    /// Shuffled per showing when the teacher turns on Shuffle answers (`AnswerShuffle`): true/false keeps
    /// True up and False down, "None of the above" and the like keep their place, and answers that name
    /// other answers by letter ("A and B") keep the whole question in order.
    private(set) var displayOrder: [Int] = []

    private func shuffleOrder() {
        guard let q = question else { displayOrder = []; return }
        var g = SystemRandomNumberGenerator()
        displayOrder = config.shuffleAnswers ? AnswerShuffle.order(options: q.options, using: &g) : Array(q.options.indices)
    }

    /// The letter an option has right now (it moves when answers are shuffled).
    func letter(_ option: Int) -> String {
        guard let q = question else { return "?" }
        return q.letter(displayOrder.firstIndex(of: option) ?? option)
    }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    /// Cards the camera has read this question, whether or not they've counted yet.
    var seenCount: Int { _ = revision; return tracker?.seenCount ?? 0 }

    /// Bumped whenever answers change, so views showing them redraw.
    private(set) var revision = 0

    /// Card reads from the camera: (card, answer) pairs seen at time t (ms, `now()` clock).
    /// The answer is the edge held up; it's turned into an option here (true/false uses A and C).
    func ingest(_ reads: [(card: Int, answer: Int)], at t: Double) {
        if phase == .attendance { ingestAttendance(reads); return }
        guard phase == .open, let tracker, let q = question else { return }
        var mine = [(card: Int, answer: Int)]()
        var changed = false
        for r in reads {
            if byCard[r.card] != nil {
                // An edge that means no option (B or D on true/false) is ignored, as if the card weren't seen.
                if let slot = q.option(forCardAnswer: r.answer) {
                    mine.append((r.card, displayOrder.indices.contains(slot) ? displayOrder[slot] : slot))
                }
            } else if strangers.insert(r.card).inserted {
                changed = true
            }
        }
        if tracker.ingest(mine, at: t) || changed {
            if tookAttendance {
                for card in tracker.answers().keys { if let e = byCard[card] { arrived(e.id) } }
            }
            publish()
        }
    }

    /// Any edge up counts: two reads of a card and that student is here.
    private func ingestAttendance(_ reads: [(card: Int, answer: Int)]) {
        var changed = false
        for r in reads {
            if let e = byCard[r.card] {
                attendanceReads[r.card, default: 0] += 1
                if attendanceReads[r.card] == Self.readsToBeHere && marked[e.id] == nil { changed = true }
            } else if strangers.insert(r.card).inserted {
                changed = true
            }
        }
        if changed {
            refreshArrivals()
            publish()
        }
    }

    func answers() -> [UUID: LiveAnswer] {
        _ = revision // the tracker isn't observable; this makes views track changes to it
        var out = [UUID: LiveAnswer]()
        switch phase {
        case .attendance, .ready, .picture:
            return out
        case .open:
            for (card, a) in tracker?.answers() ?? [:] {
                if let e = byCard[card] { out[e.id] = LiveAnswer(answer: a.answer, rtMs: a.rtMs, changes: a.changes, manual: false) }
            }
            for (id, ans) in overrides {
                if let ans { out[id] = LiveAnswer(answer: ans, rtMs: 0, changes: 0, manual: true) } else { out[id] = nil }
            }
        default:
            for r in session.asked.last?.responses ?? [] {
                out[r.enrollmentId] = LiveAnswer(answer: r.answer, rtMs: r.rtMs, changes: r.changes, manual: r.manual)
            }
        }
        return out
    }

    func counts() -> [Int] {
        var c = [0, 0, 0, 0]
        for a in answers().values { c[a.answer] += 1 }
        return c
    }

    // MARK: Steps

    /// Shows the current question: its wide picture on its own first (if the teacher wants that), else opens it.
    func present() {
        guard let q = question else { return }
        if let img = q.image, QuestionPictureLayout.showsFirst(img), AppSettings.shared.teaching.widePicturesFirst {
            timerTask?.cancel()
            tracker = nil
            endsAt = nil
            lockedByTimer = false
            overrides = [:]
            resetCallOn()
            phase = .picture
            onActiveChange?(false)
            publish()
        } else {
            open()
        }
    }

    func open() {
        guard question != nil else { return }
        if phase == .attendance { return }
        shuffleOrder()
        tracker = AnswerTracker(openedAt: Self.now(), mode: config.scanMode)
        lockedByTimer = false
        overrides = [:]
        strangers = []
        resetCallOn()
        endsAt = config.timerSec > 0 ? Date().addingTimeInterval(TimeInterval(config.timerSec)) : nil
        phase = .open
        timerTask?.cancel()
        if let endsAt {
            timerTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    if Date() >= endsAt {
                        self?.lockedByTimer = true
                        self?.lock()
                        return
                    }
                    self?.publish()
                }
            }
        }
        onActiveChange?(true)
        publish()
    }

    func lock() {
        guard phase == .open, let q = question else { return }
        timerTask?.cancel()
        tracker?.lock()
        let responses = answers().map { id, a in
            StudentResponse(enrollmentId: id, answer: a.answer, rtMs: a.rtMs, changes: a.changes, manual: a.manual)
        }
        let openedMs = tracker?.openedAt ?? Self.now()
        session.asked.append(AskedQuestion(
            question: q,
            openedAt: Date().addingTimeInterval(-(Self.now() - openedMs) / 1000),
            lockedAt: Date(),
            timerSec: config.timerSec,
            rosterIds: here.map(\.id),
            responses: responses
        ))
        endsAt = nil
        phase = .results
        save()
        onActiveChange?(false)
        publish()
    }

    /// The teacher enters or changes a student's answer by hand (nil clears it).
    func setManual(_ enrollmentId: UUID, _ answer: Int?) {
        if answer != nil { arrived(enrollmentId) }
        switch phase {
        case .open:
            overrides[enrollmentId] = .some(answer)
        case .results, .reveal, .scoreboard:
            guard var last = session.asked.popLast() else { return }
            last.responses.removeAll { $0.enrollmentId == enrollmentId }
            if let answer { last.responses.append(StudentResponse(enrollmentId: enrollmentId, answer: answer, rtMs: 0, changes: 0, manual: true)) }
            session.asked.append(last)
            save()
        default:
            return
        }
        publish()
    }

    private var hasKey: Bool { question?.correct != nil }
    /// A game shows scores after a question only if the question can change them (a quiz),
    /// or where the lesson's pacing puts the scoreboard.
    private var showsScores: Bool {
        guard config.game else { return false }
        if let after = config.scoreboardAfter { return after.contains(index) }
        return question?.countsTowardScores == true
    }

    /// How many asked questions the last scoreboard covered: its gains and movement start there.
    private var boardBase = 0
    private func leavingScoreboard() {
        if phase == .scoreboard { boardBase = session.asked.count }
    }

    /// The big button.
    func advance() {
        switch phase {
        case .attendance: finishAttendance()
        case .ready: present()
        case .picture: open()
        case .open: lock()
        case .results: if hasKey { go(.reveal) } else if showsScores { go(.scoreboard) } else { next() }
        case .reveal: if showsScores { go(.scoreboard) } else { next() }
        case .scoreboard: next()
        case .done: break
        }
    }

    var advanceLabel: String {
        let nextQ = nextLabel ?? (isLast ? "Finish" : "Next question")
        switch phase {
        case .attendance:
            let start = onAttendanceDone == nil ? firstLabel : "Start"
            return here.count == roster.count ? "Everyone's here · \(start)" : "\(start) with \(here.count) here"
        case .ready: return firstLabel
        case .picture: return "Show the question"
        case .open: return "Lock answers"
        case .results: return hasKey ? "Reveal answer" : (showsScores ? "Show scores" : nextQ)
        case .reveal: return showsScores ? "Show scores" : nextQ
        case .scoreboard: return nextQ
        case .done: return ""
        }
    }

    private var firstLabel: String { index == 0 ? "Show first question" : "Show question \(index + 1)" }

    private func go(_ p: Phase) {
        phase = p
        publish()
    }

    func next() {
        leavingScoreboard()
        if let onNext { onNext(); return }
        guard let n = nextIndex else { finish(); return }
        index = n
        present()
    }

    /// Lessons: ask question `i` now (locking any open one first).
    func ask(_ i: Int) {
        guard config.set.questions.indices.contains(i), phase != .attendance else { return }
        leavingScoreboard()
        if phase == .open { lock() }
        parked = false
        index = i
        present()
    }

    /// Lessons: step away from questions (to a slide); locks an open question first.
    func park() {
        leavingScoreboard()
        if phase == .open { lock() }
        parked = true
        resetCallOn()
        publish()
    }

    func finish() {
        parked = false // the end screen (or the podium) is the session's
        timerTask?.cancel()
        if phase == .open { lock() }
        if phase == .attendance { saveAttendance() }
        keepCallOn()
        session.endedAt = Date()
        phase = .done
        save()
        onActiveChange?(false)
        publish()
    }

    private func save() {
        let s = session
        store.update { $0.save(s) }
    }

    // MARK: Call on someone

    /// Someone suggested to explain their answer, after the lock. On the teacher's screen
    /// (and the phone's teacher view); on the projector only if the teacher shows it.
    struct CallOn: Equatable {
        var enrollmentId: UUID
        var name: String
        /// The option they chose.
        var answer: Int
        var intent: CallOnIntent
    }

    /// Who to look for. Right and wrong need a right answer; otherwise it's "Anyone".
    var callOnIntent: CallOnIntent = .right {
        didSet { if oldValue != callOnIntent, callOn != nil || callOnNobody != nil { callOnAnother() } }
    }
    private(set) var callOn: CallOn?
    /// Nobody fits the intent ("Nobody changed their answer.").
    private(set) var callOnNobody: String?
    /// Show the name (never the answer) on the projector.
    var callOnOnProjector = false { didSet { publish() } }
    /// Suggested for this question so far (and passed over with "Another", except the one showing).
    private var suggested = Set<UUID>()

    /// Answers are locked, so the teacher can call on someone.
    var canCallOn: Bool { (phase == .results || phase == .reveal) && !parked && question != nil }

    var effectiveCallOnIntent: CallOnIntent { callOnIntent.applies(hasKey: hasKey) ? callOnIntent : .anyone }

    /// Times this student has been called on in this class, over the class's whole history
    /// (not counting a suggestion showing now).
    func timesCalledOn(_ enrollmentId: UUID) -> Int {
        store.library.enrollment(enrollmentId)?.timesCalledOn ?? 0
    }

    /// Suggest someone: random, weighted by the class's history so that whoever has been called
    /// on most is about half as likely as whoever has been called on least (`CallOnPicker`).
    func callOnSomeone() {
        guard canCallOn else { return }
        keepCallOn()
        let intent = effectiveCallOnIntent
        let candidates = answers().map { CallOnCandidate(id: $0.key, answer: $0.value.answer, changes: $0.value.changes) }
        if let c = CallOnPicker.pick(intent, from: candidates, key: question?.correct,
                                     counts: store.library.callOnCounts(config.classGroup.id), skipping: suggested),
           let e = roster.first(where: { $0.id == c.id }) {
            suggested.insert(c.id)
            callOn = CallOn(enrollmentId: c.id, name: displayName(e), answer: c.answer, intent: intent)
            callOnNobody = nil
        } else {
            callOn = nil
            callOnNobody = intent.nobody
        }
        publish()
    }

    /// "Another": the one suggested wasn't called on after all, so it doesn't count, and they
    /// aren't suggested again for this question while anyone else fits.
    func callOnAnother() {
        callOn = nil
        callOnSomeone()
    }

    /// "Done": the suggestion showing was called on.
    func clearCallOn() {
        keepCallOn()
        callOnNobody = nil
        callOnOnProjector = false
        publish()
    }

    /// The rule for counting a call: the name was suggested and the teacher didn't press
    /// "Another". It's counted when they press Done, move on (next question, a slide), suggest
    /// again after Done, or end the session with it showing. Saved on the enrollment, so it syncs.
    private func keepCallOn() {
        guard let c = callOn else { return }
        callOn = nil
        store.update { $0.recordCallOn(c.enrollmentId) }
    }

    private func resetCallOn() {
        keepCallOn()
        callOn = nil
        callOnNobody = nil
        suggested = []
        if callOnOnProjector { callOnOnProjector = false }
    }

    // MARK: Game scores

    /// Points per student, over the first `through` questions asked (all by default).
    func scores(through: Int? = nil) -> [UUID: Int] {
        GameScoring.studentScores(session.asked.prefix(through ?? session.asked.count), speedBonus: config.speedBonus)
    }

    /// The team each student plays for in this session's team game.
    func team(of enrollmentId: UUID) -> Team? {
        guard let g = session.teamGame, let t = g.teamOf[enrollmentId] else { return nil }
        return g.teams.first { $0.id == t }
    }

    func displayName(_ e: Enrollment) -> String {
        if let n = e.nickname?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        let parts = e.name.split(separator: " ")
        let first = parts.first.map(String.init) ?? e.name
        let clash = roster.contains { $0.id != e.id && $0.name.split(separator: " ").first.map(String.init) == first }
        if clash, parts.count > 1, let initial = parts.last?.first { return "\(first) \(initial)." }
        return first
    }

    /// The top `n`, with points won and places moved since the last scoreboard (in a quiz, the
    /// question before; in a lesson, maybe a whole quiz block). Scores always add up over every
    /// question asked in the session, so a lesson's scores run across the whole deck.
    /// In a team game, the teams (all of them).
    func leaderboard(_ n: Int = 5) -> [LeaderRow] {
        if let game = session.teamGame { return teamLeaderboard(game) }
        let base = min(boardBase, max(0, session.asked.count - 1))
        let now = scores()
        let before = scores(through: base)
        func ranking(_ sc: [UUID: Int]) -> [UUID] {
            roster.filter { (sc[$0.id] ?? 0) > 0 }.sorted { (sc[$0.id] ?? 0, $1.name) > (sc[$1.id] ?? 0, $0.name) }.map(\.id)
        }
        let rankNow = ranking(now)
        // Places among the students on the roster with points; ties share one.
        func places(_ sc: [UUID: Int], _ ids: [UUID]) -> [UUID: Int] {
            GameScoring.places(sc.filter { ids.contains($0.key) })
        }
        let placeNow = places(now, rankNow), placeBefore = places(before, ranking(before))
        return rankNow.prefix(n).compactMap { id in
            guard let e = roster.first(where: { $0.id == id }), let place = placeNow[id] else { return nil }
            let was = placeBefore[id]
            return LeaderRow(name: displayName(e), place: place, score: now[id] ?? 0, gained: (now[id] ?? 0) - (before[id] ?? 0),
                             move: was.map { $0 - place } ?? 0, isNew: was == nil && base > 0)
        }
    }

    /// Students tied with the last one `leaderboard(n)` shows who didn't fit on it.
    func leaderboardOverflow(_ rows: [LeaderRow]) -> Int {
        guard session.teamGame == nil, let last = rows.last else { return 0 }
        let sc = scores()
        return roster.filter { sc[$0.id] == last.score }.count - rows.filter { $0.score == last.score }.count
    }

    private func teamLeaderboard(_ game: TeamGame) -> [LeaderRow] {
        GameScoring.teamStandings(session.asked, game: game, speedBonus: config.speedBonus,
                                  since: min(boardBase, max(0, session.asked.count - 1))).map {
            LeaderRow(name: $0.team.name, place: $0.place, score: $0.score, gained: $0.gained, move: $0.move, isNew: false)
        }
    }

    // MARK: Projector

    func publish() {
        revision &+= 1
        var st = ProjectorState()
        st.themeId = config.themeId
        st.title = config.title
        st.index = index
        st.total = total
        st.expected = here.count
        st.answered = answers().count
        switch phase {
        case .attendance: st.phase = .attendance
        case .ready: st.phase = .ready
        case .picture: st.phase = .picture
        case .open: st.phase = .open
        case .results: st.phase = .results
        case .reveal: st.phase = .reveal
        case .scoreboard: st.phase = .scoreboard
        case .done: st.phase = .done
        }
        if phase == .attendance {
            let byId = Dictionary(roster.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            st.present = arrivals.compactMap { byId[$0] }.map { WaitingStudent(card: $0.card, name: displayName($0)) }
            st.expected = roster.count
            st.answered = arrivals.count
        }
        if phase != .attendance && phase != .ready && phase != .done, let q = question {
            st.question = q.text
            st.image = q.image
            st.options = displayOrder.map { q.options[$0] }
            st.letters = displayOrder.indices.map(q.letter)
        }
        // The GAME tag (and the game's countdown and "16 got it right") only on questions that can score:
        // not on opinion questions or quick checks, which a lesson in game mode still asks.
        let questionScreen = [.open, .results, .reveal].contains(phase)
        st.game = config.game && (!questionScreen || question?.countsTowardScores == true)
        st.teamRule = session.teamGame?.rule
        st.speedBonus = config.speedBonus
        st.timerSec = config.timerSec
        st.timeUp = lockedByTimer && phase == .results
        if phase == .open { st.endsAt = endsAt }
        if phase == .open && config.showWaiting {
            let done = answers()
            st.waiting = here.filter { done[$0.id] == nil }.map { WaitingStudent(card: $0.card, name: displayName($0)) }
        }
        if phase == .results || phase == .reveal {
            let c = counts()
            st.counts = displayOrder.map { c[$0] }
        }
        if phase == .reveal { st.correct = question?.correct.flatMap { displayOrder.firstIndex(of: $0) } }
        if phase == .scoreboard || (phase == .done && config.game) {
            st.leaderboard = leaderboard()
            st.moreTied = leaderboardOverflow(st.leaderboard)
        }
        if let labels = config.questionLabels, labels.indices.contains(index) { st.label = labels[index] }
        // Tell the class a quick check won't count, so nobody worries about a wrong answer.
        if [.open, .results, .reveal].contains(phase), let q = question, q.isUngradedCheck {
            st.label = (st.label ?? "Question \(index + 1) of \(total)") + " · Quick check, doesn't count"
        }
        if callOnOnProjector, canCallOn, let c = callOn { st.callOn = c.name }
        if !parked, ProjectorFeed.shared.state != st { ProjectorFeed.shared.state = st }
        onPublish?()
    }

    func close() {
        keepCallOn()
        timerTask?.cancel()
        // The class keeps the session's look until the next one starts.
        var idle = ProjectorState()
        idle.themeId = config.themeId
        ProjectorFeed.shared.state = idle
    }
}
