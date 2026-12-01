import Foundation
import DashCardsCore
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
    var leaderboard: [LeaderRow] = []
    /// Game mode: scores, a draining countdown, more energy.
    var game = false
    var speedBonus = false
    var timerSec = 0
    /// The countdown ran out and locked the question.
    var timeUp = false
    /// A team game: the leaderboard lists teams, and with `.rounds` scores are rounds won.
    var teamRule: TeamRule?

    static func == (a: ProjectorState, b: ProjectorState) -> Bool {
        a.phase == b.phase && a.title == b.title && a.index == b.index && a.total == b.total && a.question == b.question
            && a.options == b.options && a.letters == b.letters && a.endsAt == b.endsAt && a.answered == b.answered && a.expected == b.expected
            && a.counts == b.counts && a.correct == b.correct && a.leaderboard == b.leaderboard
            && a.game == b.game && a.speedBonus == b.speedBonus && a.timerSec == b.timerSec && a.timeUp == b.timeUp && a.teamRule == b.teamRule
    }
}

/// One line of the game scoreboard. Nicknames or first names only.
struct LeaderRow: Equatable {
    var name: String
    var score: Int
    /// Points won on the last question.
    var gained: Int
    /// Places moved up (+) or down (−) since the question before.
    var move: Int
    /// First time on the board.
    var isNew: Bool
}

/// Shared by the teacher's screen and the projector screen (external display or Mac window).
@MainActor @Observable
final class ProjectorFeed {
    static let shared = ProjectorFeed()
    var state = ProjectorState()
}
