import Foundation
import DashCardsCore
import Observation

/// Everything the projector shows. Never includes who has or hasn't answered;
/// the game scoreboard shows nicknames or first names only.
struct ProjectorState: Equatable {
    /// `attendance`: names appear as cards read, before the first question.
    /// `picture`: the question's wide picture alone, before the question opens.
    enum Phase: Equatable { case idle, attendance, ready, picture, open, results, reveal, scoreboard, done, slide }
    var phase: Phase = .idle
    var title = ""
    var index = 0
    var total = 0
    var question: String?
    /// The question's picture, if it has one.
    var image: QuestionImage?
    var options: [String] = []
    /// Card letter for each option (true/false uses A and C).
    var letters: [String] = []
    var endsAt: Date?
    var answered = 0
    var expected = 0
    var counts: [Int] = []
    var correct: Int?
    var leaderboard: [LeaderRow] = []
    /// How many more students are tied with the last one on the leaderboard but didn't fit.
    var moreTied = 0
    /// Game mode: scores, a draining countdown, more energy.
    var game = false
    var speedBonus = false
    var timerSec = 0
    /// The countdown ran out and locked the question.
    var timeUp = false
    /// A team game: the leaderboard lists teams, and with `.rounds` scores are rounds won.
    var teamRule: TeamRule?
    /// Students who haven't answered the open question, if the teacher shows them (card, name).
    var waiting: [WaitingStudent]?
    /// Taking attendance: who's here so far, in the order they were found (`answered` of `expected`).
    var present: [WaitingStudent]?
    /// Lessons: the top line instead of "Question 2 of 8".
    var label: String?
    /// Lessons: the slide showing (phase `.slide`), and the one after it, drawn ahead so it's ready.
    var slide: SlideRef?
    var nextSlide: SlideRef?
    /// The student the teacher is calling on to explain, if they chose to show it (a name, never an answer).
    var callOn: String?
    /// The look (`ProjectorThemeSpec.id`): the session's or presentation's choice; nil = the teacher's default.
    var themeId: String?

    static func == (a: ProjectorState, b: ProjectorState) -> Bool {
        a.phase == b.phase && a.title == b.title && a.index == b.index && a.total == b.total && a.question == b.question && a.image == b.image
            && a.options == b.options && a.letters == b.letters && a.endsAt == b.endsAt && a.answered == b.answered && a.expected == b.expected
            && a.counts == b.counts && a.correct == b.correct && a.leaderboard == b.leaderboard && a.moreTied == b.moreTied
            && a.game == b.game && a.speedBonus == b.speedBonus && a.timerSec == b.timerSec && a.timeUp == b.timeUp && a.teamRule == b.teamRule && a.waiting == b.waiting && a.present == b.present
            && a.label == b.label && a.slide == b.slide && a.nextSlide == b.nextSlide && a.callOn == b.callOn && a.themeId == b.themeId
    }
}

/// A student the projector lists as still to answer: their card number and first name or nickname.
struct WaitingStudent: Equatable, Identifiable {
    var card: Int
    var name: String
    var id: Int { card }
}

/// One line of the game scoreboard. Nicknames or first names only.
struct LeaderRow: Equatable {
    var name: String
    /// 1 for the leader; equal scores share a place.
    var place: Int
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
