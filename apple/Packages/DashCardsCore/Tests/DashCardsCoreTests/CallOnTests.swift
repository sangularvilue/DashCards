import XCTest
@testable import DashCardsCore

/// A seeded generator, so the tests don't depend on luck.
private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

final class CallOnTests: XCTestCase {
    private let ids = (0..<6).map { _ in UUID() }

    /// Answers: 0 0 1 1 1 2, key 0. Students 1 and 4 changed their answer.
    private var candidates: [CallOnCandidate] {
        zip(ids, [0, 0, 1, 1, 1, 2]).enumerated().map { i, p in CallOnCandidate(id: p.0, answer: p.1, changes: i == 1 || i == 4 ? 1 : 0) }
    }

    func testPoolsByIntent() {
        XCTAssertEqual(Set(CallOnPicker.pool(.right, from: candidates, key: 0).map(\.id)), [ids[0], ids[1]])
        XCTAssertEqual(Set(CallOnPicker.pool(.commonWrong, from: candidates, key: 0).map(\.id)), [ids[2], ids[3], ids[4]])
        XCTAssertEqual(Set(CallOnPicker.pool(.changed, from: candidates, key: 0).map(\.id)), [ids[1], ids[4]])
        XCTAssertEqual(CallOnPicker.pool(.anyone, from: candidates, key: nil).count, 6)
        // Without a right answer there's no right or wrong to choose by.
        XCTAssertTrue(CallOnPicker.pool(.right, from: candidates, key: nil).isEmpty)
        XCTAssertFalse(CallOnIntent.commonWrong.applies(hasKey: false))
        XCTAssertTrue(CallOnIntent.changed.applies(hasKey: false))
        // Tied wrong answers: either one's people.
        let tied = [CallOnCandidate(id: ids[0], answer: 1), CallOnCandidate(id: ids[1], answer: 2), CallOnCandidate(id: ids[2], answer: 0)]
        XCTAssertEqual(Set(CallOnPicker.pool(.commonWrong, from: tied, key: 0).map(\.id)), [ids[0], ids[1]])
    }

    func testEveryoneIsCalledOnceBeforeAnyoneTwice() {
        var picker = CallOnPicker()
        var rng = SeededRNG(state: 7)
        var seen = [UUID]()
        for _ in 0..<6 { seen.append(picker.pick(.anyone, from: candidates, key: 0, using: &rng)!.id) }
        XCTAssertEqual(Set(seen).count, 6, "six picks from six students: nobody twice")
        for _ in 0..<6 { seen.append(picker.pick(.anyone, from: candidates, key: 0, using: &rng)!.id) }
        XCTAssertEqual(Set(seen.suffix(6)).count, 6)
        XCTAssertTrue(picker.calls.values.allSatisfy { $0 == 2 })
    }

    func testFairnessCarriesAcrossIntents() {
        // Someone already called on for "got it right" waits behind the rest for "anyone".
        var picker = CallOnPicker()
        var rng = SeededRNG(state: 1)
        let first = picker.pick(.right, from: candidates, key: 0, using: &rng)!
        for _ in 0..<5 {
            XCTAssertNotEqual(picker.pick(.anyone, from: candidates, key: 0, using: &rng)!.id, first.id)
        }
    }

    func testAnotherSkipsAndUndoes() {
        var picker = CallOnPicker()
        var rng = SeededRNG(state: 3)
        let a = picker.pick(.right, from: candidates, key: 0, using: &rng)!
        // "Another": the first wasn't really called on.
        picker.undo(a.id)
        let b = picker.pick(.right, from: candidates, key: 0, skipping: [a.id], using: &rng)!
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertNil(picker.calls[a.id])
        // Everyone who fits has been suggested: start over rather than give nobody.
        picker.undo(b.id)
        XCTAssertNotNil(picker.pick(.right, from: candidates, key: 0, skipping: [a.id, b.id], using: &rng))
    }

    func testNobodyFits() {
        var picker = CallOnPicker()
        let allRight = [CallOnCandidate(id: ids[0], answer: 0), CallOnCandidate(id: ids[1], answer: 0)]
        XCTAssertNil(picker.pick(.commonWrong, from: allRight, key: 0))
        XCTAssertNil(picker.pick(.changed, from: allRight, key: 0))
        XCTAssertNil(picker.pick(.anyone, from: [], key: 0))
        XCTAssertTrue(picker.calls.isEmpty)
    }
}

final class UngradedQuestionTests: XCTestCase {
    func testOldQuestionsDecodeAsGraded() throws {
        let old = #"{"id":"\#(UUID().uuidString)","text":"Q","options":["a","b"],"correct":1,"tags":[]}"#
        let q = try JSONDecoder().decode(Question.self, from: Data(old.utf8))
        XCTAssertNil(q.graded)
        XCTAssertTrue(q.countsTowardScores)
        var u = q
        u.graded = false
        XCTAssertFalse(u.countsTowardScores)
        XCTAssertTrue(u.isUngradedCheck)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(u)), u)
        // An opinion question never counts, whatever the switch says.
        XCTAssertFalse(Question(text: "Q", options: ["a", "b"], correct: nil).countsTowardScores)
    }

    func testImportReadsGradedFalse() {
        let r = QuestionImport.parse(#"""
        [{"question": "Check", "answers": ["x", "y"], "correct": "y", "graded": false},
         {"question": "Counts", "answers": ["x", "y"], "correct": "x"},
         {"question": "Opinion", "answers": ["x", "y"], "graded": false}]
        """#)
        XCTAssertEqual(r.questions.map(\.graded), [false, nil, nil])
        XCTAssertEqual(r.questions[0].correct, 1)
    }

    func testUngradedDoesNotScore() {
        let a = UUID(), b = UUID()
        var check = Question(text: "Check", options: ["x", "y"], correct: 0)
        check.graded = false
        let graded = Question(text: "Counts", options: ["x", "y"], correct: 0)
        func asked(_ q: Question) -> AskedQuestion {
            AskedQuestion(question: q, openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [a, b],
                          responses: [StudentResponse(enrollmentId: a, answer: 0, rtMs: 100, changes: 0),
                                      StudentResponse(enrollmentId: b, answer: 1, rtMs: 100, changes: 0)])
        }
        XCTAssertEqual(GameScoring.studentScores([asked(check)], speedBonus: false), [:])
        XCTAssertEqual(GameScoring.studentScores([asked(check), asked(graded)], speedBonus: false), [a: 1000])
        let x = Team(name: "X"), y = Team(name: "Y")
        for rule in [TeamRule.total, .average, .rounds] {
            let game = TeamGame(rule: rule, teams: [x, y], teamOf: [a: x.id, b: y.id])
            XCTAssertEqual(GameScoring.teamScores([asked(check)], game: game, speedBonus: false), [x.id: 0, y.id: 0])
        }
    }

    func testUngradedLeavesStudentPercentagesAlone() {
        var lib = Library()
        let (course, cls) = lib.addCourse(name: "Logic", firstClassName: "1st", pastedNames: "Ada\nWill")
        let roster = lib.roster(cls.id)
        var check = Question(text: "Check", options: ["x", "y"], correct: 0, tags: ["warm-up"])
        check.graded = false
        let graded = Question(text: "Counts", options: ["x", "y"], correct: 0, tags: ["proofs"])
        var s = Session(classId: cls.id, setId: UUID(), setName: "Lesson", game: false, speedBonus: false)
        for q in [check, graded] {
            s.asked.append(AskedQuestion(question: q, openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: roster.map(\.id),
                                         responses: [StudentResponse(enrollmentId: roster[0].id, answer: 1, rtMs: 100, changes: 0),
                                                     StudentResponse(enrollmentId: roster[1].id, answer: 0, rtMs: 100, changes: 0)]))
        }
        _ = course
        lib.save(s)
        let st = Stats.forClass(cls.id, in: lib)
        let ada = st.students.first { $0.enrollment.id == roster[0].id }!
        XCTAssertEqual(ada.keyed, 1)
        XCTAssertEqual(ada.correct, 0)
        XCTAssertEqual(ada.answered, 2)
        XCTAssertEqual(st.topics.map(\.tag), ["proofs"])
        // The question itself still shows how the class did.
        let q = st.questions.first { $0.question.text == "Check" }!
        XCTAssertEqual(q.correct, 1)
        XCTAssertEqual(q.n, 2)
    }
}
