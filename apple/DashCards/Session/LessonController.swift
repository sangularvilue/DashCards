import Foundation
import Observation
import DashCardsCore

/// Presents a lesson: slides on the projector, and its questions run by one
/// SessionController exactly like a quiz (camera, lock, results, reveal, scores).
///
/// The lesson's questions (inline polls and questions, and every quiz block's
/// questions) are one question list for the session, so everything answered is
/// saved as one Session against the lesson and compares across classes. Slides
/// are steps between them: on a slide the session is "parked" and the lesson
/// owns the projector.
@MainActor @Observable
final class LessonController {
    let lesson: Lesson
    let plan: LessonPlan
    let session: SessionController
    let startedAt = Date()
    private(set) var position = 0
    /// Called when the step changes (the phone's button and caption follow).
    @ObservationIgnored var onChange: (() -> Void)?

    /// The session's settings for a lesson: its questions as one list, saved against the lesson.
    static func config(for lesson: Lesson, plan: LessonPlan, base: SessionController.Config) -> SessionController.Config {
        var c = base
        c.set = QuestionSet(id: lesson.id, courseId: lesson.courseId, name: lesson.name, questions: plan.questions)
        c.lessonId = lesson.id
        c.title = "\(base.title) · \(lesson.name)"
        c.questionLabels = plan.questions.indices.map { i in
            guard let s = plan.steps.first(where: { $0.kind == .question(index: i) }) else { return "Question" }
            if let name = s.quizName, let k = s.positionInQuiz, let n = s.quizCount { return "\(name) · question \(k) of \(n)" }
            return plan.questions[i].correct == nil ? "Opinion question" : "Question"
        }
        // Scores add up across the whole deck; the pacing is only when the scoreboard shows.
        c.scoreboardAfter = plan.scoreboardAfter(base.scoreboardPacing)
        return c
    }

    init(lesson: Lesson, plan: LessonPlan, session: SessionController) {
        self.lesson = lesson
        self.plan = plan
        self.session = session
        session.onNext = { [weak self] in
            guard let self else { return }
            self.go(self.position + 1)
        }
    }

    var steps: [LessonStep] { plan.steps }
    var step: LessonStep? { steps.indices.contains(position) ? steps[position] : nil }
    var nextStep: LessonStep? { steps.indices.contains(position + 1) ? steps[position + 1] : nil }
    var isOnSlide: Bool { if case .slide = step?.kind { true } else { false } }

    /// The question on this step, if it's a question.
    func questionIndex(_ s: LessonStep?) -> Int? { if case .question(let i)? = s?.kind { i } else { nil } }

    /// This step's question was asked already (the teacher came back to it).
    func asked(_ questionIndex: Int) -> AskedQuestion? {
        let id = plan.questions[questionIndex].id
        return session.session.asked.last { $0.question.id == id }
    }

    /// On a question that's live in the session (not looking back at one).
    var isAsking: Bool { questionIndex(step) != nil && !session.parked }

    // MARK: Moving

    /// Opens at the first step, or at `position` when resuming an earlier run with this class.
    func start(at position: Int = 0) { go(position) }

    /// This presentation continues an earlier run with this class ("Resumed · Start fresh…").
    var resumed: Bool { session.resumed }

    func go(_ i: Int) {
        guard !steps.isEmpty else { finish(); return }
        guard i < steps.count else { finish(reachedEnd: true); return }
        position = max(0, i)
        session.nextLabel = label(after: position)
        session.recordLessonPosition(position, stepId: step?.id)
        switch step?.kind {
        case .slide?:
            session.park()
            publishSlide()
        case .question(let qi)?:
            if let done = asked(qi) {
                session.park()
                publishReview(qi, done)
            } else {
                session.ask(qi)
            }
        case .leaderboard?:
            session.park()
            publishLeaderboard()
        case nil:
            break
        }
        onChange?()
    }

    /// The big button, →, Space, the clicker.
    func advance() {
        if session.phase == .attendance || isAsking { session.advance() } else { go(position + 1) }
    }

    /// ←, Page Up, the phone's other volume button.
    func back() {
        guard position > 0, session.phase != .attendance else { return }
        go(position - 1)
    }

    /// The end of the deck (`reachedEnd`), so presenting it again starts from the top; ending
    /// partway ("End presentation") keeps the place, and the next run with this class resumes there.
    func finish(reachedEnd: Bool = false) {
        if reachedEnd { session.recordLessonPosition(position, stepId: step?.id, finished: true) }
        session.finish()
    }

    var advanceLabel: String {
        session.phase == .attendance || isAsking ? session.advanceLabel : label(after: position)
    }

    /// What the button says to leave step `i`.
    func label(after i: Int) -> String {
        guard steps.indices.contains(i + 1) else { return "Finish presentation" }
        let next = steps[i + 1]
        switch next.kind {
        case .slide: return "Next slide"
        case .leaderboard: return "Show the leaderboard"
        case .question:
            if let name = next.quizName, next.positionInQuiz == 1 { return "Start \(name)" }
            if next.quizName != nil { return "Next question" }
            return "Ask the question"
        }
    }

    /// "Slide 3", "Poll", "Week 3 review 2/5": a short name for a step in lists.
    func shortName(_ s: LessonStep) -> String {
        switch s.kind {
        case .slide(let slide):
            let n = steps.prefix { $0.id != s.id }.filter { if case .slide = $0.kind { true } else { false } }.count + 1
            return slide.title.map { "\(n). \($0)" } ?? "Slide \(n)"
        case .leaderboard:
            return "Leaderboard"
        case .question(let qi):
            if let name = s.quizName, let k = s.positionInQuiz, let c = s.quizCount { return "\(name) \(k)/\(c)" }
            return plan.questions[qi].text
        }
    }

    /// Speaker notes to show now: the slide's, or on a question the notes of the slide before it.
    var notes: String? {
        for s in steps.prefix(position + 1).reversed() {
            if case .slide(let slide) = s.kind { return slide.notes }
        }
        return nil
    }

    func slideRef(_ s: LessonStep?) -> SlideRef? {
        if case .slide(let slide)? = s?.kind { return SlideRef(slide, lessonId: lesson.id) }
        return nil
    }

    // MARK: Projector

    private func publishSlide() {
        var st = ProjectorState()
        st.themeId = session.config.themeId
        st.phase = .slide
        st.title = session.config.title
        st.slide = slideRef(step)
        st.nextSlide = slideRef(nextStep)
        ProjectorFeed.shared.state = st
    }

    /// Back on a question asked earlier: its final counts (and the answer, if it has one). Nothing re-opens.
    private func publishReview(_ qi: Int, _ a: AskedQuestion) {
        let q = a.question
        var st = ProjectorState()
        st.themeId = session.config.themeId
        st.title = session.config.title
        st.phase = q.correct == nil ? .results : .reveal
        st.index = qi
        st.total = plan.questions.count
        st.label = session.config.questionLabels?[safe: qi]
        st.question = q.text
        st.image = q.image
        st.options = q.options
        st.letters = q.options.indices.map(q.letter)
        var c = Array(repeating: 0, count: q.options.count)
        for r in a.responses where c.indices.contains(r.answer) { c[r.answer] += 1 }
        st.counts = c
        st.correct = q.correct
        st.answered = a.responses.count
        st.expected = a.rosterIds.count
        st.game = session.config.game && q.countsTowardScores
        ProjectorFeed.shared.state = st
    }

    /// The final standings (game mode): the podium, as at the end of a quiz. Scores are over
    /// every scored question asked in the lesson so far.
    private func publishLeaderboard() {
        var st = ProjectorState()
        st.themeId = session.config.themeId
        st.title = session.config.title
        st.phase = .done
        st.game = true
        st.teamRule = session.session.teamGame?.rule
        st.leaderboard = session.leaderboard()
        st.moreTied = session.leaderboardOverflow(st.leaderboard)
        ProjectorFeed.shared.state = st
    }
}
