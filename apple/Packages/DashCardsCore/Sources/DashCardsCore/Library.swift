// The teacher's data: courses, classes (periods of a course), students and
// their enrollments, question sets and session history. See docs/v1-spec.md.

import Foundation

public struct Course: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var createdAt = Date()
    /// How percents become grades on this course's tests (nil: the standard A–F with + and −). See GradingScale.
    public var gradingScale: GradingScale?
}

/// One period or section of a course, e.g. "3rd Period" of "Latin II".
public struct ClassGroup: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var courseId: UUID
    public var name: String
    public var createdAt = Date()
    /// Named teams for team games. Optional so classes saved before teams existed still load.
    var teamList: [Team]?
    /// The class's number in its course (printed as a code on paper tests). Given out by `Library.periodNumber(of:)`.
    public var period: Int?
    /// Where this class is in its course's plan (see CoursePlan). nil: at the start.
    public var progress: PlanProgress?

    public var teams: [Team] {
        get { teamList ?? [] }
        set { teamList = newValue.isEmpty ? nil : newValue }
    }
}

/// A team in a class. Students join one through `Enrollment.teamId`.
public struct Team: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// One real person, across all their classes.
public struct Student: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    /// The school house this student belongs to in every class, if the school uses houses.
    public var houseId: UUID?
    /// Large print or a dyslexia-friendly font on everything printed for this student.
    public var printStyle: StudentPrintStyle?
}

/// How a student's paper copies are printed (tests, results, mark sheets).
public struct StudentPrintStyle: Codable, Hashable, Sendable {
    public var largePrint = false
    public var dyslexicFont = false
    public init(largePrint: Bool = false, dyslexicFont: Bool = false) {
        self.largePrint = largePrint
        self.dyslexicFont = dyslexicFont
    }
    public static let standard = StudentPrintStyle()
    public var isStandard: Bool { self == .standard }
}

/// A student in a class, with the name as written for that class and their card.
public struct Enrollment: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var classId: UUID
    public var studentId: UUID
    public var name: String
    public var card: Int
    /// Shown on the projector scoreboard instead of the name, if set.
    public var nickname: String?
    /// Removed from the class; kept so history still has their name.
    public var archived = false
    /// The team this student plays for in team games, if any.
    public var teamId: UUID?
    /// Times the teacher has called on this student in this class ("Call on someone": a
    /// suggestion they kept rather than passing over with "Another"). nil = never.
    public var timesCalledOn: Int?
}

public struct Question: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var text: String
    /// 2 to 4 options, shown as A-D.
    public var options: [String]
    /// Index of the correct option, or nil for opinion questions.
    public var correct: Int?
    public var tags: [String] = []
    /// false: the question has a right answer, which is revealed, but it doesn't count toward
    /// game scores, quiz percentages or team scores (a check for understanding mid-lesson).
    /// nil (older data) = counts.
    public var graded: Bool?
    /// A picture shown with the question (a diagram, a map, a photo). nil (and older data): none.
    public var image: QuestionImage?

    public init(id: UUID = UUID(), text: String, options: [String], correct: Int?, tags: [String] = [], graded: Bool? = nil,
                image: QuestionImage? = nil) {
        self.id = id
        self.text = text
        self.options = options
        self.correct = correct
        self.tags = tags
        self.graded = graded
        self.image = image
    }

    /// Has a right answer and counts toward scores and percentages.
    public var countsTowardScores: Bool { correct != nil && graded != false }

    /// Has a right answer that doesn't count ("Counts toward scores" off).
    public var isUngradedCheck: Bool { correct != nil && graded == false }

    /// The card edge held up for each option (0 = A on top ... 3 = D).
    /// With two options (true/false) they're A and C, top and bottom, so the
    /// card stands the same way for both and neighbours can't tell which was chosen.
    public var cardAnswers: [Int] { options.count == 2 ? [0, 2] : Array(0..<min(4, options.count)) }

    /// The card letter for an option.
    public func letter(_ option: Int) -> String {
        let a = cardAnswers
        return a.indices.contains(option) ? ["A", "B", "C", "D"][a[option]] : "?"
    }

    /// The option a card held with this edge up means, or nil if it means none.
    public func option(forCardAnswer answer: Int) -> Int? { cardAnswers.firstIndex(of: answer) }
}

public struct QuestionSet: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var courseId: UUID
    public var name: String
    public var questions: [Question] = []
    public var createdAt = Date()
    public var updatedAt = Date()
    /// A review set: the same as a quiz everywhere, listed on its own (often 100+ questions over several days).
    public var review: Bool?

    public var isReview: Bool {
        get { review == true }
        set { review = newValue ? true : nil }
    }

    public init(id: UUID = UUID(), courseId: UUID, name: String, questions: [Question] = [], review: Bool = false) {
        self.review = review ? true : nil
        self.id = id
        self.courseId = courseId
        self.name = name
        self.questions = questions
    }
}

public struct StudentResponse: Codable, Hashable, Sendable {
    public var enrollmentId: UUID
    public var answer: Int
    public var rtMs: Int
    public var changes: Int
    /// Entered or changed by the teacher by hand.
    public var manual = false

    public init(enrollmentId: UUID, answer: Int, rtMs: Int, changes: Int, manual: Bool = false) {
        self.enrollmentId = enrollmentId
        self.answer = answer
        self.rtMs = rtMs
        self.changes = changes
        self.manual = manual
    }
}

public struct AskedQuestion: Codable, Hashable, Sendable {
    /// Snapshot, so history survives later edits to the set.
    public var question: Question
    public var openedAt: Date
    public var lockedAt: Date
    public var timerSec: Int
    /// Enrollments on the roster when the question was asked.
    public var rosterIds: [UUID]
    public var responses: [StudentResponse]

    public init(question: Question, openedAt: Date, lockedAt: Date, timerSec: Int, rosterIds: [UUID], responses: [StudentResponse]) {
        self.question = question
        self.openedAt = openedAt
        self.lockedAt = lockedAt
        self.timerSec = timerSec
        self.rosterIds = rosterIds
        self.responses = responses
    }
}

public struct Session: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var classId: UUID
    public var setId: UUID
    public var setName: String
    public var startedAt = Date()
    public var endedAt: Date?
    public var game: Bool
    public var speedBonus: Bool
    public var asked: [AskedQuestion] = []
    /// A team game: the rule, and the teams as they were when the session started.
    public var teamGame: TeamGame?
    /// The lesson presented, when this session came from one (`setId` is then the lesson's id).
    public var lessonId: UUID?
    /// Presentations: where the teacher was (an index into `LessonPlan.steps`), so presenting it to
    /// the same class again resumes there. Also `lessonStepId`, which survives edits to the deck.
    public var lessonPosition: Int?
    /// Presentations: the id of the step the teacher was on (`LessonStep.id`).
    public var lessonStepId: String?
    /// Presentations: the run reached the end (rather than being ended partway).
    public var lessonFinished: Bool?

    public init(classId: UUID, setId: UUID, setName: String, game: Bool, speedBonus: Bool, teamGame: TeamGame? = nil) {
        self.classId = classId
        self.setId = setId
        self.setName = setName
        self.game = game
        self.speedBonus = speedBonus
        self.teamGame = teamGame
    }
}

public struct MergeRecord: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var date = Date()
    public var kept: UUID
    /// The student that was folded into `kept`, so the merge can be undone.
    public var removed: Student
    public var movedEnrollments: [UUID]
}

public enum LibraryError: LocalizedError, Equatable {
    case sameClass(className: String)
    case cardsFull
    case unknown
    case emptyName
    case sameCourse

    public var errorDescription: String? {
        switch self {
        case .sameClass(let c): "Both students are in \(c). Remove one of them from that class first, then merge."
        case .cardsFull: "This class already uses all \(CodeFamily.standard.cardCount) cards."
        case .unknown: "Something went wrong."
        case .emptyName: "A name can't be empty."
        case .sameCourse: "That's already its course."
        }
    }
}

public struct Library: Codable, Sendable {
    public var version = 1
    public var courses: [Course] = []
    public var classes: [ClassGroup] = []
    public var students: [Student] = []
    public var enrollments: [Enrollment] = []
    public var questionSets: [QuestionSet] = []
    public var sessions: [Session] = []
    public var merges: [MergeRecord] = []
    /// School houses (or any teams that follow a student across classes). Optional so older files load.
    var houseList: [Team]?
    /// Attendance records. Optional so older files load.
    var attendanceList: [AttendanceRecord]?
    /// Paper tests and their scanned submissions. Optional so older files load.
    var testList: [PaperTest]?
    var submissionList: [TestSubmission]?
    /// Lessons (slides with questions woven in). Optional so older files load.
    var lessonList: [Lesson]?
    /// Course plans (units, sections and days). Optional so older files load.
    var planList: [CoursePlan]?
    /// The teacher's synced defaults (see TeachingSettings). Optional so older files load.
    var settingsRecord: TeachingSettings?
    /// When each record last changed, for syncing between devices (see LibrarySync.swift).
    /// Optional so libraries saved before syncing existed still load.
    var syncMeta: SyncMeta?

    public init() {}

    // MARK: Lookups

    public func course(_ id: UUID) -> Course? { courses.first { $0.id == id } }
    public func classGroup(_ id: UUID) -> ClassGroup? { classes.first { $0.id == id } }
    public func student(_ id: UUID) -> Student? { students.first { $0.id == id } }
    public func enrollment(_ id: UUID) -> Enrollment? { enrollments.first { $0.id == id } }

    public func classes(in courseId: UUID) -> [ClassGroup] {
        classes.filter { $0.courseId == courseId }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Active roster of a class, by card number.
    public func roster(_ classId: UUID) -> [Enrollment] {
        enrollments.filter { $0.classId == classId && !$0.archived }.sorted { $0.card < $1.card }
    }

    public func enrollments(of studentId: UUID) -> [Enrollment] {
        enrollments.filter { $0.studentId == studentId && !$0.archived }
    }

    public func questionSets(in courseId: UUID) -> [QuestionSet] {
        questionSets.filter { $0.courseId == courseId }.sorted { $0.createdAt < $1.createdAt }
    }

    /// "3rd Period Latin II"
    public func displayName(_ c: ClassGroup) -> String {
        guard let course = course(c.courseId) else { return c.name }
        return "\(c.name) \(course.name)"
    }

    // MARK: Courses and classes

    /// Creates a course with its first class, and enrolls any pasted names in it.
    @discardableResult
    public mutating func addCourse(name: String, firstClassName: String, pastedNames: String = "") -> (Course, ClassGroup) {
        var course = Course(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        course.gradingScale = settingsRecord?.gradingScale
        courses.append(course)
        let cls = addClass(to: course.id, name: firstClassName, pastedNames: pastedNames)
        return (course, cls)
    }

    @discardableResult
    public mutating func addClass(to courseId: UUID, name: String, pastedNames: String = "") -> ClassGroup {
        let cls = ClassGroup(courseId: courseId, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        classes.append(cls)
        _ = try? enroll(names: Self.parseNames(pastedNames), in: cls.id)
        return cls
    }

    public mutating func deleteCourse(_ id: UUID) {
        let classIds = Set(classes.filter { $0.courseId == id }.map(\.id))
        classes.removeAll { classIds.contains($0.id) }
        enrollments.removeAll { classIds.contains($0.classId) }
        sessions.removeAll { classIds.contains($0.classId) }
        attendance.removeAll { classIds.contains($0.classId) }
        let testIds = Set(tests.filter { $0.courseId == id }.map(\.id))
        submissions.removeAll { testIds.contains($0.testId) || classIds.contains($0.classId) }
        tests.removeAll { testIds.contains($0.id) }
        questionSets.removeAll { $0.courseId == id }
        lessons.removeAll { $0.courseId == id }
        plans.removeAll { $0.courseId == id }
        courses.removeAll { $0.id == id }
        removeOrphanStudents()
    }

    public mutating func deleteClass(_ id: UUID) {
        classes.removeAll { $0.id == id }
        enrollments.removeAll { $0.classId == id }
        sessions.removeAll { $0.classId == id }
        attendance.removeAll { $0.classId == id }
        submissions.removeAll { $0.classId == id }
        removeOrphanStudents()
    }

    private mutating func removeOrphanStudents() {
        let used = Set(enrollments.map(\.studentId))
        students.removeAll { !used.contains($0.id) }
    }

    // MARK: Enrolling

    /// One name per line; blank lines and surrounding spaces are ignored.
    public static func parseNames(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public func nextFreeCard(in classId: UUID, after used: Set<Int> = []) -> Int? {
        let taken = Set(roster(classId).map(\.card)).union(used)
        return (1...CodeFamily.standard.cardCount).first { !taken.contains($0) }
    }

    /// Adds new students (one per name) to a class with the next free cards.
    @discardableResult
    public mutating func enroll(names: [String], in classId: UUID) throws -> [Enrollment] {
        var added = [Enrollment]()
        for name in names {
            guard let card = nextFreeCard(in: classId) else { throw LibraryError.cardsFull }
            let s = Student(name: name)
            students.append(s)
            let e = Enrollment(classId: classId, studentId: s.id, name: name, card: card)
            enrollments.append(e)
            added.append(e)
        }
        return added
    }

    /// Adds an existing student to another class, keeping their one card where it's free there.
    /// If it's taken, they get a card that's free in all their classes (so only their card is reprinted).
    @discardableResult
    public mutating func enroll(studentId: UUID, in classId: UUID, name: String? = nil) throws -> Enrollment {
        if let existing = roster(classId).first(where: { $0.studentId == studentId }) { return existing }
        guard let s = student(studentId) else { throw LibraryError.unknown }
        let classes = Set(enrollments(of: studentId).map(\.classId)).union([classId])
        let card = freeCard(inAll: classes, for: studentId, preferring: card(ofStudent: studentId)) ?? nextFreeCard(in: classId)
        guard let card else { throw LibraryError.cardsFull }
        let e = Enrollment(classId: classId, studentId: studentId, name: name ?? s.name, card: card)
        enrollments.append(e)
        settleCard(of: studentId)
        return enrollments.first { $0.id == e.id } ?? e
    }

    public mutating func updateEnrollment(_ e: Enrollment) {
        guard let i = enrollments.firstIndex(where: { $0.id == e.id }) else { return }
        enrollments[i] = e
    }

    /// Removes a student from a class but keeps their past answers.
    public mutating func unenroll(_ enrollmentId: UUID) {
        guard let i = enrollments.firstIndex(where: { $0.id == enrollmentId }) else { return }
        enrollments[i].archived = true
    }

    // MARK: Finding and merging students

    private static let nicknames: [String: Set<String>] = [
        "william": ["will", "bill", "billy", "liam"], "robert": ["rob", "bob", "bobby", "robbie"],
        "elizabeth": ["liz", "beth", "eliza", "lizzie", "betsy"], "katherine": ["kate", "katie", "kat", "kathy"],
        "catherine": ["cate", "cathy", "kate"], "michael": ["mike", "mikey"], "james": ["jim", "jimmy", "jamie"],
        "john": ["jack", "johnny"], "margaret": ["maggie", "meg", "peggy"], "thomas": ["tom", "tommy"],
        "alexander": ["alex", "xander"], "alexandra": ["alex", "lexi"], "christopher": ["chris"],
        "nicholas": ["nick"], "benjamin": ["ben"], "daniel": ["dan", "danny"], "joseph": ["joe", "joey"],
        "matthew": ["matt"], "jonathan": ["jon"], "samuel": ["sam"], "samantha": ["sam"], "anthony": ["tony"],
        "edward": ["ed", "eddie", "ned"], "theodore": ["theo", "ted"], "abigail": ["abby"], "rebecca": ["becca", "becky"],
        "victoria": ["tori"], "isabella": ["bella", "izzy"], "josephine": ["josie"], "andrew": ["andy", "drew"],
    ]

    static func nameParts(_ name: String) -> (first: String, last: String) {
        let parts = name.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts.last! : "")
    }

    static func firstNamesMatch(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b || a.hasPrefix(b) || b.hasPrefix(a) { return true }
        return nicknames[a]?.contains(b) == true || nicknames[b]?.contains(a) == true
    }

    /// Existing students who are probably the same person as `name` (same last
    /// name, compatible first name). Never merges anything by itself.
    public func likelyMatches(for name: String, excluding: Set<UUID> = []) -> [Student] {
        let n = Self.nameParts(name)
        return students.filter { s in
            if excluding.contains(s.id) { return false }
            let names = [s.name] + enrollments(of: s.id).map(\.name)
            return names.contains { other in
                let o = Self.nameParts(other)
                return !n.last.isEmpty && o.last == n.last && Self.firstNamesMatch(n.first, o.first)
            }
        }
    }

    /// Folds `remove` into `keep`: all of `remove`'s classes move to `keep`. Each
    /// class keeps the name and card it had. Answers are untouched.
    @discardableResult
    public mutating func mergeStudents(keep: UUID, remove: UUID) throws -> MergeRecord {
        guard keep != remove, let removed = student(remove), student(keep) != nil else { throw LibraryError.unknown }
        let keepClasses = Set(enrollments.filter { $0.studentId == keep && !$0.archived }.map(\.classId))
        if let clash = enrollments.first(where: { $0.studentId == remove && !$0.archived && keepClasses.contains($0.classId) }) {
            let name = classGroup(clash.classId).map(displayName) ?? "the same class"
            throw LibraryError.sameClass(className: name)
        }
        var moved = [UUID]()
        for i in enrollments.indices where enrollments[i].studentId == remove {
            enrollments[i].studentId = keep
            moved.append(enrollments[i].id)
        }
        students.removeAll { $0.id == remove }
        settleCard(of: keep) // one person, one card
        let record = MergeRecord(kept: keep, removed: removed, movedEnrollments: moved)
        merges.append(record)
        return record
    }

    public mutating func undoMerge(_ recordId: UUID) {
        guard let i = merges.firstIndex(where: { $0.id == recordId }) else { return }
        let r = merges.remove(at: i)
        if student(r.removed.id) == nil { students.append(r.removed) }
        for j in enrollments.indices where r.movedEnrollments.contains(enrollments[j].id) {
            enrollments[j].studentId = r.removed.id
        }
    }

    // MARK: Questions and sessions

    @discardableResult
    public mutating func addQuestionSet(to courseId: UUID, name: String, questions: [Question] = [], review: Bool = false) -> QuestionSet {
        let s = QuestionSet(courseId: courseId, name: name, questions: questions, review: review)
        questionSets.append(s)
        return s
    }

    public mutating func save(_ set: QuestionSet) {
        var s = set
        s.updatedAt = Date()
        if let i = questionSets.firstIndex(where: { $0.id == s.id }) { questionSets[i] = s } else { questionSets.append(s) }
    }

    public mutating func deleteQuestionSet(_ id: UUID) { questionSets.removeAll { $0.id == id } }

    public mutating func save(_ session: Session) {
        if let i = sessions.firstIndex(where: { $0.id == session.id }) { sessions[i] = session } else { sessions.append(session) }
    }

    public mutating func deleteSession(_ id: UUID) { sessions.removeAll { $0.id == id } }

    // MARK: Files

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(self)
    }

    public static func decode(_ data: Data) throws -> Library {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Library.self, from: data)
    }
}

extension Library {
    /// A small example: two courses, a student in both (under different names), and some questions.
    public static func sample() -> Library {
        var lib = Library()
        let (latin, third) = lib.addCourse(name: "Latin II", firstClassName: "3rd Period",
                                           pastedNames: "Ada Lovelace\nAlan Turing\nGrace Hopper\nKatherine Johnson\nWill Thomas\nMary Jackson")
        _ = third
        lib.addClass(to: latin.id, name: "5th Period", pastedNames: "Claude Shannon\nEmmy Noether\nSrinivasa Ramanujan")
        let (greek, _) = lib.addCourse(name: "Greek I", firstClassName: "4th Period", pastedNames: "William C. Thomas\nHypatia Alexandria\nEuclid Megara")
        let latinQs = QuestionsText.parse("""
        What does "amo" mean?
        *I love
        I walk
        I see
        I am
        tags: vocabulary

        Which case is the direct object?
        Nominative
        Genitive
        *Accusative
        Ablative
        tags: grammar

        Which word is a verb?
        puella
        *portat
        bonus
        in
        tags: grammar
        """).questions
        lib.addQuestionSet(to: latin.id, name: "Week 3 review", questions: latinQs)
        lib.addQuestionSet(to: greek.id, name: "Alphabet", questions: QuestionsText.parse("""
        Which letter is gamma?
        α
        β
        *γ
        δ
        """).questions)
        return lib
    }
}
