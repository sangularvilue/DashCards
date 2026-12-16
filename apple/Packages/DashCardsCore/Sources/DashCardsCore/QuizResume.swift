// Resuming a quiz (or review set) with a class that stopped partway.

import Foundation

extension QuestionSet {
    /// The first question not asked yet in `session`. By question id, so adding, removing or
    /// reordering questions between days doesn't move the place. Nil: all of them were asked.
    public func nextUnasked(in session: Session) -> Int? {
        let asked = Set(session.asked.map(\.question.id))
        return questions.firstIndex { !asked.contains($0.id) }
    }
}

extension Library {
    /// The class's latest run of this quiz and the question to carry on from, if it stopped partway.
    /// Runs in which nothing was asked don't count. Presentations resume on their own (`lastRun`).
    public func resumableRun(of set: QuestionSet, classId: UUID) -> (session: Session, next: Int)? {
        let runs = sessions.filter { $0.lessonId == nil && $0.setId == set.id && $0.classId == classId && !$0.asked.isEmpty }
        guard let last = runs.max(by: { $0.startedAt < $1.startedAt }), let next = set.nextUnasked(in: last) else { return nil }
        return (last, next)
    }
}

extension TeamGame {
    /// Puts students who weren't there when the teams were made on a team. `current`: the class's teams
    /// now, whole roster. If they're the same teams (houses, the class's own), each student joins theirs,
    /// or none if they have none; otherwise (random teams) the smallest.
    public mutating func seat(_ ids: [UUID], current: TeamGame?) {
        let known = Set(teams.map(\.id))
        let same = current?.teams.contains { known.contains($0.id) } == true
        for id in ids where teamOf[id] == nil {
            if same {
                guard let t = current?.teamOf[id] else { continue }
                if !teams.contains(where: { $0.id == t }), let team = current?.teams.first(where: { $0.id == t }) { teams.append(team) }
                teamOf[id] = t
            } else {
                let sizes = Dictionary(teamOf.values.map { ($0, 1) }, uniquingKeysWith: +)
                teamOf[id] = teams.min { (sizes[$0.id] ?? 0) < (sizes[$1.id] ?? 0) }?.id
            }
        }
    }
}
