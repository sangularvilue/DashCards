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

/// Picks students to explain their answer, at random but fairly: someone
/// called on less often this session always comes first.
public struct CallOnPicker: Sendable {
    /// Times each student has been called on this session.
    public private(set) var calls = [UUID: Int]()

    public init() {}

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

    /// Someone to call on, or nil if nobody fits. `skipping` (already suggested for this
    /// question) is passed over while anyone else fits. Records the call.
    public mutating func pick<R: RandomNumberGenerator>(_ intent: CallOnIntent, from candidates: [CallOnCandidate], key: Int?,
                                                         skipping: Set<UUID> = [], using rng: inout R) -> CallOnCandidate? {
        let all = Self.pool(intent, from: candidates, key: key)
        let fresh = all.filter { !skipping.contains($0.id) }
        let pool = fresh.isEmpty ? all : fresh
        guard let fewest = pool.map({ calls[$0.id] ?? 0 }).min() else { return nil }
        let least = pool.filter { (calls[$0.id] ?? 0) == fewest }
        guard let chosen = least.randomElement(using: &rng) else { return nil }
        calls[chosen.id, default: 0] += 1
        return chosen
    }

    public mutating func pick(_ intent: CallOnIntent, from candidates: [CallOnCandidate], key: Int?, skipping: Set<UUID> = []) -> CallOnCandidate? {
        var g = SystemRandomNumberGenerator()
        return pick(intent, from: candidates, key: key, skipping: skipping, using: &g)
    }

    /// "Another": the student passed over wasn't really called on.
    public mutating func undo(_ id: UUID) {
        guard let n = calls[id] else { return }
        calls[id] = n > 1 ? n - 1 : nil
    }
}
