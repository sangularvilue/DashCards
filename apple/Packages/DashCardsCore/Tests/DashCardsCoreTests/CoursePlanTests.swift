import XCTest
@testable import DashCardsCore

final class CoursePlanTests: XCTestCase {
    /// A course with two periods, a presentation, two quizzes and a test, planned as
    /// Unit 4 (sections 4.1 and 4.2) and Unit 5 (days straight under it).
    private func sample() -> (lib: Library, course: UUID, third: UUID, fifth: UUID, lesson: Lesson, q1: QuestionSet, q2: QuestionSet, test: PaperTest) {
        var lib = Library()
        let (course, third) = lib.addCourse(name: "Logic", firstClassName: "3rd Period", pastedNames: "Ada\nGrace")
        let fifth = lib.addClass(to: course.id, name: "5th Period", pastedNames: "Alan")
        let q1 = lib.addQuestionSet(to: course.id, name: "Quiz 1", questions: [Question(text: "a?", options: ["x", "y"], correct: 0)])
        let q2 = lib.addQuestionSet(to: course.id, name: "Quiz 2", questions: [Question(text: "b?", options: ["x", "y"], correct: 1)])
        let lesson = lib.addLesson(to: course.id, name: "Division", items: [.slide(LessonSlide(title: "One"))])
        let test = PaperTest(courseId: course.id, name: "Chapter 4 test", instructions: "", items: [
            TestItem(kind: .multipleChoice, prompt: "?", options: ["a", "b"], correct: 0, points: 1),
        ])
        lib.save(test)
        lib.updatePlan(course.id) { p in
            var u4 = PlanUnit(title: "Unit 4: Division and Definition")
            u4.addSection("4.1")
            u4.sections[0].days = [
                PlanDay(items: [PlanItem(kind: .presentation, ref: lesson.id), PlanItem(kind: .quiz, ref: q1.id)]),
                PlanDay(note: "Review", items: [PlanItem(kind: .quiz, ref: q2.id)]),
            ]
            u4.addSection("4.2")
            u4.sections[1].days = [PlanDay(items: [PlanItem(kind: .test, ref: test.id)])]
            let u5 = PlanUnit(title: "Unit 5", sections: [PlanSection(days: [PlanDay(title: "Field trip"), PlanDay(items: [PlanItem(kind: .quiz, ref: q1.id)])])])
            p.units = [u4, u5]
        }
        return (lib, course.id, third.id, fifth.id, lesson, q1, q2, test)
    }

    func testDaysAndNames() {
        let s = sample()
        let plan = s.lib.plan(for: s.course)
        let days = plan.days
        XCTAssertEqual(days.count, 5)
        // Numbered within the unit, across its sections.
        XCTAssertEqual(days.map(\.number), [1, 2, 3, 1, 2])
        XCTAssertEqual(plan.path(days[2]), ["Unit 4: Division and Definition", "4.2", "Day 3"])
        XCTAssertEqual(plan.path(days[3]), ["Unit 5", "Field trip"])
        XCTAssertTrue(plan.units[0].hasSections)
        XCTAssertFalse(plan.units[1].hasSections)
        XCTAssertEqual(s.lib.name(of: days[0].value.items[0]), "Division")
    }

    func testSections() {
        var u = PlanUnit(title: "U")
        u.sections[0].days = [PlanDay(), PlanDay()]
        // The first section takes the days already in the unit.
        u.addSection("1.1")
        XCTAssertEqual(u.sections.count, 1)
        XCTAssertEqual(u.sections[0].days.count, 2)
        u.addSection("1.2")
        u.sections[1].days = [PlanDay()]
        // Removing a section keeps its days in the unit.
        u.removeSection(u.sections[1].id)
        XCTAssertEqual(u.days.count, 3)
        u.removeSection(u.sections[0].id)
        XCTAssertFalse(u.hasSections)
        XCTAssertEqual(u.days.count, 3)
    }

    func testEachClassKeepsItsOwnPlace() {
        var s = sample()
        let days = s.lib.plan(for: s.course).days
        XCTAssertEqual(s.lib.today(of: s.third)?.id, days[0].id)

        // A quiz run with answers ticks it off; the presentation isn't done until it's finished.
        var quiz = Session(classId: s.third, setId: s.q1.id, setName: "Quiz 1", game: false, speedBonus: false)
        quiz.asked = [AskedQuestion(question: s.q1.questions[0], openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [], responses: [])]
        XCTAssertTrue(s.lib.recordPlanProgress(quiz))
        XCTAssertFalse(s.lib.isDone(days[0].value, classId: s.third))
        var partway = Session(classId: s.third, setId: s.lesson.id, setName: "Division", game: false, speedBonus: false)
        partway.lessonId = s.lesson.id
        partway.lessonPosition = 1
        XCTAssertFalse(s.lib.recordPlanProgress(partway))
        partway.lessonFinished = true
        XCTAssertTrue(s.lib.recordPlanProgress(partway))
        XCTAssertTrue(s.lib.isDone(days[0].value, classId: s.third))

        // With nothing chosen, Today is the first day with something left.
        XCTAssertEqual(s.lib.today(of: s.third)?.id, days[1].id)
        // The other period hasn't moved.
        XCTAssertEqual(s.lib.today(of: s.fifth)?.id, days[0].id)

        // Quiz 1 is planned again in Unit 5; that's still to do there.
        XCTAssertFalse(s.lib.isDone(days[4].value.items[0], classId: s.third))

        // Moving on and back.
        XCTAssertTrue(s.lib.advance(classId: s.third))
        XCTAssertEqual(s.lib.today(of: s.third)?.id, days[2].id)
        XCTAssertEqual(s.lib.previousDay(of: s.third)?.id, days[1].id)
        s.lib.setDay(days[4].id, classId: s.third)
        XCTAssertNil(s.lib.nextDay(of: s.third))
        XCTAssertFalse(s.lib.advance(classId: s.third))

        // A session for something not on today's day changes nothing.
        XCTAssertFalse(s.lib.recordPlanProgress(Session(classId: s.third, setId: s.q2.id, setName: "Quiz 2", game: false, speedBonus: false)))
    }

    func testDeletedThingsLeaveThePlan() {
        var s = sample()
        s.lib.deleteQuestionSet(s.q2.id)
        s.lib.updatePlan(s.course) { _ in }
        XCTAssertFalse(s.lib.plan(for: s.course).allItems.contains { $0.ref == s.q2.id })
        XCTAssertEqual(s.lib.plan(for: s.course).days.count, 5, "the day stays, empty")
        XCTAssertTrue(s.lib.unplanned(in: s.course).isEmpty)
        let extra = s.lib.addQuestionSet(to: s.course, name: "Extra")
        XCTAssertEqual(s.lib.unplanned(in: s.course).map(\.ref), [extra.id])
        s.lib.deleteCourse(s.course)
        XCTAssertTrue(s.lib.plans.isEmpty)
    }

    func testMoveDay() {
        var s = sample()
        var plan = s.lib.plan(for: s.course)
        let days = plan.days
        plan.moveDay(days[2].id, before: days[0].id)
        XCTAssertEqual(plan.days.map(\.id), [days[2].id, days[0].id, days[1].id, days[3].id, days[4].id])
        plan.moveDay(days[2].id, before: nil, inSection: plan.units[1].sections[0].id)
        XCTAssertEqual(plan.days.last?.id, days[2].id)
        s.lib.updatePlan(s.course) { $0 = plan }
        XCTAssertEqual(s.lib.plan(for: s.course).days.count, 5)
    }

    func testSyncs() throws {
        let s = sample()
        var other = Library()
        other.merge(s.lib.changes(for: other.manifest()))
        XCTAssertEqual(other.plan(for: s.course), s.lib.plan(for: s.course))

        var mine = s.lib
        let before = mine
        mine.setDone(UUID(), true, classId: s.third)
        mine.updatePlan(s.course) { $0.units.removeLast() }
        mine.stampChanges(from: before, at: SyncClock.now() + 10)
        other.merge(mine.changes(for: other.manifest()))
        XCTAssertEqual(other.plan(for: s.course).units.count, 1)
        XCTAssertNotNil(other.classGroup(s.third)?.progress)
    }

    func testFileRoundTripAndAdd() throws {
        let s = sample()
        let lib = s.lib
        // Contents in file order, the plan naming them by index.
        let contents: [SharedContent] = [
            .presentation(SharedPresentation.make(s.lesson, library: lib, folder: "p1") { _ in nil }),
            .quiz(SharedQuiz(name: s.q1.name, questions: s.q1.questions)),
            .quiz(SharedQuiz(name: s.q2.name, questions: s.q2.questions)),
            .test(ModuleTest(name: s.test.name, instructions: nil, items: s.test.items)),
        ]
        let index = [s.lesson.id: 0, s.q1.id: 1, s.q2.id: 2, s.test.id: 3]
        let shared = SharedPlan.make(lib.plan(for: s.course), name: "Logic", index: index)
        let file = SharedFile(title: "Logic", contents: contents + [.plan(shared)])
        let read = try SharedFile.read(file.archive())
        XCTAssertEqual(read.plans.first?.summary, "2 units, 5 days")
        XCTAssertEqual(read.contentsSummary, "2 quizzes, 1 test, 1 presentation and 1 course plan")

        // Unit 5 has no sections, so it's written with "days".
        let json = String(decoding: try JSONEncoder().encode(read.contents[4]), as: UTF8.self)
        XCTAssertTrue(json.contains("\"days\""))
        XCTAssertTrue(json.contains("\"sections\""))

        var other = Library()
        let (course, cls) = other.addCourse(name: "Philosophy", firstClassName: "A1")
        // Everything but Quiz 2.
        let r = other.addShared(read, to: course.id, only: [0, 1, 3, 4])
        XCTAssertEqual(r.units, ["Unit 4: Division and Definition", "Unit 5"])
        let plan = other.plan(for: course.id)
        XCTAssertEqual(plan.days.count, 5)
        XCTAssertEqual(plan.days[0].value.items.compactMap { other.name(of: $0) }, ["Division", "Quiz 1"])
        XCTAssertTrue(plan.days[1].value.items.isEmpty, "Quiz 2 wasn't added")
        XCTAssertEqual(plan.days[1].value.note, "Review")
        XCTAssertEqual(plan.days[2].value.items.compactMap { other.name(of: $0) }, ["Chapter 4 test"])
        XCTAssertEqual(other.today(of: cls.id)?.id, plan.days[0].id)

        // Adding again appends the units after the ones there, reusing the quizzes and test.
        let again = other.addShared(read, to: course.id)
        XCTAssertEqual(other.plan(for: course.id).units.count, 4)
        XCTAssertEqual(again.reusedQuizzes, ["Quiz 1"])
        XCTAssertTrue(again.sentence.contains("The plan now has"))
    }

    func testOlderAppsSkipThePlan() throws {
        // A plan of a newer version is listed, never added.
        let json = #"{"format":"dashcards","version":1,"title":"T","license":"CC BY 4.0","contents":[{"kind":"plan","version":9,"name":"Later","units":[]},{"kind":"quiz","name":"Q","questions":[]}]}"#
        let f = try JSONDecoder().decode(SharedFile.self, from: Data(json.utf8))
        XCTAssertFalse(f.contents[0].isSupported)
        XCTAssertEqual(f.contents[1].kindTitle, "Quiz")
    }

    func testCombineCarriesThePlan() throws {
        var s = sample()
        let (other, _) = s.lib.addCourse(name: "Logic B", firstClassName: "7th Period")
        s.lib.updatePlan(other.id) { $0.units = [PlanUnit(title: "Unit 1")] }
        s.lib.setDone(s.lib.plan(for: s.course).days[0].value.items[0].id, true, classId: s.third)
        try s.lib.combineCourses(s.course, into: other.id)
        let plan = s.lib.plan(for: other.id)
        XCTAssertEqual(plan.units.map(\.title), ["Unit 1", "Unit 4: Division and Definition", "Unit 5"])
        XCTAssertEqual(plan.allItems.count, 5)
        XCTAssertTrue(s.lib.isDone(plan.days[0].value.items[0], classId: s.third), "the class keeps its ticks")
    }
}
