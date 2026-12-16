// Team games. Every student still answers every question with their own
// card; teams only change how points add up on the scoreboard.

import Foundation

/// How a team game is scored.
public enum TeamRule: String, Codable, CaseIterable, Sendable {
    /// Each question, a team scores the average of its members' points. Fair when teams differ in size.
    case average
    /// Each question, a team scores the sum of its members' points.
    case total
    /// Each question is a round: the team with the largest share of right answers wins it.
    case rounds

    public var name: String {
        switch self {
        case .average: "Average points"
        case .total: "Total points"
        case .rounds: "Win the round"
        }
    }

    public var explanation: String {
        switch self {
        case .average: "Each question, a team scores its members' average points. Fair when teams are different sizes."
        case .total: "Each question, a team scores all its members' points added up. Bigger teams have an edge."
        case .rounds: "Each question is a round. The team with the largest share of right answers wins it; ties all win."
        }
    }
}

/// Where a team game's teams come from.
public enum TeamSource: String, Codable, CaseIterable, Sendable {
    /// Shuffled at random for this game only; not saved.
    case random
    /// The teams saved with the class.
    case classTeams
    /// The school houses saved on each student, the same in every class.
    case houses

    public var name: String {
        switch self {
        case .random: "Random for this game"
        case .classTeams: "This class's teams"
        case .houses: "Houses"
        }
    }
}

/// A team game as it was set up when the session started.
public struct TeamGame: Codable, Hashable, Sendable {
    public var rule: TeamRule
    public var teams: [Team]
    /// Enrollment → team, at the start of the session.
    public var teamOf: [UUID: UUID]
    /// Students count toward their team only from the first question they answer, so someone
    /// absent doesn't cost their team on every question. nil (games before this existed): everyone counts.
    public var onlyAnswering: Bool?

    public init(rule: TeamRule, teams: [Team], teamOf: [UUID: UUID], onlyAnswering: Bool = false) {
        self.rule = rule
        self.teams = teams
        self.teamOf = teamOf
        self.onlyAnswering = onlyAnswering ? true : nil
    }
}

public enum GameScoring {
    /// Points for one response: 1000 for a right answer, less the slower it came with the speed bonus on.
    public static func points(_ r: StudentResponse, in a: AskedQuestion, speedBonus: Bool) -> Int {
        guard a.question.countsTowardScores, let key = a.question.correct, r.answer == key else { return 0 }
        let limit = Double(a.timerSec * 1000)
        guard speedBonus, limit > 0, !r.manual else { return 1000 }
        return Int((1000 * (1 - 0.5 * min(Double(r.rtMs) / limit, 1))).rounded())
    }

    /// Points per student over these questions.
    public static func studentScores<C: Collection>(_ asked: C, speedBonus: Bool) -> [UUID: Int] where C.Element == AskedQuestion {
        var out = [UUID: Int]()
        for a in asked where a.question.correct != nil {
            for r in a.responses {
                let p = points(r, in: a, speedBonus: speedBonus)
                if p > 0 { out[r.enrollmentId, default: 0] += p }
            }
        }
        return out
    }

    /// Score per team over these questions: points (average or total) or rounds won.
    /// Questions without a right answer don't count.
    public static func teamScores<C: Collection>(_ asked: C, game: TeamGame, speedBonus: Bool) -> [UUID: Int] where C.Element == AskedQuestion {
        // Averages add up exactly and are rounded once, at the end: rounding each question would
        // turn a real tie (three thirds against one whole) into 999 to 1000.
        var out = [UUID: Double]()
        for t in game.teams { out[t.id] = 0 }
        // With `onlyAnswering`, everyone who has answered a question so far, this one included.
        var answered = Set<UUID>()
        for a in asked {
            answered.formUnion(a.responses.map(\.enrollmentId))
            guard a.question.correct != nil else { continue }
            // Members who count for this question, per team.
            var size = [UUID: Int](), sum = [UUID: Int](), right = [UUID: Int]()
            for id in a.rosterIds where game.onlyAnswering != true || answered.contains(id) {
                if let t = game.teamOf[id] { size[t, default: 0] += 1 }
            }
            for r in a.responses {
                guard let t = game.teamOf[r.enrollmentId] else { continue }
                let p = points(r, in: a, speedBonus: speedBonus)
                sum[t, default: 0] += p
                if p > 0 { right[t, default: 0] += 1 }
            }
            switch game.rule {
            case .total:
                for (t, s) in sum { out[t, default: 0] += Double(s) }
            case .average:
                for (t, n) in size where n > 0 { out[t, default: 0] += Double(sum[t] ?? 0) / Double(n) }
            case .rounds:
                let share = size.compactMapValues { $0 }.reduce(into: [UUID: Double]()) { acc, kv in
                    if kv.value > 0 { acc[kv.key] = Double(right[kv.key] ?? 0) / Double(kv.value) }
                }
                if let best = share.values.max(), best > 0 {
                    for (t, v) in share where v == best { out[t, default: 0] += 1 }
                }
            }
        }
        return out.mapValues { Int($0.rounded()) }
    }

    /// Places for these scores, 1 the highest. Equal scores share a place and the next one is
    /// skipped (1, 2, 2, 4).
    public static func places<K: Hashable>(_ scores: [K: Int]) -> [K: Int] {
        let sorted = scores.values.sorted(by: >)
        var first = [Int: Int]()
        for (i, s) in sorted.enumerated() where first[s] == nil { first[s] = i + 1 }
        return scores.compactMapValues { first[$0] }
    }

    /// The teams ranked by score after these questions, with what each won on the last
    /// question and the places it moved since the one before. Labelled with the teams' own
    /// names (house names in a house game).
    /// `since`: how many of the questions the last scoreboard covered (gains and movement are
    /// measured from there); the question before the last by default.
    public static func teamStandings(_ asked: [AskedQuestion], game: TeamGame, speedBonus: Bool, since: Int? = nil) -> [TeamStanding] {
        let now = teamScores(asked, game: game, speedBonus: speedBonus)
        let before = teamScores(asked.prefix(max(0, min(since ?? asked.count - 1, asked.count))), game: game, speedBonus: speedBonus)
        func ranking(_ sc: [UUID: Int]) -> [UUID] {
            game.teams.sorted { (sc[$0.id] ?? 0, $1.name) > (sc[$1.id] ?? 0, $0.name) }.map(\.id)
        }
        let placeNow = places(now), placeBefore = places(before)
        return ranking(now).compactMap { id in
            guard let t = game.teams.first(where: { $0.id == id }), let place = placeNow[id] else { return nil }
            return TeamStanding(team: t, place: place, score: now[id] ?? 0, gained: (now[id] ?? 0) - (before[id] ?? 0),
                                move: (since ?? asked.count - 1) > 0 ? (placeBefore[id] ?? place) - place : 0)
        }
    }
}

/// One row of a team game's scoreboard.
public struct TeamStanding: Hashable, Sendable {
    public var team: Team
    /// 1 for the leader; tied teams share a place.
    public var place: Int
    public var score: Int
    /// Points (or rounds) won on the last question.
    public var gained: Int
    /// Places moved up (+) or down (−) since the question before.
    public var move: Int
}

extension Library {
    public func teams(in classId: UUID) -> [Team] { classGroup(classId)?.teams ?? [] }

    public func members(of teamId: UUID, in classId: UUID) -> [Enrollment] {
        roster(classId).filter { $0.teamId == teamId }
    }

    /// Replace the class's teams with `count` new ones and deal the students into them at random, evenly.
    public mutating func shuffleTeams(in classId: UUID, count: Int, names: [String]? = nil) {
        guard let ci = classes.firstIndex(where: { $0.id == classId }), count > 0 else { return }
        let old = classes[ci].teams
        // Keep the names the teacher already gave the first teams.
        let teams = (0..<count).map { i in
            i < old.count ? old[i] : Team(name: names?[safe: i] ?? Self.defaultTeamName(i))
        }
        classes[ci].teams = teams
        var ids = roster(classId).map(\.id)
        ids.shuffle()
        for (k, id) in ids.enumerated() {
            if let ei = enrollments.firstIndex(where: { $0.id == id }) { enrollments[ei].teamId = teams[k % count].id }
        }
    }

    public mutating func addTeam(to classId: UUID) {
        guard let ci = classes.firstIndex(where: { $0.id == classId }) else { return }
        classes[ci].teams.append(Team(name: Self.defaultTeamName(classes[ci].teams.count)))
    }

    public mutating func renameTeam(_ teamId: UUID, in classId: UUID, to name: String) {
        guard let ci = classes.firstIndex(where: { $0.id == classId }), let ti = classes[ci].teams.firstIndex(where: { $0.id == teamId }) else { return }
        classes[ci].teams[ti].name = name
    }

    /// Remove a team; its students are left without one.
    public mutating func removeTeam(_ teamId: UUID, from classId: UUID) {
        guard let ci = classes.firstIndex(where: { $0.id == classId }) else { return }
        classes[ci].teams.removeAll { $0.id == teamId }
        for i in enrollments.indices where enrollments[i].classId == classId && enrollments[i].teamId == teamId { enrollments[i].teamId = nil }
    }

    /// Remove all of a class's teams.
    public mutating func clearTeams(in classId: UUID) {
        guard let ci = classes.firstIndex(where: { $0.id == classId }) else { return }
        classes[ci].teams = []
        for i in enrollments.indices where enrollments[i].classId == classId { enrollments[i].teamId = nil }
    }

    public mutating func setTeam(_ teamId: UUID?, for enrollmentId: UUID) {
        guard let i = enrollments.firstIndex(where: { $0.id == enrollmentId }) else { return }
        enrollments[i].teamId = teamId
    }

    /// The class's saved teams as a game, if at least two teams have students.
    public func teamGame(for classId: UUID, rule: TeamRule) -> TeamGame? {
        teamGame(for: classId, rule: rule, source: .classTeams)
    }

    /// A team game for this class, if the source gives at least two teams with students in it.
    /// `.random` shuffles the class into `randomCount` teams for this game only.
    /// `among`: only these enrollments play (the students the session's attendance found here).
    public func teamGame(for classId: UUID, rule: TeamRule, source: TeamSource, randomCount: Int = 2, among: Set<UUID>? = nil) -> TeamGame? {
        let roster = self.roster(classId).filter { among?.contains($0.id) ?? true }
        var teams: [Team]
        var teamOf = [UUID: UUID]()
        switch source {
        case .random:
            let n = max(2, min(randomCount, roster.count))
            guard roster.count >= 2 else { return nil }
            teams = (0..<n).map { Team(name: Self.defaultTeamName($0)) }
            for (k, e) in roster.shuffled().enumerated() { teamOf[e.id] = teams[k % n].id }
        case .classTeams:
            teams = self.teams(in: classId)
            let ids = Set(teams.map(\.id))
            for e in roster { if let t = e.teamId, ids.contains(t) { teamOf[e.id] = t } }
        case .houses:
            teams = houses
            let ids = Set(teams.map(\.id))
            for e in roster { if let h = student(e.studentId)?.houseId, ids.contains(h) { teamOf[e.id] = h } }
            // Houses need at least two of them in this class. Anyone without a house still
            // plays, for "No house", rather than silently scoring for nobody.
            guard Set(teamOf.values).count >= 2 else { return nil }
            if teamOf.count < roster.count {
                let none = Team(id: Self.noHouseTeamId, name: Self.noHouseName)
                teams.append(none)
                for e in roster where teamOf[e.id] == nil { teamOf[e.id] = none.id }
            }
        }
        let used = Set(teamOf.values)
        guard used.count >= 2 else { return nil }
        return TeamGame(rule: rule, teams: teams.filter { used.contains($0.id) }, teamOf: teamOf)
    }

    /// The team students without a house play for in a house game.
    public static let noHouseTeamId = UUID(uuidString: "D45C0000-0000-4000-8000-000000000000")!
    public static let noHouseName = "No house"

    /// Where a team game's teams come from when the teacher hasn't chosen: the houses if this
    /// class's students are in at least two, else the class's saved teams, else random ones.
    public func preferredTeamSource(for classId: UUID) -> TeamSource {
        for s in [TeamSource.houses, .classTeams] where teamGame(for: classId, rule: .average, source: s) != nil { return s }
        return .random
    }

    /// This class's students without a house.
    public func studentsWithoutHouse(in classId: UUID) -> [Enrollment] {
        let ids = Set(houses.map(\.id))
        return roster(classId).filter { e in student(e.studentId)?.houseId.map(ids.contains) != true }
    }

    // MARK: Houses

    public var houses: [Team] {
        get { houseList ?? [] }
        set { houseList = newValue.isEmpty ? nil : newValue }
    }

    public mutating func addHouse(named name: String) {
        houses.append(Team(name: name.isEmpty ? "House \(houses.count + 1)" : name))
    }

    public mutating func renameHouse(_ id: UUID, to name: String) {
        if let i = houses.firstIndex(where: { $0.id == id }) { houses[i].name = name }
    }

    /// Remove a house; its students are left without one.
    public mutating func removeHouse(_ id: UUID) {
        houses.removeAll { $0.id == id }
        for i in students.indices where students[i].houseId == id { students[i].houseId = nil }
    }

    public mutating func setHouse(_ houseId: UUID?, for studentId: UUID) {
        if let i = students.firstIndex(where: { $0.id == studentId }) { students[i].houseId = houseId }
    }

    static func defaultTeamName(_ i: Int) -> String { "Team \(i + 1)" }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
