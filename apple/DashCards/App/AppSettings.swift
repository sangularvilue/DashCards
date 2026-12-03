import Foundation
import Observation
import DashCardsCore

/// The teacher's defaults (Settings). Two kinds:
/// - **Teaching defaults** (theme, how quizzes run, grading) live in the library's synced
///   `TeachingSettings` record, so the phone, iPad and Mac agree.
/// - **This device's** choices (camera, display, laser speed, haptics, backups) live in
///   UserDefaults under `AppSettings.Key`.
/// A quiz's or presentation's own choices (the Run setup, the Present sheet, a presentation's
/// theme) still win over these.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private var store: LibraryStore?

    /// UserDefaults keys for this device's settings (and the Run setup's last choices, which
    /// the teaching defaults seed).
    enum Key {
        // The Run setup's current choices on this device (seeded from the teaching defaults).
        static let runTimer = "run.timer", runGame = "run.game", runSpeed = "run.speed", runShuffle = "run.shuffle"
        static let runShowWaiting = "run.showWaiting", runMode = "run.mode", runTheme = "run.theme"
        // Companion phone.
        static let cameraHidden = "companion.hideCamera", pointerSpeed = "companion.pointerSensitivity"
        static let pointerSteadiness = "companion.pointerSteadiness"
        static let pointerByTouch = "companion.pointerByTouch", haptics = "companion.haptics", dimWhenHidden = "companion.dimWhenHidden"
        // Camera and printing.
        static let camera = "camera.preferredId", cardSize = "cards.printSize"
        // Projector (Mac).
        static let autoShowProjector = "projector.autoShow", preferredDisplay = "projector.preferredDisplay"
        // Backups.
        static let backupReminder = "backup.reminder", lastBackup = "backup.lastSaved", backupLocked = "backup.lockByDefault"
        static let backupReminderSnoozed = "backup.reminderSnoozed"
        /// The old per-device run options were carried into the synced settings.
        static let migrated = "settings.migrated.v1"
    }

    /// Registered defaults for keys whose default isn't false/0/empty.
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.haptics: true, Key.dimWhenHidden: true, Key.autoShowProjector: true, Key.backupLocked: true,
        ])
    }

    func attach(_ store: LibraryStore) {
        guard self.store == nil else { return }
        self.store = store
        Self.registerDefaults()
        migrateIfNeeded()
    }

    // MARK: Teaching defaults (synced)

    var teaching: TeachingSettings { store?.library.settings ?? TeachingSettings() }

    /// The theme the projector shows outside a quiz or presentation's own choice.
    var quizThemeId: String { teaching.quizThemeId }

    /// Change the teaching defaults. The Run setup on this device follows, so the next session starts from them.
    func updateTeaching(_ change: (inout TeachingSettings) -> Void) {
        guard let store else { return }
        let before = store.library.settings
        var s = before
        change(&s)
        guard s != before || !store.library.hasSettings else { return }
        store.update { $0.settings = s }
        seedRunSetup(from: s, changedFrom: before)
    }

    /// Copies changed defaults into the Run setup's remembered choices (run.*).
    private func seedRunSetup(from s: TeachingSettings, changedFrom old: TeachingSettings) {
        let d = UserDefaults.standard
        if s.timerSec != old.timerSec { d.set(s.timerSec, forKey: Key.runTimer) }
        if s.game != old.game { d.set(s.game, forKey: Key.runGame) }
        if s.speedBonus != old.speedBonus { d.set(s.speedBonus, forKey: Key.runSpeed) }
        if s.shuffleAnswers != old.shuffleAnswers { d.set(s.shuffleAnswers, forKey: Key.runShuffle) }
        if s.showWaiting != old.showWaiting { d.set(s.showWaiting, forKey: Key.runShowWaiting) }
        // The session's theme picker starts on "Default" again, so the new default shows.
        if s.quizThemeId != old.quizThemeId { d.removeObject(forKey: Key.runTheme) }
    }

    /// Once: the run options this device remembered become the teaching defaults, so nothing
    /// resets for a teacher who had them set. Only when the library has no settings yet; the
    /// carried-over record is stamped old, so a setting changed on another device wins.
    private func migrateIfNeeded() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: Key.migrated), let store else { return }
        d.set(true, forKey: Key.migrated)
        guard !store.library.hasSettings else { return }
        let keys = [Key.runTimer, Key.runGame, Key.runSpeed, Key.runShuffle, Key.runShowWaiting]
        guard keys.contains(where: { d.object(forKey: $0) != nil }) else { return }
        var s = TeachingSettings()
        s.timerSec = d.integer(forKey: Key.runTimer)
        s.game = d.bool(forKey: Key.runGame)
        s.speedBonus = d.bool(forKey: Key.runSpeed)
        s.shuffleAnswers = d.bool(forKey: Key.runShuffle)
        s.showWaiting = d.bool(forKey: Key.runShowWaiting)
        store.adoptMigratedSettings(s)
    }

    // MARK: This device

    enum BackupReminder: String, CaseIterable, Identifiable {
        case off, weekly, monthly
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: "Off"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .off: nil
            case .weekly: 7 * 86_400
            case .monthly: 30 * 86_400
            }
        }
    }

    /// Call after saving a backup: resets the reminder.
    static func noteBackupSaved(at date: Date = Date()) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Key.lastBackup)
    }

    /// The reminder is due: on, and the last backup (or the reminder being turned on) is older than its interval.
    static func backupReminderDue(now: Date = Date()) -> Bool {
        let d = UserDefaults.standard
        guard let interval = BackupReminder(rawValue: d.string(forKey: Key.backupReminder) ?? "")?.interval else { return false }
        let last = max(d.double(forKey: Key.lastBackup), d.double(forKey: Key.backupReminderSnoozed))
        guard last > 0 else {
            // Never backed up on this device: count from now, so turning it on doesn't nag at once.
            d.set(now.timeIntervalSince1970, forKey: Key.backupReminderSnoozed)
            return false
        }
        return now.timeIntervalSince1970 - last >= interval
    }

    static func snoozeBackupReminder(now: Date = Date()) {
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Key.backupReminderSnoozed)
    }
}
