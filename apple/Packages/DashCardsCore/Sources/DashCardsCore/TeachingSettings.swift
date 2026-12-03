// The teacher's defaults that belong to the teacher rather than to a device: the projector's
// theme, how quizzes run, grading. One record in the library, synced like any other, so the
// phone, the iPad and the Mac agree. (Device things, like which camera or which display, stay
// in each device's own preferences.) A quiz's or presentation's own choices still win.

import Foundation

public struct TeachingSettings: Codable, Identifiable, Hashable, Sendable {
    /// There's one settings record; the same id on every device, so syncing keeps the newer one.
    public static let recordId = UUID(uuidString: "5E771465-DA5C-4A2D-9000-000000000001")!
    public var id = TeachingSettings.recordId

    // MARK: Questions and quizzes

    /// The projector's look for quizzes (`ProjectorThemeSpec.id`).
    public var quizThemeId = ProjectorThemeSpec.defaultId
    /// New questions count toward scores (true), or start as quick checks (false).
    public var newQuestionsCount = true
    public var shuffleAnswers = false
    /// Seconds, or 0 for no countdown.
    public var timerSec = 0
    public var game = false
    public var speedBonus = false
    public var showWaiting = false
    /// A question with a wide picture shows the picture alone first; the next press opens the question.
    public var widePicturesFirst = true
    /// Presentations in game mode: when the scoreboard shows.
    public var scoreboardPacing = ScoreboardPacing.endOfQuiz

    // MARK: Presentations

    /// The projector's look for presentations that don't choose their own.
    public var presentationThemeId = ProjectorThemeSpec.defaultId
    /// Game mode: a presentation that doesn't end with a quiz gets a final Leaderboard.
    public var finalLeaderboard = true
    /// The slide's speaker notes go to the phone.
    public var speakerNotesToPhone = true

    // MARK: Grading

    /// Written answers are graded with names hidden.
    public var namesHidden = true
    /// The grading scale new courses start with (nil: A–F with + and −).
    public var gradingScale: GradingScale?
    /// Fill-in answers that clearly read as the key are marked right as they're read.
    public var autoMarkFillIn = true

    public init() {}

    // Every field may be missing (older files, or a newer device's record with fields this one
    // doesn't know): missing ones take their default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TeachingSettings()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? d.id
        quizThemeId = try c.decodeIfPresent(String.self, forKey: .quizThemeId) ?? d.quizThemeId
        newQuestionsCount = try c.decodeIfPresent(Bool.self, forKey: .newQuestionsCount) ?? d.newQuestionsCount
        shuffleAnswers = try c.decodeIfPresent(Bool.self, forKey: .shuffleAnswers) ?? d.shuffleAnswers
        timerSec = try c.decodeIfPresent(Int.self, forKey: .timerSec) ?? d.timerSec
        game = try c.decodeIfPresent(Bool.self, forKey: .game) ?? d.game
        speedBonus = try c.decodeIfPresent(Bool.self, forKey: .speedBonus) ?? d.speedBonus
        showWaiting = try c.decodeIfPresent(Bool.self, forKey: .showWaiting) ?? d.showWaiting
        widePicturesFirst = try c.decodeIfPresent(Bool.self, forKey: .widePicturesFirst) ?? d.widePicturesFirst
        scoreboardPacing = (try? c.decodeIfPresent(ScoreboardPacing.self, forKey: .scoreboardPacing)) ?? d.scoreboardPacing
        presentationThemeId = try c.decodeIfPresent(String.self, forKey: .presentationThemeId) ?? d.presentationThemeId
        finalLeaderboard = try c.decodeIfPresent(Bool.self, forKey: .finalLeaderboard) ?? d.finalLeaderboard
        speakerNotesToPhone = try c.decodeIfPresent(Bool.self, forKey: .speakerNotesToPhone) ?? d.speakerNotesToPhone
        namesHidden = try c.decodeIfPresent(Bool.self, forKey: .namesHidden) ?? d.namesHidden
        gradingScale = try c.decodeIfPresent(GradingScale.self, forKey: .gradingScale)
        autoMarkFillIn = try c.decodeIfPresent(Bool.self, forKey: .autoMarkFillIn) ?? d.autoMarkFillIn
    }

    /// The `graded` value a new question starts with (nil = counts, false = quick check).
    public var newQuestionGraded: Bool? { newQuestionsCount ? nil : false }
}

extension Library {
    /// The teacher's defaults (the stored record, or the defaults if there isn't one yet).
    public var settings: TeachingSettings {
        get { settingsRecord ?? TeachingSettings() }
        set { settingsRecord = newValue }
    }

    /// Whether the settings record exists yet (it's made the first time something is changed, or migrated).
    public var hasSettings: Bool { settingsRecord != nil }

    /// The settings record as a list, for syncing (empty or one record).
    var settingsList: [TeachingSettings] {
        get { settingsRecord.map { [$0] } ?? [] }
        set { settingsRecord = newValue.last }
    }

    /// The projector theme for a presentation: its own, else the teacher's default for presentations.
    public func themeId(forLesson lesson: Lesson) -> String {
        lesson.themeId ?? settings.presentationThemeId
    }

    /// Settings carried over from an older version's per-device preferences. Stamped as old as
    /// can be, so any setting the teacher actually changes, on any device, wins over them.
    public mutating func adoptMigratedSettings(_ s: TeachingSettings) {
        guard settingsRecord == nil else { return }
        settingsRecord = s
        var meta = sync
        meta.stamps[s.id] = 1
        meta.deleted[s.id] = nil
        sync = meta
    }
}
