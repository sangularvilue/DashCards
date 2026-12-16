import XCTest
@testable import DashCardsCore

final class QuizResumeTests: XCTestCase {
    private func question(_ t: String) -> Question { Question(text: t, options: ["a", "b"], correct: 0) }
    private func asked(_ q: Question) -> AskedQuestion {
        AskedQuestion(question: q, openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [], responses: [])
    }

    func testResumesAtTheFirstQuestionNotAskedPerClass() {
        var lib = Library.sample()
        let course = lib.courses[0].id, a = lib.classes(in: course)[0].id, b = lib.classes(in: course)[1].id
        var set = lib.addQuestionSet(to: course, name: "Midterm", questions: (1...4).map { question("\($0)") }, review: true)
        XCTAssertNil(lib.resumableRun(of: set, classId: a))

        var run = Session(classId: a, setId: set.id, setName: set.name, game: false, speedBonus: false)
        run.startedAt = Date(timeIntervalSinceNow: -100)
        lib.save(run)
        XCTAssertNil(lib.resumableRun(of: set, classId: a), "nothing asked")
        run.asked = [asked(set.questions[0]), asked(set.questions[1])]
        lib.save(run)
        XCTAssertEqual(lib.resumableRun(of: set, classId: a)?.next, 2)
        XCTAssertNil(lib.resumableRun(of: set, classId: b), "each class has its own place")

        // Edited between days: a question added at the start comes next, and none is asked twice.
        set.questions.insert(question("new"), at: 0)
        XCTAssertEqual(lib.resumableRun(of: set, classId: a)?.next, 0)
        set.questions.removeFirst()
        set.questions.swapAt(0, 3)
        XCTAssertEqual(lib.resumableRun(of: set, classId: a)?.next, 0)

        // Started over: the newer run is the one to resume; a finished one has nothing left.
        var again = Session(classId: a, setId: set.id, setName: set.name, game: false, speedBonus: false)
        again.asked = set.questions.map(asked)
        lib.save(again)
        XCTAssertNil(lib.resumableRun(of: set, classId: a))
        XCTAssertEqual(lib.sessions.filter { $0.setId == set.id }.count, 2, "earlier run kept")
    }

    func testReviewFlagSurvivesSavingAndOldFiles() throws {
        var lib = Library.sample()
        XCTAssertFalse(lib.questionSets[0].isReview)
        let course = lib.courses[0].id
        lib.addQuestionSet(to: course, name: "R", questions: [question("q")], review: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let back = try Library.decode(enc.encode(lib))
        XCTAssertEqual(back.questionSets.filter(\.isReview).map(\.name), ["R"])
        XCTAssertNil(try JSONDecoder().decode(SharedQuiz.self, from: Data(#"{"name":"Q","questions":[]}"#.utf8)).review)
        let (id, _, _) = lib.addSharedQuiz(SharedQuiz(name: "S", questions: [question("z")], review: true), to: course)
        XCTAssertTrue(lib.questionSets.first { $0.id == id }!.isReview)
    }

    func testStudentsAbsentOnDayOneJoinATeam() {
        let x = Team(name: "X"), y = Team(name: "Y"), ids = (0..<5).map { _ in UUID() }
        var g = TeamGame(rule: .average, teams: [x, y], teamOf: [ids[0]: x.id, ids[1]: x.id, ids[2]: y.id])
        let random = TeamGame(rule: .average, teams: [Team(name: "1"), Team(name: "2")], teamOf: [:])
        var r = g
        r.seat(Array(ids[2...3]), current: random)
        XCTAssertEqual(r.teamOf[ids[2]], y.id, "already seated")
        XCTAssertEqual(r.teamOf[ids[3]], y.id, "smallest team")
        // Houses: their own, even one not playing yet; nobody without one is placed.
        let z = Team(name: "Z")
        g.seat(Array(ids[3...4]), current: TeamGame(rule: .average, teams: [x, y, z], teamOf: [ids[3]: z.id]))
        XCTAssertEqual(g.teamOf[ids[3]], z.id)
        XCTAssertEqual(g.teams.map(\.name), ["X", "Y", "Z"])
        XCTAssertNil(g.teamOf[ids[4]])
    }
}
