import XCTest
@testable import DashCardsCore

final class CardTests: XCTestCase {
    private func noClashes(_ lib: Library, file: StaticString = #filePath, line: UInt = #line) {
        for c in lib.classes {
            let cards = lib.roster(c.id).map(\.card)
            XCTAssertEqual(cards.count, Set(cards).count, "clash in \(c.name)", file: file, line: line)
        }
    }

    func testJoiningAnotherClassKeepsTheCardOrMovesOnlyThatStudent() throws {
        var lib = Library()
        let (_, a) = lib.addCourse(name: "Latin", firstClassName: "A", pastedNames: "Ann\nBen\nCal")
        let (_, b) = lib.addCourse(name: "Greek", firstClassName: "B", pastedNames: "Dee\nEve")
        let cal = lib.roster(a.id).first { $0.name == "Cal" }!  // card 3, free in B
        try lib.enroll(studentId: cal.studentId, in: b.id)
        XCTAssertEqual(lib.enrollments(of: cal.studentId).map(\.card), [3, 3])
        let ben = lib.roster(a.id).first { $0.name == "Ben" }!  // card 2, taken by Eve in B
        try lib.enroll(studentId: ben.studentId, in: b.id)
        let benCards = Set(lib.enrollments(of: ben.studentId).map(\.card))
        XCTAssertEqual(benCards.count, 1)
        XCTAssertEqual(lib.roster(b.id).first { $0.name == "Eve" }?.card, 2) // Eve didn't move
        noClashes(lib)
    }

    func testMergingGivesOneCard() throws {
        var lib = Library.sample()
        let thomases = lib.students.filter { $0.name.contains("Thomas") }
        _ = try lib.mergeStudents(keep: thomases[0].id, remove: thomases[1].id)
        XCTAssertTrue(lib.hasOneCard(thomases[0].id))
        noClashes(lib)
    }

    func testUnifyAndFixClashes() {
        var lib = Library()
        // Five periods of 30 with 10 students also in a second course: classic school shape.
        var names = [String]()
        for p in 0..<5 {
            let roster = (0..<30).map { "S\(p)-\($0)" }
            names += roster
            _ = lib.addCourse(name: "Course \(p)", firstClassName: "P\(p)", pastedNames: roster.joined(separator: "\n"))
        }
        for k in 0..<10 {
            let s = lib.students[k * 7]
            let target = lib.classes[(k % 4) + 1]
            if !lib.roster(target.id).contains(where: { $0.studentId == s.id }) {
                // Put it on a different card on purpose, as if added before cards were unified.
                lib.enrollments.append(Enrollment(classId: target.id, studentId: s.id, name: s.name, card: 40 + k))
            }
        }
        let (_, couldNot) = lib.unifyCards()
        XCTAssertTrue(couldNot.isEmpty)
        for s in lib.students { XCTAssertTrue(lib.hasOneCard(s.id), s.name) }
        noClashes(lib)

        // Two devices both gave card 7 to different students in one class: one moves.
        let c = lib.classes[0].id
        let two = lib.roster(c).prefix(2)
        let i = lib.enrollments.firstIndex { $0.id == two.last!.id }!
        lib.enrollments[i].card = two.first!.card
        let changes = lib.fixCardClashes()
        XCTAssertEqual(changes.count, 1)
        noClashes(lib)
    }

    func testSetCardRefusesClash() {
        var lib = Library.sample()
        let cls = lib.classes[0].id
        let r = lib.roster(cls)
        XCTAssertFalse(lib.setCard(r[1].card, forStudent: r[0].studentId).isEmpty)
        XCTAssertTrue(lib.setCard(60, forStudent: r[0].studentId).isEmpty)
        XCTAssertEqual(lib.card(ofStudent: r[0].studentId), 60)
    }
}
