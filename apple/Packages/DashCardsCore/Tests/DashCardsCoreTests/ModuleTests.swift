import XCTest
@testable import DashCardsCore

final class ModuleTests: XCTestCase {
    func testRoundTripAndAddToCourse() throws {
        var lib = Library.sample()
        let course = lib.courses[0].id
        let sets = lib.questionSets(in: course)
        let m = DashModule.from(sets, id: "community/latin-review", title: "Latin review", summary: "Basics", subject: "Latin", level: "Year 2", author: "Test")
        let back = try DashModule.decode(m.encoded())
        XCTAssertEqual(back, m)
        XCTAssertEqual(back.questionCount, sets.reduce(0) { $0 + $1.questions.count })
        let parsed = back.parsedQuizzes()
        XCTAssertTrue(parsed.allSatisfy { $0.problems.isEmpty })
        XCTAssertEqual(parsed[0].questions.map(\.correct), sets[0].questions.map(\.correct))

        // Adding twice keeps both, with a new name.
        let before = lib.questionSets(in: course).count
        let first = lib.addModule(back, to: course)
        let second = lib.addModule(back, to: course)
        XCTAssertEqual(lib.questionSets(in: course).count, before + 2 * first.count)
        XCTAssertTrue(second[0].hasSuffix("(3)") || second[0].hasSuffix("(2)"))
        XCTAssertThrowsError(try DashModule.decode(Data(#"{"format":"x","version":1,"id":"a","title":"t","summary":"","subject":"","author":"","license":"","quizzes":[]}"#.utf8)))
    }
}
