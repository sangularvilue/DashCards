// After the answers are locked: who to call on to explain their answer.
// It runs on the teacher's screen only; the projector shows the name only
// if the teacher chooses to.

import Foundation

// MARK: Call on someone

public enum CallOnIntent: String, CaseIterable, Sendable, Codable {
    case right, commonWrong, changed, anyone

    public var title: String {
        switch self {
        case .right: "Someone who got it right"
        case .commonWrong: "Someone with the most common wrong answer"
        case .changed: "Someone who changed their answer"
        case .anyone: "Anyone"
        }
    }

    public var shortTitle: String {
        switch self {
        case .right: "Got it right"
        case .commonWrong: "Common wrong answer"
        case .changed: "Changed their answer"
        case .anyone: "Anyone"
        }
    }

    /// Makes sense for this question (right and wrong need a right answer).
    public func applies(hasKey: Bool) -> Bool { hasKey || (self != .right && self != .commonWrong) }

    /// Said when nobody fits.
    public var nobody: String {
        switch self {
        case .right: "Nobody got it right."
        case .commonWrong: "Nobody chose a wrong answer."
        case .changed: "Nobody changed their answer."
        case .anyone: "Nobody answered."
        }
    }
}

/// A student's locked answer, for choosing someone to call on.
public struct CallOnCandidate: Equatable, Sendable {
    public var id: UUID
    /// The option chosen (an index into the question's options).
    public var answer: Int
    /// How often the answer changed while the question was open.
    public var changes: Int
    public init(id: UUID, answer: Int, changes: Int = 0) {
        self.id = id
        self.answer = answer
        self.changes = changes
    }
}

/// Picks students to explain their answer, at random but fairly across the
/// class's whole history: a student's chance falls with how often they've
/// been called on, so the most-called is about half as likely as the least.
///
/// When a call counts (the app's rule, see `SessionController`): the name was
/// suggested and the teacher didn't press "Another" (they pressed Done, moved
/// on, or ended the session with it showing). That count is
/// `Enrollment.timesCalledOn`, passed in here as `counts`.
public enum CallOnPicker {
    /// The students who fit the intent.
    public static func pool(_ intent: CallOnIntent, from candidates: [CallOnCandidate], key: Int?) -> [CallOnCandidate] {
        switch intent {
        case .anyone:
            return candidates
        case .changed:
            return candidates.filter { $0.changes > 0 }
        case .right:
            guard let key else { return [] }
            return candidates.filter { $0.answer == key }
        case .commonWrong:
            guard let key else { return [] }
            let wrong = candidates.filter { $0.answer != key }
            let counts = Dictionary(grouping: wrong, by: \.answer).mapValues(\.count)
            guard let top = counts.values.max() else { return [] }
            return wrong.filter { counts[$0.answer] == top }
        }
    }

    /// A weight for each count: w = 1 − 0.5·(c − cmin)/(cmax − cmin), so the least-called
    /// weigh 1 and the most-called 0.5. When everyone has the same count, all weigh 1.
    public static func weights(_ counts: [Int]) -> [Double] {
        guard let lo = counts.min(), let hi = counts.max(), hi > lo else { return counts.map { _ in 1 } }
        return counts.map { 1 - 0.5 * Double($0 - lo) / Double(hi - lo) }
    }

    /// An index chosen with probability proportional to its weight (nil if there are none).
    public static func weightedIndex<R: RandomNumberGenerator>(_ weights: [Double], using rng: inout R) -> Int? {
        let total = weights.reduce(0, +)
        guard !weights.isEmpty, total > 0 else { return nil }
        var x = Double.random(in: 0..<total, using: &rng)
        for (i, w) in weights.enumerated() {
            if x < w { return i }
            x -= w
        }
        return weights.count - 1
    }

    /// Someone to call on, or nil if nobody fits. `skipping` (already suggested for this
    /// question, then passed over with "Another") is left out while anyone else fits.
    /// `counts`: times each student has been called on in this class (missing = 0).
    public static func pick<R: RandomNumberGenerator>(_ intent: CallOnIntent, from candidates: [CallOnCandidate], key: Int?,
                                                      counts: [UUID: Int] = [:], skipping: Set<UUID> = [],
                                                      using rng: inout R) -> CallOnCandidate? {
        let all = pool(intent, from: candidates, key: key)
        let fresh = all.filter { !skipping.contains($0.id) }
        let eligible = fresh.isEmpty ? all : fresh
        let w = weights(eligible.map { counts[$0.id] ?? 0 })
        return weightedIndex(w, using: &rng).map { eligible[$0] }
    }

    public static func pick(_ intent: CallOnIntent, from candidates: [CallOnCandidate], key: Int?,
                            counts: [UUID: Int] = [:], skipping: Set<UUID> = []) -> CallOnCandidate? {
        var g = SystemRandomNumberGenerator()
        return pick(intent, from: candidates, key: key, counts: counts, skipping: skipping, using: &g)
    }
}

// MARK: History

extension Library {
    /// Times each student on the class's roster has been called on (0 if never).
    public func callOnCounts(_ classId: UUID) -> [UUID: Int] {
        Dictionary(roster(classId).map { ($0.id, $0.timesCalledOn ?? 0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The teacher called on this student (kept the suggestion).
    public mutating func recordCallOn(_ enrollmentId: UUID) {
        guard let i = enrollments.firstIndex(where: { $0.id == enrollmentId }) else { return }
        enrollments[i].timesCalledOn = (enrollments[i].timesCalledOn ?? 0) + 1
    }

    /// Everyone in the class starts again from 0 ("Reset call-on counts").
    public mutating func resetCallOnCounts(_ classId: UUID) {
        for i in enrollments.indices where enrollments[i].classId == classId && enrollments[i].timesCalledOn != nil {
            enrollments[i].timesCalledOn = nil
        }
    }

    /// Whether anyone in the class has been called on (so a reset would change something).
    public func hasCallOnCounts(_ classId: UUID) -> Bool {
        enrollments.contains { $0.classId == classId && ($0.timesCalledOn ?? 0) > 0 }
    }
}

/// "Called on 3 times this year", "Called on once this year", "Not called on yet this year".
public func calledOnPhrase(_ n: Int) -> String {
    switch n {
    case 0: "Not called on yet this year"
    case 1: "Called on once this year"
    default: "Called on \(n) times this year"
    }
}
