import XCTest
@testable import DashCardsCore

final class ProjectorThemeTests: XCTestCase {
    func testContrastFormula() {
        XCTAssertEqual(RGB.contrast(RGB(0x000000), RGB(0xFFFFFF)), 21, accuracy: 0.01)
        XCTAssertEqual(RGB.contrast(RGB(0xFFFFFF), RGB(0xFFFFFF)), 1, accuracy: 0.001)
        // The design bible's figure for teal text on white.
        XCTAssertEqual(RGB.contrast(RGB(0x0E6B6A), RGB(0xFFFFFF)), 6.3, accuracy: 0.2)
    }

    /// Every theme reads from the back of the room: text 4.5:1, big numbers, tiles and bars 3:1.
    func testEveryThemeMeetsContrast() {
        for theme in ProjectorThemeSpec.all {
            for check in theme.contrastChecks {
                let ratio = RGB.contrast(check.fg, check.bg)
                XCTAssertGreaterThanOrEqual(ratio, check.minimum,
                                            "\(theme.name): \(check.what) is \(String(format: "%.2f", ratio)):1 (\(check.fg) on \(check.bg))")
            }
        }
    }

    func testSixDistinctThemes() {
        let all = ProjectorThemeSpec.all
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(Set(all.map(\.id)).count, 6)
        XCTAssertEqual(Set(all.map(\.palette)).count, 6)
        XCTAssertEqual(all.first?.id, ProjectorThemeSpec.defaultId)
    }

    func testUnknownThemeFallsBackToClassic() {
        XCTAssertEqual(ProjectorThemeSpec.named(nil).id, "classic")
        XCTAssertEqual(ProjectorThemeSpec.named("from-a-newer-version").id, "classic")
        XCTAssertEqual(ProjectorThemeSpec.named("night").name, "Night")
    }

    func testDarkAndCardsFlags() {
        XCTAssertTrue(ProjectorThemeSpec.night.isDark)
        XCTAssertTrue(ProjectorThemeSpec.chalkboard.isDark)
        XCTAssertFalse(ProjectorThemeSpec.classic.isDark)
        XCTAssertTrue(ProjectorThemeSpec.bold.answerCards)
        XCTAssertEqual(ProjectorThemeSpec.bold.palette.answerFills.count, 4)
        XCTAssertFalse(ProjectorThemeSpec.paper.answerCards)
    }

    /// Right and wrong never rely on hue alone: both differ clearly from the page, and the
    /// right answer's fill carries its own readable mark colour.
    func testRightAndWrongStandOut() {
        for t in ProjectorThemeSpec.all {
            let p = t.palette
            XCTAssertGreaterThanOrEqual(RGB.contrast(p.onRight, p.right), 3, t.name)
            XCTAssertNotEqual(p.right, p.wrong, t.name)
        }
    }

    // MARK: Settings

    func testSettingsDecodeMissingFieldsAsDefaults() throws {
        let s = try JSONDecoder().decode(TeachingSettings.self, from: Data(#"{"game":true,"quizThemeId":"night","somethingNew":1}"#.utf8))
        XCTAssertTrue(s.game)
        XCTAssertEqual(s.quizThemeId, "night")
        XCTAssertEqual(s.presentationThemeId, "classic")
        XCTAssertTrue(s.newQuestionsCount)
        XCTAssertTrue(s.namesHidden)
        XCTAssertEqual(s.id, TeachingSettings.recordId)
    }

    func testSettingsRoundTripInLibrary() throws {
        var lib = Library()
        XCTAssertFalse(lib.hasSettings)
        var s = lib.settings
        s.timerSec = 30
        s.gradingScale = .passFail
        lib.settings = s
        let back = try Library.decode(lib.encoded())
        XCTAssertEqual(back.settings, s)
        // Older libraries (no record) load with defaults.
        let old = try Library.decode(Library().encoded())
        XCTAssertEqual(old.settings, TeachingSettings())
    }

    func testNewCoursesTakeTheDefaultScale() {
        var lib = Library()
        lib.settings.gradingScale = .sevenPoint
        let (course, _) = lib.addCourse(name: "Biology", firstClassName: "1st")
        XCTAssertEqual(lib.course(course.id)?.gradingScale, .sevenPoint)
        let other = lib.addCourse(name: "Chemistry", classes: [("2nd", "")])
        XCTAssertEqual(lib.course(other.id)?.gradingScale, .sevenPoint)
    }

    func testNewQuestionGraded() {
        var s = TeachingSettings()
        XCTAssertNil(s.newQuestionGraded)
        s.newQuestionsCount = false
        XCTAssertEqual(s.newQuestionGraded, false)
    }

    func testLessonThemeOverridesDefault() {
        var lib = Library()
        lib.settings.presentationThemeId = "paper"
        var lesson = Lesson(courseId: UUID(), name: "Cells")
        XCTAssertEqual(lib.themeId(forLesson: lesson), "paper")
        lesson.themeId = "chalkboard"
        XCTAssertEqual(lib.themeId(forLesson: lesson), "chalkboard")
    }

    /// The settings record syncs like any other: the newer edit wins on both devices.
    func testSettingsSync() {
        var mac = Library(), phone = Library()
        let old = mac
        mac.settings.quizThemeId = "bold"
        mac.stampChanges(from: old, at: 100)
        phone.merge(mac.changes(for: phone.manifest()))
        XCTAssertEqual(phone.settings.quizThemeId, "bold")

        // A later edit on the phone wins over an earlier one on the Mac.
        var before = mac
        mac.settings.timerSec = 10
        mac.stampChanges(from: before, at: 200)
        before = phone
        phone.settings.timerSec = 45
        phone.stampChanges(from: before, at: 300)
        let toPhone = mac.changes(for: phone.manifest())
        let toMac = phone.changes(for: mac.manifest())
        phone.merge(toPhone)
        mac.merge(toMac)
        XCTAssertEqual(mac.settings.timerSec, 45)
        XCTAssertEqual(phone.settings.timerSec, 45)
        XCTAssertEqual(mac.settings.quizThemeId, "bold")
        XCTAssertTrue(mac.changes(for: phone.manifest()).isEmpty)
    }

    /// Two devices that each carried over their old preferences keep their own until the
    /// teacher changes a setting; then that change wins everywhere.
    func testMigratedSettingsLoseToRealEdits() {
        var mac = Library(), phone = Library()
        var a = TeachingSettings(); a.timerSec = 20
        var b = TeachingSettings(); b.timerSec = 60
        mac.adoptMigratedSettings(a)
        phone.adoptMigratedSettings(b)
        phone.merge(mac.changes(for: phone.manifest()))
        XCTAssertEqual(phone.settings.timerSec, 60)
        let before = mac
        mac.settings.timerSec = 15
        mac.stampChanges(from: before, at: 500)
        phone.merge(mac.changes(for: phone.manifest()))
        XCTAssertEqual(phone.settings.timerSec, 15)
        // Never replaces a record that's already there.
        var c = TeachingSettings(); c.timerSec = 90
        phone.adoptMigratedSettings(c)
        XCTAssertEqual(phone.settings.timerSec, 15)
    }

    func testLessonThemeSyncs() throws {
        var mac = Library(), phone = Library()
        var lesson = Lesson(courseId: UUID(), name: "Cells")
        lesson.themeId = "night"
        let old = mac
        mac.lessonList = [lesson]
        mac.stampChanges(from: old, at: 5)
        phone.merge(mac.changes(for: phone.manifest()))
        XCTAssertEqual(phone.lesson(lesson.id)?.themeId, "night")
        // And a lesson saved before themes existed loads without one.
        let json = try JSONEncoder().encode(Lesson(courseId: UUID(), name: "Old"))
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        dict["themeId"] = nil
        let back = try JSONDecoder().decode(Lesson.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(back.themeId)
    }
}
