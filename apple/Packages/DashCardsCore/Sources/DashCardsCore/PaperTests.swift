// Paper tests: printed one per student (their name and identifying codes on
// every page), answered with a pen, scanned with a camera, and graded on the
// Mac. Bubbles (multiple choice, true/false) are read automatically; written
// answers (fill in the blank, short answer, essay) are cut out of the scan and
// graded by the teacher, anonymously if they like.
//
// This file is the shared model: the test, its items, and what scanning and
// grading record. TestLayout.swift places items on the page (the PDF and the
// scanner both use it); the app draws, scans and grades.

import Foundation

// MARK: The test

public enum TestItemKind: String, Codable, CaseIterable, Sendable {
    case multipleChoice, trueFalse, fillInBlank, shortAnswer, essay

    public var name: String {
        switch self {
        case .multipleChoice: "Multiple choice"
        case .trueFalse: "True or false"
        case .fillInBlank: "Fill in the blank"
        case .shortAnswer: "Short answer"
        case .essay: "Essay"
        }
    }

    /// Read from bubbles by the scanner; everything else is handwriting the teacher grades.
    public var isBubbled: Bool { self == .multipleChoice || self == .trueFalse }
}

/// One line of an essay rubric, e.g. "Argument: 0–4 points".
public struct RubricCriterion: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// What full marks look like, shown while grading.
    public var description: String
    public var maxPoints: Double
    /// Optional named levels from lowest to highest ("Missing", "Partial", "Complete"); evenly spread over 0…maxPoints.
    public var levels: [String]

    public init(id: UUID = UUID(), name: String, description: String = "", maxPoints: Double, levels: [String] = []) {
        self.id = id
        self.name = name
        self.description = description
        self.maxPoints = maxPoints
        self.levels = levels
    }
}

public struct TestItem: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: TestItemKind
    /// The question. For fill in the blank, "___" marks where the blank goes.
    public var prompt: String
    /// Choices for multiple choice (2–4); ["True", "False"] for true/false.
    public var options: [String]
    /// Index of the right option (multiple choice, true/false).
    public var correct: Int?
    /// Answers to accept for fill in the blank and short answer, shown to the teacher while grading.
    public var acceptedAnswers: [String]
    /// A model answer or key points for short answer and essay, shown while grading.
    public var modelAnswer: String?
    public var points: Double
    /// Lines of writing space on the paper (short answer, essay).
    public var answerLines: Int
    /// Essay rubric. When set, the item's points are the sum of its criteria.
    public var rubric: [RubricCriterion]
    public var topics: [String]
    /// A picture printed under the question, before the answers (nil, and older data: none).
    public var image: QuestionImage?

    public init(id: UUID = UUID(), kind: TestItemKind, prompt: String, options: [String] = [], correct: Int? = nil,
                acceptedAnswers: [String] = [], modelAnswer: String? = nil, points: Double = 1, answerLines: Int = 0,
                rubric: [RubricCriterion] = [], topics: [String] = [], image: QuestionImage? = nil) {
        self.image = image
        self.id = id
        self.kind = kind
        self.prompt = prompt
        self.options = kind == .trueFalse && options.isEmpty ? ["True", "False"] : options
        self.correct = correct
        self.acceptedAnswers = acceptedAnswers
        self.modelAnswer = modelAnswer
        self.points = rubric.isEmpty ? points : rubric.reduce(0) { $0 + $1.maxPoints }
        self.answerLines = answerLines > 0 ? answerLines : (kind == .essay ? 14 : kind == .shortAnswer ? 4 : kind == .fillInBlank ? 1 : 0)
        self.rubric = rubric
        self.topics = topics
    }
}

public struct PaperTest: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var courseId: UUID
    public var name: String
    /// Printed under the title (e.g. "Answer every question. Show your reasoning.").
    public var instructions: String
    public var items: [TestItem]
    public var createdAt = Date()
    /// The test's number in its course (printed as a code on every page). Given out by `Library.testNumber(of:)`.
    public var number: Int?
    /// Numbers this test was printed with before (it took over a duplicate's copies when two courses were combined).
    /// Old copies carrying one of these still scan, unless another test in the course now has that number.
    public var formerNumbers: [Int]?
    /// How the class copies were last printed; the scanner lays pages out the same way.
    public var printSettings: TestPrintSettings?
    /// Curves applied with the Curv-o-matic, by class (see TestCurve in GradeCurve.swift).
    public var curves: [UUID: TestCurve]?

    public init(id: UUID = UUID(), courseId: UUID, name: String, instructions: String = "", items: [TestItem] = []) {
        self.id = id
        self.courseId = courseId
        self.name = name
        self.instructions = instructions
        self.items = items
    }

    public var totalPoints: Double { items.reduce(0) { $0 + $1.points } }
}

// MARK: Printing

/// The teacher's choices for printing a stack of tests.
public struct TestPrintSettings: Codable, Hashable, Sendable {
    public enum Density: String, Codable, CaseIterable, Sendable {
        case compact, standard, roomy
        public var name: String {
            switch self {
            case .compact: "Compact"
            case .standard: "Standard"
            case .roomy: "Roomy"
            }
        }
    }
    /// Spacing between questions and lines.
    public var density: Density = .standard
    /// Multiplies the writing lines for short answers and essays (0.5…2).
    public var writingSpace: Double = 1
    /// Start each kind of question (a section) on a new page.
    public var sectionPerPage = false
    /// Pad each copy to an even number of pages, so double-sided copies never share a sheet.
    public var doubleSided = false
    /// Per-student print styles as they were when last printed (student id → style).
    /// The scanner uses these, so changing a student's style later doesn't break copies already handed out.
    public var printedStyles: [UUID: StudentPrintStyle] = [:]

    public init(density: Density = .standard, writingSpace: Double = 1, sectionPerPage: Bool = false, doubleSided: Bool = false) {
        self.density = density
        self.writingSpace = writingSpace
        self.sectionPerPage = sectionPerPage
        self.doubleSided = doubleSided
    }

    public static let standard = TestPrintSettings()
}

extension Library {
    /// A test's number in its course, given out once (the next free number) and kept even if other tests are deleted.
    public mutating func testNumber(of testId: UUID) -> Int? {
        guard let i = tests.firstIndex(where: { $0.id == testId }) else { return nil }
        if let n = tests[i].number { return n }
        let course = tests.filter { $0.courseId == tests[i].courseId }
        let used = Set(course.compactMap(\.number) + course.flatMap { $0.formerNumbers ?? [] })
        let n = (1...).first { !used.contains($0) }!
        tests[i].number = n
        return n
    }

    /// A class's period number in its course, given out once in name order (1st, 2nd…) and kept after that.
    public mutating func periodNumber(of classId: UUID) -> Int? {
        guard let c = classes.first(where: { $0.id == classId }) else { return nil }
        if let p = c.period { return p }
        for other in classes(in: c.courseId) where other.period == nil {
            let used = Set(classes.filter { $0.courseId == c.courseId }.compactMap(\.period))
            let n = (1...).first { !used.contains($0) }!
            if let i = classes.firstIndex(where: { $0.id == other.id }) { classes[i].period = n }
        }
        return classes.first { $0.id == classId }?.period
    }

    /// Gives every test and class in a course its number, if it doesn't have one yet. Scanning calls this,
    /// so pages printed before the numbers were given out (they assume 1, 2, … in order) still read.
    public mutating func numberTestsAndClasses(in courseId: UUID) {
        for t in tests(in: courseId) { _ = testNumber(of: t.id) }
        if let c = classes(in: courseId).first { _ = periodNumber(of: c.id) }
    }

    /// The test with this number in a course, and the class with this period.
    /// Falls back to a test that used to have the number (see `PaperTest.formerNumbers`).
    public func test(number: Int, in courseId: UUID) -> PaperTest? {
        tests.first { $0.courseId == courseId && $0.number == number }
            ?? tests.first { $0.courseId == courseId && ($0.formerNumbers ?? []).contains(number) }
    }
    public func classGroup(period: Int, in courseId: UUID) -> ClassGroup? { classes.first { $0.courseId == courseId && $0.period == period } }

    /// A student's print style (standard if none set).
    public func printStyle(ofStudent id: UUID) -> StudentPrintStyle { students.first { $0.id == id }?.printStyle ?? .standard }

    public mutating func setPrintStyle(_ style: StudentPrintStyle, forStudent id: UUID) {
        guard let i = students.firstIndex(where: { $0.id == id }) else { return }
        students[i].printStyle = style.isStandard ? nil : style
    }
}

// MARK: Scanning and grading

/// What one student did on one item, from the scan and the teacher's grading.
public struct ItemResponse: Codable, Hashable, Sendable {
    /// Bubbled items: the option the scanner read (nil = left blank).
    public var choice: Int?
    /// Bubbled items: more than one bubble filled, or a faint mark. Needs the teacher's eye.
    public var needsReview = false
    /// Written items: the cut-out image of the answer, relative to the scan folder (see TestScanStore in the app).
    public var image: String?
    /// Points awarded. Bubbled items are scored automatically; written ones when graded.
    public var points: Double?
    /// Essay rubric scores by criterion.
    public var rubricPoints: [UUID: Double] = [:]
    /// Feedback for the student, printed on their results sheet.
    public var comment: String?
    /// Marked for a second look.
    public var flagged = false
    /// The written answer as text: read from the handwriting, then corrected by the teacher if it misread.
    public var transcript: String?
    /// The teacher's marks on the transcript, like comments in a shared document.
    public var notes: [AnswerNote]?
    /// Given full marks because the handwriting clearly read as an accepted answer (never set for a wrong mark).
    /// Cleared when the teacher changes the score or the page is scanned again.
    public var autoGraded: Bool?

    public init(choice: Int? = nil, needsReview: Bool = false, image: String? = nil, points: Double? = nil) {
        self.choice = choice
        self.needsReview = needsReview
        self.image = image
        self.points = points
    }
}

/// A mark on part of a written answer's transcript: a comment on it, or a correction of it.
/// Ranges are in UTF-16 offsets into `ItemResponse.transcript` (what NSRange and text views use).
public struct AnswerNote: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A remark about the selected words.
        case comment
        /// The selected words should read `text` instead (an empty `text` means "delete this").
        case correction
    }
    public var id = UUID()
    public var kind: Kind
    public var location: Int
    public var length: Int
    public var text: String

    public init(id: UUID = UUID(), kind: Kind, location: Int, length: Int, text: String) {
        self.id = id
        self.kind = kind
        self.location = location
        self.length = length
        self.text = text
    }

    /// The marked words in a transcript (empty if the range no longer fits it).
    public func quote(in transcript: String) -> String {
        let u = transcript.utf16
        guard location >= 0, length >= 0, location + length <= u.count,
              let a = u.index(u.startIndex, offsetBy: location, limitedBy: u.endIndex),
              let b = u.index(a, offsetBy: length, limitedBy: u.endIndex) else { return "" }
        return String(transcript[a..<b])
    }
}

extension AnswerNote {
    /// Notes moved to follow an edit of the transcript from `old` to `new`. The edit is taken as one
    /// changed stretch (between the common start and end): notes before it stay, notes after it
    /// shift, notes touching it stretch or shrink with it, and a note left with no words is dropped
    /// (an insertion, which never had words, keeps its place).
    public static func adjusted(_ notes: [AnswerNote], from old: String, to new: String) -> [AnswerNote] {
        let a = Array(old.utf16), b = Array(new.utf16)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let oldEnd = a.count - suffix, newEnd = b.count - suffix, delta = b.count - a.count
        return notes.compactMap { n in
            var n = n
            let start = max(0, min(n.location, a.count)), end = max(start, min(n.location + n.length, a.count))
            var s: Int, e: Int
            if end <= prefix {
                (s, e) = (start, end)                                   // before the edit
            } else if start >= oldEnd {
                (s, e) = (start + delta, end + delta)                   // after it
            } else {                                                    // overlapping it: stretch or shrink
                s = start < prefix ? start : min(start, newEnd)
                e = end > oldEnd ? end + delta : min(end, newEnd)
            }
            s = max(0, min(s, b.count)); e = max(s, min(e, b.count))
            // A note left with no words is dropped, but an insertion (a correction with no words) moves with its place.
            guard e > s || n.length == 0 else { return nil }
            n.location = s
            n.length = e - s
            return n
        }
    }
}

/// One student's test: scanned pages and grades.
public struct TestSubmission: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var testId: UUID
    public var classId: UUID
    public var enrollmentId: UUID
    /// Page numbers scanned so far (1-based).
    public var pagesScanned: Set<Int> = []
    public var responses: [UUID: ItemResponse] = [:]
    public var scannedAt = Date()

    public init(id: UUID = UUID(), testId: UUID, classId: UUID, enrollmentId: UUID) {
        self.id = id
        self.testId = testId
        self.classId = classId
        self.enrollmentId = enrollmentId
    }

    /// Points so far, and whether every item has been graded.
    public func score(on test: PaperTest) -> (points: Double, graded: Bool) {
        var total = 0.0, graded = true
        for item in test.items {
            if let p = responses[item.id]?.points { total += p } else { graded = false }
        }
        return (total, graded)
    }
}

extension Library {
    public var tests: [PaperTest] {
        get { testList ?? [] }
        set { testList = newValue.isEmpty ? nil : newValue }
    }

    public var submissions: [TestSubmission] {
        get { submissionList ?? [] }
        set { submissionList = newValue.isEmpty ? nil : newValue }
    }

    public func tests(in courseId: UUID) -> [PaperTest] { tests.filter { $0.courseId == courseId }.sorted { $0.createdAt < $1.createdAt } }
    public func test(_ id: UUID) -> PaperTest? { tests.first { $0.id == id } }

    public mutating func save(_ test: PaperTest) {
        if let i = tests.firstIndex(where: { $0.id == test.id }) { tests[i] = test } else { tests.append(test) }
    }

    public mutating func deleteTest(_ id: UUID) {
        tests.removeAll { $0.id == id }
        submissions.removeAll { $0.testId == id }
    }

    public func submissions(for testId: UUID, in classId: UUID? = nil) -> [TestSubmission] {
        submissions.filter { $0.testId == testId && (classId == nil || $0.classId == classId) }
    }

    public func submission(test testId: UUID, enrollment enrollmentId: UUID) -> TestSubmission? {
        submissions.first { $0.testId == testId && $0.enrollmentId == enrollmentId }
    }

    public mutating func save(_ s: TestSubmission) {
        if let i = submissions.firstIndex(where: { $0.id == s.id }) { submissions[i] = s } else { submissions.append(s) }
    }

    /// Record a scanned page: bubbles become choices (scored against the key), written answers become images.
    /// Earlier grades for an item are kept unless the scan changes what was read.
    @discardableResult
    public mutating func recordScan(test: PaperTest, enrollmentId: UUID, classId: UUID, page: Int,
                                    choices: [UUID: (choice: Int?, needsReview: Bool)], images: [UUID: String]) -> TestSubmission {
        var s = submission(test: test.id, enrollment: enrollmentId) ?? TestSubmission(testId: test.id, classId: classId, enrollmentId: enrollmentId)
        s.pagesScanned.insert(page)
        s.scannedAt = Date()
        for item in test.items {
            var r = s.responses[item.id] ?? ItemResponse()
            if let c = choices[item.id] {
                if r.choice != c.choice || r.points == nil {
                    r.choice = c.choice
                    r.needsReview = c.needsReview
                    r.points = c.choice != nil && c.choice == item.correct ? item.points : 0
                }
            }
            if let img = images[item.id] {
                r.image = img
                // A new scan of a written answer: an automatic mark, the text read from the handwriting
                // and the notes on that text were all about the old picture.
                if r.autoGraded == true { r.points = nil; r.autoGraded = nil }
                r.transcript = nil
                r.notes = nil
            }
            if choices[item.id] != nil || images[item.id] != nil { s.responses[item.id] = r }
        }
        save(s)
        return s
    }
}

// MARK: In modules

/// A test inside a module (same item fields; no course or ids until it's added).
public struct ModuleTest: Codable, Hashable, Sendable {
    public var name: String
    public var instructions: String?
    public var items: [TestItem]

    public init(name: String, instructions: String? = nil, items: [TestItem]) {
        self.name = name
        self.instructions = instructions
        self.items = items
    }
}
