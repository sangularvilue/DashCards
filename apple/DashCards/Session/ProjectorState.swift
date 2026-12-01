import Foundation
import Observation

/// Everything the projector shows. Never includes who has or hasn't answered;
/// the game scoreboard shows nicknames or first names only.
struct ProjectorState: Equatable {
    enum Phase: Equatable { case idle, ready, open, results, reveal, scoreboard, done }
    var phase: Phase = .idle
    var title = ""
    var index = 0
    var total = 0
    var question: String?
    var options: [String] = []
    /// Card letter for each option (true/false uses A and C).
    var letters: [String] = []
    var endsAt: Date?
    var answered = 0
    var expected = 0
    var counts: [Int] = []
    var correct: Int?
    var leaderboard: [(name: String, score: Int)] = []

    static func == (a: ProjectorState, b: ProjectorState) -> Bool {
        a.phase == b.phase && a.title == b.title && a.index == b.index && a.total == b.total && a.question == b.question
            && a.options == b.options && a.letters == b.letters && a.endsAt == b.endsAt && a.answered == b.answered && a.expected == b.expected
            && a.counts == b.counts && a.correct == b.correct && a.leaderboard.map(\.name) == b.leaderboard.map(\.name)
            && a.leaderboard.map(\.score) == b.leaderboard.map(\.score)
    }
}

/// Shared by the teacher's screen and the projector screen (external display or Mac window).
@MainActor @Observable
final class ProjectorFeed {
    static let shared = ProjectorFeed()
    var state = ProjectorState()
}
