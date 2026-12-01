// Turns a stream of raw card reads into one answer per card for a question.
// Port of src/tracker.ts, plus a sweep mode for a hand-held phone.
//
// - Only reads after the question opens count.
// - An answer counts once the card has shown it consistently: for `minMs`
//   (fixed camera on a stand) or for `minFrames` frames (sweeping a phone
//   across the room, where each card is only in view for a moment).
// - The last steady answer is kept after the card goes out of view.
// - Locking freezes everything.

import Foundation

public struct TrackedAnswer: Sendable, Equatable {
    public var answer: Int
    /// Milliseconds from opening the question until the student first held up a steady answer.
    public var rtMs: Int
    /// How many times the steady answer changed after the first one.
    public var changes: Int
}

public enum ScanMode: String, Codable, Sendable, CaseIterable {
    /// Device on a stand: an answer must be held for half a second.
    case stand
    /// Teacher sweeps the phone across the room: a few agreeing frames are enough.
    case sweep

    var minMs: Double { self == .stand ? 500 : 0 }
    var minFrames: Int { self == .stand ? 1 : 3 }
}

public final class AnswerTracker {
    /// A gap longer than this restarts the steadiness clock.
    public static let gapMs: Double = 1000

    private struct CardState {
        var candidate: Int
        var since: Double
        var frames: Int
        var lastSeen: Double
        var stable: Int?
        var firstStableStart: Double?
        var changes: Int
    }

    public let openedAt: Double
    public let mode: ScanMode
    public private(set) var isLocked = false
    private var cards = [Int: CardState]()

    /// `openedAt` and every `t` are in milliseconds on the same clock.
    public init(openedAt: Double, mode: ScanMode = .stand) {
        self.openedAt = openedAt
        self.mode = mode
    }

    /// Feed one frame's reads as (card, answer) pairs seen at time t. Returns true if any answer changed.
    @discardableResult
    public func ingest(_ reads: [(card: Int, answer: Int)], at t: Double) -> Bool {
        if isLocked || t < openedAt { return false }
        var changed = false
        for (card, answer) in reads {
            var s = cards[card] ?? CardState(candidate: answer, since: t, frames: 0, lastSeen: t, stable: nil, firstStableStart: nil, changes: 0)
            if answer != s.candidate || t - s.lastSeen > Self.gapMs {
                s.candidate = answer
                s.since = t
                s.frames = 0
            }
            s.frames += 1
            s.lastSeen = t
            if t - s.since >= mode.minMs && s.frames >= mode.minFrames && s.stable != s.candidate {
                if s.stable == nil { s.firstStableStart = s.since } else { s.changes += 1 }
                s.stable = s.candidate
                changed = true
            }
            cards[card] = s
        }
        return changed
    }

    public func lock() { isLocked = true }

    /// Cards read at least once since the question opened, counted or not (for diagnostics).
    public var seenCount: Int { cards.count }

    public func answers() -> [Int: TrackedAnswer] {
        var out = [Int: TrackedAnswer]()
        for (card, s) in cards {
            guard let stable = s.stable else { continue }
            out[card] = TrackedAnswer(answer: stable, rtMs: max(0, Int(((s.firstStableStart ?? openedAt) - openedAt).rounded())), changes: s.changes)
        }
        return out
    }
}
