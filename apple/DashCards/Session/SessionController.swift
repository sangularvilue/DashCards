import Foundation
import Observation
import DashCardsCore

/// Runs one class session: open a question, collect answers, lock, show
/// results, reveal the answer, show scores. Port of the web app's src/session.ts.
@MainActor @Observable
final class SessionController {
    enum Phase: Equatable { case ready, open, results, reveal, scoreboard, done }

    struct Config {
        var classGroup: ClassGroup
        var set: QuestionSet
        var title: String
        var timerSec: Int
        var game: Bool
        var speedBonus: Bool
        var scanMode: ScanMode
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

    init(config: Config, store: LibraryStore) {
        self.config = config
        self.store = store
        roster = store.library.roster(config.classGroup.id)
        byCard = Dictionary(roster.map { ($0.card, $0) }, uniquingKeysWith: { a, _ in a })
        session = Session(classId: config.classGroup.id, setId: config.set.id, setName: config.set.name, game: config.game, speedBonus: config.speedBonus)
        store.update { $0.save(session) }
        publish()
    }

    var rosterCards: Set<Int> { Set(roster.map(\.card)) }

    /// Cards whose answer has counted for the open question.
    var countedCards: Set<Int> {
        guard phase == .open else { return [] }
        let ids = answers()
        return Set(roster.filter { ids[$0.id] != nil }.map(\.card))
    }
    var total: Int { config.set.questions.count }
    var question: Question? { config.set.questions.indices.contains(index) ? config.set.questions[index] : nil }
    var isLast: Bool { index >= total - 1 }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    /// Bumped whenever answers change, so views showing them redraw.
    private(set) var revision = 0

    /// Card reads from the camera: (card, answer) pairs seen at time t (ms, `now()` clock).
    /// The answer is the edge held up; it's turned into an option here (true/false uses A and C).
    func ingest(_ reads: [(card: Int, answer: Int)], at t: Double) {
        guard phase == .open, let tracker, let q = question else { return }
        var mine = [(card: Int, answer: Int)]()
        var changed = false
        for r in reads {
            if byCard[r.card] != nil {
                // An edge that means no option (B or D on true/false) is ignored, as if the card weren't seen.
                if let option = q.option(forCardAnswer: r.answer) { mine.append((r.card, option)) }
            } else if strangers.insert(r.card).inserted {
                changed = true
            }
        }
        if tracker.ingest(mine, at: t) || changed { publish() }
    }

    func answers() -> [UUID: LiveAnswer] {
        _ = revision // the tracker isn't observable; this makes views track changes to it
        var out = [UUID: LiveAnswer]()
        switch phase {
        case .ready:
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

    func open() {
        guard question != nil else { return }
        tracker = AnswerTracker(openedAt: Self.now(), mode: config.scanMode)
        lockedByTimer = false
        overrides = [:]
        strangers = []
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
            rosterIds: roster.map(\.id),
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

    /// The big button.
    func advance() {
        switch phase {
        case .ready: open()
        case .open: lock()
        case .results: if hasKey { go(.reveal) } else if config.game { go(.scoreboard) } else { next() }
        case .reveal: if config.game { go(.scoreboard) } else { next() }
        case .scoreboard: next()
        case .done: break
        }
    }

    var advanceLabel: String {
        let nextQ = isLast ? "Finish" : "Next question"
        switch phase {
        case .ready: return "Show first question"
        case .open: return "Lock answers"
        case .results: return hasKey ? "Reveal answer" : (config.game ? "Show scores" : nextQ)
        case .reveal: return config.game ? "Show scores" : nextQ
        case .scoreboard: return nextQ
        case .done: return ""
        }
    }

    private func go(_ p: Phase) {
        phase = p
        publish()
    }

    func next() {
        if isLast { finish(); return }
        index += 1
        open()
    }

    func finish() {
        timerTask?.cancel()
        if phase == .open { lock() }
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

    // MARK: Game scores

    /// Points per student, over the first `through` questions asked (all by default).
    func scores(through: Int? = nil) -> [UUID: Int] {
        var out = [UUID: Int]()
        for a in session.asked.prefix(through ?? session.asked.count) {
            guard let key = a.question.correct else { continue }
            let limit = Double(a.timerSec * 1000)
            for r in a.responses where r.answer == key {
                var pts = 1000
                if config.speedBonus && limit > 0 && !r.manual { pts = Int((1000 * (1 - 0.5 * min(Double(r.rtMs) / limit, 1))).rounded()) }
                out[r.enrollmentId, default: 0] += pts
            }
        }
        return out
    }

    func displayName(_ e: Enrollment) -> String {
        if let n = e.nickname?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        let parts = e.name.split(separator: " ")
        let first = parts.first.map(String.init) ?? e.name
        let clash = roster.contains { $0.id != e.id && $0.name.split(separator: " ").first.map(String.init) == first }
        if clash, parts.count > 1, let initial = parts.last?.first { return "\(first) \(initial)." }
        return first
    }

    /// The top `n`, with points won on the last question and places moved since the question before.
    func leaderboard(_ n: Int = 5) -> [LeaderRow] {
        let now = scores()
        let before = scores(through: max(0, session.asked.count - 1))
        func ranking(_ sc: [UUID: Int]) -> [UUID] {
            roster.filter { (sc[$0.id] ?? 0) > 0 }.sorted { (sc[$0.id] ?? 0, $1.name) > (sc[$1.id] ?? 0, $0.name) }.map(\.id)
        }
        let rankNow = ranking(now), rankBefore = ranking(before)
        return rankNow.prefix(n).enumerated().compactMap { i, id in
            guard let e = roster.first(where: { $0.id == id }) else { return nil }
            let was = rankBefore.firstIndex(of: id)
            return LeaderRow(name: displayName(e), score: now[id] ?? 0, gained: (now[id] ?? 0) - (before[id] ?? 0),
                             move: was.map { $0 - i } ?? 0, isNew: was == nil && session.asked.count > 1)
        }
    }

    // MARK: Projector

    func publish() {
        revision &+= 1
        var st = ProjectorState()
        st.title = config.title
        st.index = index
        st.total = total
        st.expected = roster.count
        st.answered = answers().count
        switch phase {
        case .ready: st.phase = .ready
        case .open: st.phase = .open
        case .results: st.phase = .results
        case .reveal: st.phase = .reveal
        case .scoreboard: st.phase = .scoreboard
        case .done: st.phase = .done
        }
        if phase != .ready && phase != .done, let q = question {
            st.question = q.text
            st.options = q.options
            st.letters = q.options.indices.map(q.letter)
        }
        st.game = config.game
        st.speedBonus = config.speedBonus
        st.timerSec = config.timerSec
        st.timeUp = lockedByTimer && phase == .results
        if phase == .open { st.endsAt = endsAt }
        if phase == .results || phase == .reveal { st.counts = counts() }
        if phase == .reveal { st.correct = question?.correct }
        if phase == .scoreboard || (phase == .done && config.game) { st.leaderboard = leaderboard() }
        if ProjectorFeed.shared.state != st { ProjectorFeed.shared.state = st }
        onPublish?()
    }

    func close() {
        timerTask?.cancel()
        ProjectorFeed.shared.state = ProjectorState()
    }
}
