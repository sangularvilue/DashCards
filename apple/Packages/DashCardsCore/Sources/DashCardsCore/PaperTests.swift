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

    public init(id: UUID = UUID(), kind: TestItemKind, prompt: String, options: [String] = [], correct: Int? = nil,
                acceptedAnswers: [String] = [], modelAnswer: String? = nil, points: Double = 1, answerLines: Int = 0,
                rubric: [RubricCriterion] = [], topics: [String] = []) {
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

    public init(id: UUID = UUID(), courseId: UUID, name: String, instructions: String = "", items: [TestItem] = []) {
        self.id = id
        self.courseId = courseId
        self.name = name
        self.instructions = instructions
        self.items = items
    }

    public var totalPoints: Double { items.reduce(0) { $0 + $1.points } }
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

    public init(choice: Int? = nil, needsReview: Bool = false, image: String? = nil, points: Double? = nil) {
        self.choice = choice
        self.needsReview = needsReview
        self.image = image
        self.points = points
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
            if let img = images[item.id] { r.image = img }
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
