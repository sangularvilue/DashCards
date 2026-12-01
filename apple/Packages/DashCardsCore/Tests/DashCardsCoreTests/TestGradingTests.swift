import XCTest
@testable import DashCardsCore

final class TestGradingTests: XCTestCase {
    func testAnonymousOrderIsStableAndShuffled() {
        let ids = (0..<24).map { _ in UUID() }
        let seed = AnonymousOrder.seed(test: UUID(), class: UUID())
        let a = AnonymousOrder.order(ids, seed: seed) { $0 }
        XCTAssertEqual(Set(a), Set(ids))
        // Same seed, any input order: same result.
        XCTAssertEqual(AnonymousOrder.order(ids.reversed(), seed: seed) { $0 }, a)
        XCTAssertNotEqual(a, ids, "24 students should not come out in roster order")
        // A different test shuffles differently.
        XCTAssertNotEqual(AnonymousOrder.order(ids, seed: UUID()) { $0 }, a)
        // A new student slots in without moving the others relative to each other.
        let more = AnonymousOrder.order(ids + [UUID()], seed: seed) { $0 }
        XCTAssertEqual(more.filter { ids.contains($0) }, a)
        // Fixed bytes, fixed rank (no per-launch hashing).
        let fixed = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        XCTAssertEqual(AnonymousOrder.rank(fixed, seed: fixed), AnonymousOrder.rank(fixed, seed: fixed))
        XCTAssertEqual(AnonymousOrder.seed(test: fixed, class: fixed), UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
    }

    func testRubricLevels() {
        let named = RubricCriterion(name: "Argument", maxPoints: 4, levels: ["Missing", " Partial", "", "Complete "])
        XCTAssertEqual(named.levelNames, ["Missing", "Partial", "Complete"])
        XCTAssertEqual(named.levelPoints, [0, 2, 4])
        XCTAssertEqual(named.levelLabel(1), "Partial")
        XCTAssertEqual(named.level(for: 2), 1)
        XCTAssertNil(named.level(for: 3))
        let plain = RubricCriterion(name: "Clarity", maxPoints: 2.5)
        XCTAssertEqual(plain.levelPoints, [0, 1, 2, 2.5])
        XCTAssertEqual(plain.levelLabel(3), "2.5")
        XCTAssertEqual(RubricCriterion(name: "x", maxPoints: 3, levels: ["a", "b", "c", "d"]).levelPoints, [0, 1, 2, 3])
        XCTAssertEqual(RubricCriterion(name: "x", maxPoints: 2, levels: ["Done"]).levelPoints, [2])
    }

    func testScoringRubricAndBubbles() {
        let a = RubricCriterion(name: "A", maxPoints: 4), b = RubricCriterion(name: "B", maxPoints: 2)
        let essay = TestItem(kind: .essay, prompt: "Why?", rubric: [a, b])
        var r = ItemResponse()
        r.score(a.id, 3, on: essay)
        XCTAssertNil(r.points, "not graded until every criterion has a score")
        XCTAssertEqual(r.rubricSoFar, 3)
        r.score(b.id, 1.5, on: essay)
        XCTAssertEqual(r.points, 4.5)
        r.scoreAll(full: true, on: essay)
        XCTAssertEqual(r.points, 6)
        r.scoreAll(full: false, on: essay)
        XCTAssertEqual(r.points, 0)
        XCTAssertEqual(r.rubricPoints[a.id], 0)

        let mc = TestItem(kind: .multipleChoice, prompt: "?", options: ["a", "b", "c"], correct: 2, points: 2)
        var m = ItemResponse(choice: 1, needsReview: true, points: 0)
        m.choose(2, on: mc)
        XCTAssertEqual(m.points, 2)
        XCTAssertFalse(m.needsReview)
        m.choose(nil, on: mc)
        XCTAssertEqual(m.points, 0)
    }

    func testResultsAndCSV() {
        let q1 = TestItem(kind: .shortAnswer, prompt: "a", points: 2)
        let q2 = TestItem(kind: .trueFalse, prompt: "b", correct: 0)
        let test = PaperTest(courseId: UUID(), name: "T", items: [q1, q2])
        var s1 = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
        s1.responses[q1.id] = ItemResponse(points: 1.5)
        s1.responses[q2.id] = ItemResponse(choice: 0, points: 1)
        var s2 = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
        s2.responses[q1.id] = ItemResponse(image: "x.jpg")
        s2.responses[q2.id] = ItemResponse(choice: 1, needsReview: true, points: 0)
        s2.responses[q1.id]?.flagged = true

        XCTAssertEqual(TestResults.gradedCount(q1, in: [s1, s2]), 1)
        XCTAssertEqual(TestResults.average(q2, in: [s1, s2]), 0.5)
        XCTAssertEqual(TestResults.classAverage(test, in: [s1, s2]), 1.25)
        XCTAssertEqual(TestResults.flagCount(s2), 2)
        XCTAssertEqual(TestResults.leftToGrade(test, s2), 1)
        XCTAssertEqual(TestResults.leftToGrade(test, nil), 2)

        let csv = TestResults.csv(test, rows: [ResultRow(name: "Lovelace, Ada", card: 3, submission: s1),
                                               ResultRow(name: "=cmd", card: 4, submission: nil)])
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "Student,Card,Q1 (2),Q2 (1),Total (3),Percent,Fully graded")
        XCTAssertEqual(lines[1], "\"Lovelace, Ada\",3,1.5,1,2.5,83.3,yes")
        XCTAssertEqual(lines[2], "\"'=cmd\",4,,,,,no")
        XCTAssertEqual(formatPoints(2), "2")
        XCTAssertEqual(formatPoints(2.5), "2.5")
        XCTAssertEqual(formatPoints(0.25), "0.25")
    }

    func testAnswerMatchSuggestions() {
        XCTAssertEqual(AnswerMatch.normalize(" Cross-Division. "), "crossdivision")
        XCTAssertEqual(AnswerMatch.normalize("Évora"), "evora")
        let accepted = ["cross-division", "cross division"]
        XCTAssertTrue(AnswerMatch.matches(["Cross division"], accepted: accepted))
        XCTAssertTrue(AnswerMatch.matches(["crossdivison"], accepted: accepted))   // one letter off, long answer
        XCTAssertFalse(AnswerMatch.matches(["multiplication"], accepted: accepted))
        XCTAssertFalse(AnswerMatch.matches(["cat"], accepted: ["car"]))            // short answers must be exact
        XCTAssertTrue(AnswerMatch.matches(["noise", "Car"], accepted: ["car"]))
        XCTAssertFalse(AnswerMatch.matches([""], accepted: ["car"]))
        XCTAssertFalse(AnswerMatch.matches(["car"], accepted: []))
        XCTAssertEqual(AnswerMatch.distance("kitten", "sitting"), 3)
    }
}
