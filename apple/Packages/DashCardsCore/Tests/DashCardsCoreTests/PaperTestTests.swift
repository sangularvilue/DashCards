import XCTest
@testable import DashCardsCore

final class PaperTestTests: XCTestCase {
    func testScanScoresBubblesAndKeepsGrades() throws {
        var lib = Library.sample()
        let course = lib.courses[0].id, cls = lib.classes[0].id
        let e = lib.roster(cls)[0]
        let mc = TestItem(kind: .multipleChoice, prompt: "2+2?", options: ["3", "4", "5"], correct: 1, points: 2)
        let tf = TestItem(kind: .trueFalse, prompt: "Sky is blue.", correct: 0)
        let essay = TestItem(kind: .essay, prompt: "Explain.", rubric: [RubricCriterion(name: "Argument", maxPoints: 4), RubricCriterion(name: "Clarity", maxPoints: 2)])
        XCTAssertEqual(essay.points, 6)
        XCTAssertEqual(tf.options, ["True", "False"])
        let test = PaperTest(courseId: course, name: "Unit test", items: [mc, tf, essay])
        lib.save(test)
        XCTAssertEqual(test.totalPoints, 9)

        lib.recordScan(test: test, enrollmentId: e.id, classId: cls, page: 1,
                       choices: [mc.id: (1, false), tf.id: (1, false)], images: [essay.id: "a/essay.jpg"])
        var s = lib.submission(test: test.id, enrollment: e.id)!
        XCTAssertEqual(s.responses[mc.id]?.points, 2)
        XCTAssertEqual(s.responses[tf.id]?.points, 0)
        XCTAssertEqual(s.score(on: test).graded, false)

        // The teacher grades the essay; rescanning the same page keeps it.
        s.responses[essay.id]?.points = 5
        lib.save(s)
        lib.recordScan(test: test, enrollmentId: e.id, classId: cls, page: 1, choices: [mc.id: (1, false)], images: [:])
        XCTAssertEqual(lib.submission(test: test.id, enrollment: e.id)?.score(on: test).points, 7)
        XCTAssertEqual(lib.submission(test: test.id, enrollment: e.id)?.score(on: test).graded, true)

        // Survives saving, syncs, and comes in through a module.
        lib.stampChanges(from: Library(), at: 9)
        var other = Library()
        other.merge(lib.changes(for: other.manifest()))
        XCTAssertEqual(other.tests.first?.items.count, 3)
        XCTAssertEqual(other.submissions.count, 1)
        let m = DashModule(id: "community/t", title: "T", summary: "s", subject: "x", level: nil, author: "a", license: "l", quizzes: [],
                           tests: [ModuleTest(name: "Chapter test", items: test.items)])
        let back = try DashModule.decode(m.encoded())
        XCTAssertEqual(lib.addModule(back, to: course), ["Chapter test"])
        XCTAssertEqual(lib.tests(in: course).count, 2)
    }
}
