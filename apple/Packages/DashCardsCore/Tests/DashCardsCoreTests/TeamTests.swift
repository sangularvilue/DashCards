import XCTest
@testable import DashCardsCore

final class TeamTests: XCTestCase {
    private func question(_ key: Int?) -> Question { Question(text: "Q", options: ["a", "b", "c", "d"], correct: key) }

    func testShuffleIsEvenAndKeepsNames() throws {
        var lib = Library.sample()
        let cls = lib.classes[0].id
        lib.shuffleTeams(in: cls, count: 2)
        lib.renameTeam(lib.teams(in: cls)[0].id, in: cls, to: "Owls")
        lib.shuffleTeams(in: cls, count: 3)
        let teams = lib.teams(in: cls)
        XCTAssertEqual(teams.map(\.name), ["Owls", "Team 2", "Team 3"])
        let sizes = teams.map { lib.members(of: $0.id, in: cls).count }
        XCTAssertEqual(sizes.reduce(0, +), lib.roster(cls).count)
        XCTAssertLessThanOrEqual(sizes.max()! - sizes.min()!, 1)
        XCTAssertNotNil(lib.teamGame(for: cls, rule: .average))
        lib.clearTeams(in: cls)
        XCTAssertNil(lib.teamGame(for: cls, rule: .average))
        // Old files without teams still load, and teams survive saving.
        lib.shuffleTeams(in: cls, count: 2)
        XCTAssertEqual(try Library.decode(lib.encoded()).teams(in: cls).count, 2)
    }

    func testRules() {
        // Team X: a, b (both right). Team Y: c, d, e (one right).
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let x = Team(name: "X"), y = Team(name: "Y")
        let teamOf = [a: x.id, b: x.id, c: y.id, d: y.id, e: y.id]
        let asked = [AskedQuestion(question: question(0), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [a, b, c, d, e],
                                   responses: [StudentResponse(enrollmentId: a, answer: 0, rtMs: 1000, changes: 0),
                                               StudentResponse(enrollmentId: b, answer: 0, rtMs: 1000, changes: 0),
                                               StudentResponse(enrollmentId: c, answer: 0, rtMs: 1000, changes: 0),
                                               StudentResponse(enrollmentId: d, answer: 1, rtMs: 1000, changes: 0)]),
                     // An opinion question scores nothing.
                     AskedQuestion(question: question(nil), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [a, c],
                                   responses: [StudentResponse(enrollmentId: a, answer: 2, rtMs: 1000, changes: 0)])]
        func score(_ rule: TeamRule) -> [UUID: Int] {
            GameScoring.teamScores(asked, game: TeamGame(rule: rule, teams: [x, y], teamOf: teamOf), speedBonus: false)
        }
        XCTAssertEqual(score(.total), [x.id: 2000, y.id: 1000])
        XCTAssertEqual(score(.average), [x.id: 1000, y.id: 333])  // e didn't answer: counts as 0
        XCTAssertEqual(score(.rounds), [x.id: 1, y.id: 0])
        XCTAssertEqual(GameScoring.studentScores(asked, speedBonus: false), [a: 1000, b: 1000, c: 1000])
    }

    func testRoundsTieAndSpeedBonus() {
        let a = UUID(), b = UUID()
        let x = Team(name: "X"), y = Team(name: "Y")
        let game = TeamGame(rule: .rounds, teams: [x, y], teamOf: [a: x.id, b: y.id])
        let q = AskedQuestion(question: question(1), openedAt: Date(), lockedAt: Date(), timerSec: 10, rosterIds: [a, b],
                              responses: [StudentResponse(enrollmentId: a, answer: 1, rtMs: 0, changes: 0),
                                          StudentResponse(enrollmentId: b, answer: 1, rtMs: 10_000, changes: 0)])
        XCTAssertEqual(GameScoring.teamScores([q], game: game, speedBonus: true), [x.id: 1, y.id: 1])
        XCTAssertEqual(GameScoring.studentScores([q], speedBonus: true), [a: 1000, b: 500])
    }

    func testAbsentStudentsDontCostTheirTeam() {
        // X: a, b, and absent "gone". Y: c, d. Everyone here answers right on Q1; on Q2 b skips.
        let a = UUID(), b = UUID(), gone = UUID(), c = UUID(), d = UUID(), late = UUID()
        let x = Team(name: "X"), y = Team(name: "Y")
        let teamOf = [a: x.id, b: x.id, gone: x.id, c: y.id, d: y.id, late: y.id]
        func right(_ ids: UUID...) -> [StudentResponse] { ids.map { StudentResponse(enrollmentId: $0, answer: 0, rtMs: 1000, changes: 0) } }
        let roster = [a, b, gone, c, d, late]
        let asked = [AskedQuestion(question: question(0), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: roster, responses: right(a, b, c, d)),
                     AskedQuestion(question: question(0), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: roster, responses: right(a, c, d, late))]
        func score(_ rule: TeamRule, only: Bool) -> [UUID: Int] {
            GameScoring.teamScores(asked, game: TeamGame(rule: rule, teams: [x, y], teamOf: teamOf, onlyAnswering: only), speedBonus: false)
        }
        // Everyone counts: the absent student drags X down on both questions, "late" drags Y on Q1.
        XCTAssertEqual(score(.average, only: false), [x.id: 667 + 333, y.id: 667 + 1000])
        // Only students who've answered: "gone" never counts; b still counts on Q2 after skipping it;
        // "late" counts from Q2, when they first answer.
        XCTAssertEqual(score(.average, only: true), [x.id: 1000 + 500, y.id: 1000 + 1000])
        XCTAssertEqual(score(.rounds, only: true), [x.id: 1, y.id: 2])
        XCTAssertEqual(score(.total, only: true), score(.total, only: false), "absent students never cost a total")
        // Saved games from before the setting score as they did.
        XCTAssertNil(TeamGame(rule: .average, teams: [], teamOf: [:]).onlyAnswering)
    }

    func testTeamsFromWhoIsHere() throws {
        var lib = Library.sample()
        let cls = lib.classes[0].id
        let roster = lib.roster(cls)
        let here = Set(roster.prefix(4).map(\.id))
        let g = try XCTUnwrap(lib.teamGame(for: cls, rule: .average, source: .random, randomCount: 2, among: here))
        XCTAssertEqual(Set(g.teamOf.keys), here)
        lib.shuffleTeams(in: cls, count: 3)
        // A saved team with nobody here sits out.
        let firstTeam = lib.teams(in: cls)[0].id
        let without = Set(lib.roster(cls).filter { $0.teamId != firstTeam }.map(\.id))
        let saved = try XCTUnwrap(lib.teamGame(for: cls, rule: .average, source: .classTeams, among: without))
        XCTAssertFalse(saved.teams.contains { $0.id == firstTeam })
    }

    func testAttendanceToday() {
        var lib = Library()
        let cls = UUID()
        let yesterday = Date().addingTimeInterval(-86_400 * 2)
        lib.save(AttendanceRecord(classId: cls, date: yesterday, statuses: [:]))
        XCTAssertNil(lib.attendanceToday(in: cls))
        let today = AttendanceRecord(classId: cls, statuses: [UUID(): .present])
        lib.save(today)
        XCTAssertEqual(lib.attendanceToday(in: cls)?.id, today.id)
    }
}

final class HouseTests: XCTestCase {
    func testHousesFollowStudentsAcrossClassesAndSync() {
        var lib = Library.sample()
        lib.addHouse(named: "Red")
        lib.addHouse(named: "Blue")
        let red = lib.houses[0].id, blue = lib.houses[1].id
        for (i, s) in lib.students.enumerated() { lib.setHouse(i % 2 == 0 ? red : blue, for: s.id) }
        for cls in lib.classes {
            let g = lib.teamGame(for: cls.id, rule: .total, source: .houses)
            XCTAssertNotNil(g, cls.name)
            for e in lib.roster(cls.id) { XCTAssertEqual(g?.teamOf[e.id], lib.student(e.studentId)?.houseId) }
        }
        // Random teams cover the whole class, evenly, and aren't saved.
        let cls = lib.classes[0].id
        let r = lib.teamGame(for: cls, rule: .average, source: .random, randomCount: 3)!
        XCTAssertEqual(r.teamOf.count, lib.roster(cls).count)
        XCTAssertTrue(lib.teams(in: cls).isEmpty)

        // Houses sync like any other record.
        var mac = Library(), phone = lib
        phone.stampChanges(from: Library(), at: 10)
        mac.merge(phone.changes(for: mac.manifest()))
        XCTAssertEqual(mac.houses.map(\.name), ["Red", "Blue"])
        XCTAssertEqual(mac.students.first { $0.id == lib.students[0].id }?.houseId, red)
    }

    /// A teacher played "by house" and the scoreboard said "Team 1" and "Team 2".
    func testHouseGameScoreboardShowsHouseNames() throws {
        var lib = Library.sample()
        let cls = lib.classes[0].id
        // Before houses exist, an unchosen source falls back to random teams named "Team n".
        XCTAssertEqual(lib.preferredTeamSource(for: cls), .random)
        lib.addHouse(named: "Gryffindor")
        lib.addHouse(named: "Slytherin")
        let g = lib.houses[0].id, s = lib.houses[1].id
        let roster = lib.roster(cls)
        XCTAssertGreaterThanOrEqual(roster.count, 3)
        // Everyone but the last student gets a house.
        for (i, e) in roster.dropLast().enumerated() { lib.setHouse(i % 2 == 0 ? g : s, for: e.studentId) }
        let houseless = try XCTUnwrap(roster.last)
        XCTAssertEqual(lib.preferredTeamSource(for: cls), .houses)
        XCTAssertEqual(lib.studentsWithoutHouse(in: cls).map(\.id), [houseless.id])

        let game = try XCTUnwrap(lib.teamGame(for: cls, rule: .total, source: .houses))
        XCTAssertEqual(Set(game.teams.map(\.name)), ["Gryffindor", "Slytherin", Library.noHouseName])
        XCTAssertEqual(game.teamOf.count, roster.count, "everyone plays, houseless students for No house")
        XCTAssertEqual(game.teamOf[houseless.id], Library.noHouseTeamId)

        // Gryffindor's first member answers right: Gryffindor leads, every row named after its house.
        let first = roster[0]
        let asked = [AskedQuestion(question: Question(text: "Q", options: ["a", "b"], correct: 0), openedAt: Date(), lockedAt: Date(),
                                   timerSec: 0, rosterIds: roster.map(\.id),
                                   responses: [StudentResponse(enrollmentId: first.id, answer: 0, rtMs: 1000, changes: 0)])]
        let board = GameScoring.teamStandings(asked, game: game, speedBonus: false)
        XCTAssertEqual(board.first?.team.name, "Gryffindor")
        XCTAssertEqual(board.first?.score, 1000)
        XCTAssertFalse(board.contains { $0.team.name.hasPrefix("Team ") })
        XCTAssertEqual(board.map(\.team.name).sorted(), ["Gryffindor", Library.noHouseName, "Slytherin"].sorted())

        // With every student in a house, there's no "No house" row.
        lib.setHouse(s, for: houseless.studentId)
        XCTAssertEqual(lib.teamGame(for: cls, rule: .total, source: .houses)?.teams.map(\.name).sorted(), ["Gryffindor", "Slytherin"])
    }

    /// Two teams tied for second and the end screen put one of them third.
    func testTiedTeamsShareAPlace() {
        let red = Team(name: "Red Cross"), gold = Team(name: "Gold Cross"), rose = Team(name: "Red Rose"), lily = Team(name: "White Lily")
        let teams = [red, gold, rose, lily], kids = teams.map { _ in UUID() }
        let game = TeamGame(rule: .total, teams: teams, teamOf: Dictionary(uniqueKeysWithValues: zip(kids, teams.map(\.id))))
        func ask(_ right: Set<Int>) -> AskedQuestion {
            AskedQuestion(question: Question(text: "Q", options: ["a", "b"], correct: 0), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: kids,
                          responses: kids.indices.map { StudentResponse(enrollmentId: kids[$0], answer: right.contains($0) ? 0 : 1, rtMs: 0, changes: 0) })
        }
        let asked = [ask([0, 1]), ask([0, 2])]
        let board = GameScoring.teamStandings(asked, game: game, speedBonus: false)
        XCTAssertEqual(board.map(\.team.name), ["Red Cross", "Gold Cross", "Red Rose", "White Lily"])
        XCTAssertEqual(board.map(\.place), [1, 2, 2, 4])
        // After question 1: Red and Gold tied first, the others tied third.
        XCTAssertEqual(board.map(\.move), [0, -1, 1, -1])
        XCTAssertEqual(GameScoring.places([String: Int]()), [:])
    }

    /// A third of the team right three times is worth the same as the whole team right once.
    func testAveragesDontLoseATieToRounding() {
        let x = Team(name: "X"), y = Team(name: "Y")
        let xs = (0..<3).map { _ in UUID() }, ys = (0..<3).map { _ in UUID() }
        let game = TeamGame(rule: .average, teams: [x, y], teamOf: Dictionary(uniqueKeysWithValues: xs.map { ($0, x.id) } + ys.map { ($0, y.id) }))
        func ask(_ right: [UUID]) -> AskedQuestion {
            AskedQuestion(question: Question(text: "Q", options: ["a", "b"], correct: 0), openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: xs + ys,
                          responses: right.map { StudentResponse(enrollmentId: $0, answer: 0, rtMs: 0, changes: 0) })
        }
        let scores = GameScoring.teamScores([ask([xs[0]] + ys), ask([xs[1]]), ask([xs[2]])], game: game, speedBonus: false)
        XCTAssertEqual(scores, [x.id: 1000, y.id: 1000])
    }
}
