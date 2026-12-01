import XCTest
@testable import DashCardsCore

final class LibraryTests: XCTestCase {
    func testCourseWithPastedRosterGetsCardsInOrder() throws {
        var lib = Library()
        let (course, cls) = lib.addCourse(name: "Latin II", firstClassName: "3rd Period", pastedNames: "Will Thomas\n\n  Ada Lovelace \nGrace Hopper")
        XCTAssertEqual(lib.roster(cls.id).map(\.name), ["Will Thomas", "Ada Lovelace", "Grace Hopper"])
        XCTAssertEqual(lib.roster(cls.id).map(\.card), [1, 2, 3])
        XCTAssertEqual(lib.displayName(cls), "3rd Period Latin II")
        let fourth = lib.addClass(to: course.id, name: "4th Period")
        XCTAssertEqual(lib.classes(in: course.id).count, 2)
        XCTAssertTrue(lib.roster(fourth.id).isEmpty)
    }

    func testSuggestsButDoesNotMergeLikelyMatches() throws {
        var lib = Library()
        let (_, latin) = lib.addCourse(name: "Latin II", firstClassName: "3rd Period", pastedNames: "Will Thomas\nMary Thompson")
        let (_, greek) = lib.addCourse(name: "Greek I", firstClassName: "4th Period", pastedNames: "William C. Thomas")
        let william = lib.roster(greek.id)[0]
        let matches = lib.likelyMatches(for: william.name, excluding: [william.studentId])
        XCTAssertEqual(matches.map(\.name), ["Will Thomas"])
        XCTAssertEqual(lib.students.count, 3, "nothing merged automatically")

        let will = lib.roster(latin.id)[0]
        let rec = try lib.mergeStudents(keep: will.studentId, remove: william.studentId)
        XCTAssertEqual(lib.students.count, 2)
        XCTAssertEqual(lib.enrollments(of: will.studentId).map(\.name).sorted(), ["Will Thomas", "William C. Thomas"])
        XCTAssertEqual(lib.roster(greek.id)[0].card, 1, "each class keeps its card")

        lib.undoMerge(rec.id)
        XCTAssertEqual(lib.students.count, 3)
        XCTAssertEqual(lib.roster(greek.id)[0].studentId, william.studentId)
    }

    func testCannotMergeTwoStudentsInTheSameClass() throws {
        var lib = Library()
        let (_, cls) = lib.addCourse(name: "Latin", firstClassName: "1st", pastedNames: "A Smith\nB Smith")
        let r = lib.roster(cls.id)
        XCTAssertThrowsError(try lib.mergeStudents(keep: r[0].studentId, remove: r[1].studentId))
    }

    func testAddExistingStudentToAnotherClassAndRoundTrip() throws {
        var lib = Library()
        let (course, a) = lib.addCourse(name: "Latin", firstClassName: "1st", pastedNames: "Ada")
        let b = lib.addClass(to: course.id, name: "2nd", pastedNames: "Bob\nCy")
        let ada = lib.roster(a.id)[0]
        let e = try lib.enroll(studentId: ada.studentId, in: b.id)
        XCTAssertEqual(e.card, 3)
        lib.unenroll(lib.roster(b.id)[0].id)
        XCTAssertEqual(lib.nextFreeCard(in: b.id), 1, "a removed student's card is free again")
        let decoded = try Library.decode(lib.encoded())
        XCTAssertEqual(decoded.enrollments.count, lib.enrollments.count)
    }

    func testQuestionTextRoundTrip() {
        let (qs, problems) = QuestionsText.parse("What is 7 x 8?\n54\n*56\n64\ntags: multiplication\n\nWhich is a mammal?\nShark\n*Dolphin\n\nBad\nOnly one")
        XCTAssertEqual(qs.count, 2)
        XCTAssertEqual(qs[0].correct, 1)
        XCTAssertEqual(qs[0].tags, ["multiplication"])
        XCTAssertEqual(problems.count, 1)
        XCTAssertEqual(QuestionsText.parse(QuestionsText.text(for: qs)).questions.map(\.text), qs.map(\.text))
    }

    func testTrackerStandAndSweepModes() {
        let stand = AnswerTracker(openedAt: 0, mode: .stand)
        for t in stride(from: 0.0, through: 400, by: 100) { stand.ingest([(5, 2)], at: t) }
        XCTAssertNil(stand.answers()[5], "not yet held for half a second")
        stand.ingest([(5, 2)], at: 500)
        XCTAssertEqual(stand.answers()[5]?.answer, 2)

        let sweep = AnswerTracker(openedAt: 0, mode: .sweep)
        sweep.ingest([(7, 1)], at: 100)
        sweep.ingest([(7, 1)], at: 140)
        XCTAssertNil(sweep.answers()[7])
        sweep.ingest([(7, 1)], at: 180)
        XCTAssertEqual(sweep.answers()[7]?.answer, 1, "three agreeing frames are enough while sweeping")
        sweep.ingest([(7, 3)], at: 220)
        XCTAssertEqual(sweep.answers()[7]?.answer, 1, "one stray frame doesn't change it")
    }

    func testCardPathIsBuilt() {
        let p = CardArt.codePath(card: 1)
        XCTAssertEqual(p.boundingBox.width, 7, accuracy: 0.1)
    }
}
