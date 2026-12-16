// Lessons: a slide deck with DashCards questions woven in. The teacher
// imports slides (PDF, PowerPoint, Keynote, Google Slides), then inserts a
// quiz, poll questions or keyed questions between them, and presents the
// whole thing from DashCards: slides on the projector, questions read from
// the cards exactly like a quiz session.
//
// The lesson record (order, questions, notes) syncs like everything else.
// Slide pictures are files on the device that imported them (see
// `LessonSlide.file`); they can be sent to another device on request.

import Foundation

/// One slide of a lesson. Its picture is a page of a PDF kept beside the
/// lesson (vector, drawn at the projector's own resolution), or an image file.
public struct LessonSlide: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID()
    /// The file holding the picture, relative to the lesson's slide folder ("deck-<id>.pdf" or "<slide id>.png"). Nil: no picture yet.
    public var file: String?
    /// Page of `file` (0-based) when it's a PDF.
    public var page: Int?
    /// From the deck's title placeholder or the page's first line, for lists.
    public var title: String?
    /// Speaker notes, from the PowerPoint file or typed by the teacher.
    public var notes: String?
    /// The slide's text (shown on the projector when there's no picture, and searchable).
    public var text: String?
    /// Width ÷ height of the picture, when known.
    public var aspect: Double?

    public init(id: UUID = UUID(), file: String? = nil, page: Int? = nil, title: String? = nil, notes: String? = nil, text: String? = nil, aspect: Double? = nil) {
        self.id = id
        self.file = file
        self.page = page
        self.title = title
        self.notes = notes
        self.text = text
        self.aspect = aspect
    }

    public var hasPicture: Bool { file != nil }
}

public enum LessonItem: Codable, Hashable, Sendable, Identifiable {
    case slide(LessonSlide)
    /// A question asked on its own: a poll (no right answer) or one with an answer.
    case question(Question)
    /// A course quiz, asked question by question as a block.
    case quiz(id: UUID, setId: UUID)

    public var id: UUID {
        switch self {
        case .slide(let s): s.id
        case .question(let q): q.id
        case .quiz(let id, _): id
        }
    }

    public var slide: LessonSlide? { if case .slide(let s) = self { s } else { nil } }
    public var question: Question? { if case .question(let q) = self { q } else { nil } }
}

public struct Lesson: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var courseId: UUID
    public var name: String
    public var items: [LessonItem] = []
    public var createdAt = Date()
    public var updatedAt = Date()
    /// The projector's look while presenting it (`ProjectorThemeSpec.id`); nil = the teacher's default.
    public var themeId: String?

    public init(id: UUID = UUID(), courseId: UUID, name: String, items: [LessonItem] = []) {
        self.id = id
        self.courseId = courseId
        self.name = name
        self.items = items
    }

    public var slideCount: Int { items.filter { $0.slide != nil }.count }

    /// Slides whose pictures are files on this device: each file path (relative to the slide folder) once.
    public var slideFiles: Set<String> { Set(items.compactMap { $0.slide?.file }) }
}

// MARK: Presenting

/// One step of a lesson as it's presented: a slide, or one question.
public struct LessonStep: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case slide(LessonSlide)
        /// The `index`th question of the lesson (into `LessonPlan.questions`).
        case question(index: Int)
        /// Game mode: the final standings, added at the end when the lesson doesn't end with a quiz.
        case leaderboard
    }
    public var id: String
    public var itemId: UUID
    public var kind: Kind
    /// For a question from a quiz block: the quiz's name, and where it is in the block (1-based) of how many.
    public var quizName: String?
    public var positionInQuiz: Int?
    public var quizCount: Int?
}

/// A lesson flattened into the steps it's presented in, with all its questions in order.
public struct LessonPlan: Equatable, Sendable {
    public var steps: [LessonStep] = []
    public var questions: [Question] = []

    public init(lesson: Lesson, library: Library) {
        for item in lesson.items {
            switch item {
            case .slide(let s):
                steps.append(LessonStep(id: s.id.uuidString, itemId: s.id, kind: .slide(s)))
            case .question(let q):
                steps.append(LessonStep(id: q.id.uuidString, itemId: q.id, kind: .question(index: questions.count)))
                questions.append(q)
            case .quiz(let id, let setId):
                guard let set = library.questionSets.first(where: { $0.id == setId }) else { continue }
                for (k, q) in set.questions.enumerated() {
                    steps.append(LessonStep(id: "\(id.uuidString)-\(k)", itemId: id, kind: .question(index: questions.count),
                                            quizName: set.name, positionInQuiz: k + 1, quizCount: set.questions.count))
                    questions.append(q)
                }
            }
        }
    }

    /// The step that asks question `index`.
    public func step(forQuestion index: Int) -> Int? {
        steps.firstIndex { $0.kind == .question(index: index) }
    }

    // MARK: Game mode

    /// Some question can change game scores (quick checks and opinion questions can't).
    public var hasScoredQuestions: Bool { questions.contains { $0.countsTowardScores } }

    /// The lesson ends with a quiz block that holds its last scored question, so the quiz's own
    /// end (the podium when the lesson finishes) is the end of the game.
    public var endsWithQuiz: Bool {
        guard let last = steps.last(where: { $0.kind != .leaderboard }), last.quizName != nil,
              let lastScored = questions.lastIndex(where: { $0.countsTowardScores }),
              let s = step(forQuestion: lastScored) else { return false }
        return steps[s].itemId == last.itemId
    }

    /// Game mode needs a "Leaderboard" step at the end: there are scores, and the lesson
    /// doesn't end with a quiz (it ends with slides, or its last scored question is earlier).
    public var needsFinalLeaderboard: Bool { hasScoredQuestions && !endsWithQuiz }

    /// Adds the final "Leaderboard" step if game mode needs one (see `needsFinalLeaderboard`).
    public mutating func addFinalLeaderboardIfNeeded() {
        guard needsFinalLeaderboard, steps.last?.kind != .leaderboard else { return }
        steps.append(LessonStep(id: "leaderboard", itemId: UUID(), kind: .leaderboard))
    }

    /// The questions after which a game shows the scoreboard (indices into `questions`).
    /// Scores add up across the whole lesson either way; this is only when they're shown.
    public func scoreboardAfter(_ pacing: ScoreboardPacing) -> Set<Int> {
        switch pacing {
        case .eachQuestion:
            return Set(questions.indices.filter { questions[$0].countsTowardScores })
        case .endOfQuiz:
            // The last question of each quiz block that has a scored question (even if that last one is a quick check).
            var out = Set<Int>()
            let blocks = Dictionary(grouping: steps.filter { $0.quizName != nil }, by: \.itemId)
            for (_, block) in blocks {
                let qs = block.compactMap { s -> Int? in if case .question(let i) = s.kind { i } else { nil } }
                guard qs.contains(where: { questions[$0].countsTowardScores }), let last = qs.max() else { continue }
                out.insert(last)
            }
            return out
        case .end:
            return []
        }
    }
}

/// When a lesson in game mode shows the scoreboard.
public enum ScoreboardPacing: String, CaseIterable, Sendable, Codable {
    /// After every question that scores.
    case eachQuestion
    /// After the last question of each quiz block (the default).
    case endOfQuiz
    /// Only at the end of the lesson.
    case end

    public var title: String {
        switch self {
        case .eachQuestion: "After each question"
        case .endOfQuiz: "At the end of each quiz"
        case .end: "Only at the end"
        }
    }
}

// MARK: Library

extension Library {
    public var lessons: [Lesson] {
        get { lessonList ?? [] }
        set { lessonList = newValue.isEmpty ? nil : newValue }
    }

    public func lessons(in courseId: UUID) -> [Lesson] {
        lessons.filter { $0.courseId == courseId }.sorted { $0.createdAt < $1.createdAt }
    }

    public func lesson(_ id: UUID) -> Lesson? { lessons.first { $0.id == id } }

    @discardableResult
    public mutating func addLesson(to courseId: UUID, name: String, items: [LessonItem] = []) -> Lesson {
        let l = Lesson(courseId: courseId, name: name.trimmingCharacters(in: .whitespacesAndNewlines), items: items)
        lessons.append(l)
        return l
    }

    public mutating func save(_ lesson: Lesson) {
        var l = lesson
        l.updatedAt = Date()
        if let i = lessons.firstIndex(where: { $0.id == l.id }) { lessons[i] = l } else { lessons.append(l) }
    }

    public mutating func deleteLesson(_ id: UUID) { lessons.removeAll { $0.id == id } }

    /// Sessions in which this lesson was presented.
    public func sessions(ofLesson id: UUID) -> [Session] { sessions.filter { $0.lessonId == id } }

    /// The runs of this lesson with one class, oldest first.
    public func runs(ofLesson id: UUID, classId: UUID) -> [Session] {
        sessions.filter { $0.lessonId == id && $0.classId == classId }.sorted { $0.lastActiveAt < $1.lastActiveAt }
    }

    /// The run to resume when this lesson is presented to this class again: the latest one.
    public func lastRun(ofLesson id: UUID, classId: UUID) -> Session? { runs(ofLesson: id, classId: classId).last }

    /// "Start fresh": removes every earlier run of this lesson with this class from history, so
    /// its answers don't count twice. Returns how many went. (Deletions sync like any other.)
    @discardableResult
    public mutating func deleteRuns(ofLesson id: UUID, classId: UUID) -> Int {
        let before = sessions.count
        sessions.removeAll { $0.lessonId == id && $0.classId == classId }
        return before - sessions.count
    }
}

extension Session {
    /// When the class last saw this session: when it was last ended, or when it started.
    public var lastActiveAt: Date { max(endedAt ?? startedAt, startedAt) }
}

// MARK: Resuming

/// Where an earlier run of a presentation got to with a class, for "Resume" / "Start fresh".
public struct LessonResume: Equatable, Sendable {
    /// The step to open at.
    public var position: Int
    /// The step the teacher was on (where the run stopped).
    public var stoppedAt: Int
    public var stepCount: Int
    /// Questions of the presentation that were answered in that run.
    public var answered: Int
    public var questionCount: Int
    /// The run reached the end, so resuming goes back to the start (answers already given still show).
    public var finished: Bool
    public var lastActive: Date
    /// "Slide 12 of 40", "Question 3 of 6", "The leaderboard".
    public var whereLabel: String

    /// "Slide 12 of 40 · 3 of 6 questions answered" (the caller adds the date).
    public var summary: String {
        var parts = [finished ? "Finished" : whereLabel]
        if questionCount > 0 { parts.append("\(answered) of \(questionCount) question\(questionCount == 1 ? "" : "s") answered") }
        return parts.joined(separator: " · ")
    }
}

extension LessonPlan {
    /// The questions of this plan that were asked (and answered) in a session.
    public func answeredCount(in session: Session) -> Int {
        let asked = Set(session.asked.map(\.question.id))
        return questions.filter { asked.contains($0.id) }.count
    }

    /// Where the session stopped: the step it saved (by id, so edits to the deck don't move it;
    /// by number if that step is gone), or for a run saved before positions were kept, the
    /// last question it asked.
    public func stoppedPosition(of session: Session) -> Int {
        guard !steps.isEmpty else { return 0 }
        if let id = session.lessonStepId, let i = steps.firstIndex(where: { $0.id == id }) { return i }
        if let p = session.lessonPosition { return min(max(0, p), steps.count - 1) }
        let asked = Set(session.asked.map(\.question.id))
        if let last = questions.indices.last(where: { asked.contains(questions[$0].id) }), let s = step(forQuestion: last) { return s }
        return 0
    }

    /// Where a resumed run opens: where it stopped, or the start if it had reached the end.
    public func resumePosition(of session: Session) -> Int {
        session.lessonFinished == true ? 0 : stoppedPosition(of: session)
    }

    /// "Slide 12 of 40", "Question 3 of 6", "The leaderboard": where step `i` is, in the teacher's words.
    public func whereLabel(_ i: Int) -> String {
        guard steps.indices.contains(i) else { return "The start" }
        switch steps[i].kind {
        case .slide:
            let isSlide: (LessonStep) -> Bool = { if case .slide = $0.kind { true } else { false } }
            return "Slide \(steps.prefix(i + 1).filter(isSlide).count) of \(steps.filter(isSlide).count)"
        case .question(let qi):
            return "Question \(qi + 1) of \(questions.count)"
        case .leaderboard:
            return "The leaderboard"
        }
    }

    /// What resuming this session would do.
    public func resume(_ session: Session) -> LessonResume {
        let stopped = stoppedPosition(of: session)
        return LessonResume(position: resumePosition(of: session), stoppedAt: stopped, stepCount: steps.count,
                            answered: answeredCount(in: session), questionCount: questions.count,
                            finished: session.lessonFinished == true, lastActive: session.lastActiveAt,
                            whereLabel: whereLabel(stopped))
    }
}

extension Lesson {
    /// Inserts items after the item with this id (or at the end).
    public mutating func insert(_ new: [LessonItem], after itemId: UUID?) {
        if let itemId, let i = items.firstIndex(where: { $0.id == itemId }) {
            items.insert(contentsOf: new, at: i + 1)
        } else {
            items += new
        }
    }

    public mutating func replace(_ item: LessonItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item }
    }

    public mutating func remove(_ itemId: UUID) { items.removeAll { $0.id == itemId } }

    /// Gives the slides pictures from a PDF's pages, by order: the nth slide gets page n.
    /// Questions in between are skipped. Extra pages become new slides at the end; slides past the
    /// last page keep what they had. Returns how many slides got a picture.
    @discardableResult
    public mutating func attachPages(file: String, pageCount: Int, aspect: Double?, titles: [String?] = []) -> Int {
        var page = 0
        for i in items.indices {
            guard page < pageCount, case .slide(var s) = items[i] else { continue }
            s.file = file
            s.page = page
            s.aspect = aspect ?? s.aspect
            if s.title == nil, page < titles.count { s.title = titles[page] }
            items[i] = .slide(s)
            page += 1
        }
        while page < pageCount {
            items.append(.slide(LessonSlide(file: file, page: page, title: page < titles.count ? titles[page] : nil, aspect: aspect)))
            page += 1
        }
        return pageCount
    }
}

// MARK: Breaking up a quiz block

extension Question {
    /// A copy of a course quiz's question to put in a presentation on its own: everything kept
    /// (answer, counts toward scores or not, picture, tags) but with a fresh id, so the course quiz
    /// itself is unchanged. Used by "Break into questions" and Insert ▸ Question from a quiz.
    public var lessonCopy: Question {
        var c = self
        c.id = UUID()
        return c
    }
}

extension Lesson {
    /// Replaces a quiz block with its own questions, in place, so each can be moved on its own.
    /// The questions are copies with fresh ids (the course quiz itself is unchanged).
    /// Returns the new questions' ids.
    @discardableResult
    public mutating func breakUpQuiz(_ blockId: UUID, questions: [Question]) -> [UUID] {
        guard let i = items.firstIndex(where: { $0.id == blockId }) else { return [] }
        let copies = questions.map(\.lessonCopy)
        items.replaceSubrange(i...i, with: copies.map(LessonItem.question))
        return copies.map(\.id)
    }

    /// Moves an item to just after a slide, after any questions already placed after that slide
    /// (so questions placed one by one after the same slide keep the order they were placed in).
    public mutating func move(_ id: UUID, afterSlide slideId: UUID) {
        guard let from = items.firstIndex(where: { $0.id == id }), id != slideId else { return }
        let item = items.remove(at: from)
        guard let s = items.firstIndex(where: { $0.id == slideId }) else { items.insert(item, at: from); return }
        var at = s + 1
        while at < items.count, items[at].slide == nil { at += 1 }
        items.insert(item, at: at)
    }

    /// Moves an item one place earlier or later.
    public mutating func nudge(_ id: UUID, by step: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(0, from + step), items.count - 1)
        guard to != from else { return }
        items.swapAt(from, to)
    }
}
