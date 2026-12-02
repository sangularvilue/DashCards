import XCTest
@testable import DashCardsCore

/// A teacher who made one course per class (PHIL 109-A1, PHIL 109-A3, PHIL 109 for B-1 and B-3), each with the same
/// module added, combines them into one course.
final class CourseCombineTests: XCTestCase {
    private func module() -> DashModule {
        func q(_ text: String) -> ModuleQuestion {
            ModuleQuestion(Question(text: text, options: ["Yes", "No", "Maybe"], correct: 0, tags: ["logic"]))
        }
        let items = [
            TestItem(kind: .multipleChoice, prompt: "Which is valid?", options: ["A", "B", "C"], correct: 1),
            TestItem(kind: .essay, prompt: "Define a fallacy.", rubric: [RubricCriterion(name: "Definition", maxPoints: 2), RubricCriterion(name: "Examples", maxPoints: 3)]),
        ]
        return DashModule(id: "official/phil", title: "Logic", summary: "", subject: "Philosophy", level: nil, author: "DashCards", license: "CC BY 4.0",
                          quizzes: (1...4).map { n in ModuleQuiz(name: "Quiz \(n)", questions: [q("Question \(n)a"), q("Question \(n)b")]) },
                          tests: [ModuleTest(name: "Chapter 4 Test", instructions: "Answer everything.", items: items)])
    }

    /// One course with one class, the module, a played quiz and a scanned (printed) test.
    private func addCourse(_ lib: inout Library, _ name: String, _ cls: String, students: [String]) -> (course: UUID, cls: UUID) {
        let (course, c) = lib.addCourse(name: name, firstClassName: cls, pastedNames: students.joined(separator: "\n"))
        lib.addModule(module(), to: course.id)
        // Played Quiz 1.
        let set = lib.questionSets(in: course.id)[0]
        var s = Session(classId: c.id, setId: set.id, setName: set.name, game: false, speedBonus: false)
        let roster = lib.roster(c.id)
        s.asked = set.questions.map { AskedQuestion(question: $0, openedAt: Date(), lockedAt: Date(), timerSec: 20, rosterIds: roster.map(\.id),
                                                    responses: roster.map { StudentResponse(enrollmentId: $0.id, answer: 0, rtMs: 900, changes: 0) }) }
        lib.save(s)
        // Printed and scanned the test.
        var test = lib.tests(in: course.id)[0]
        test.printSettings = .standard
        lib.save(test)
        _ = lib.testNumber(of: test.id)
        _ = lib.periodNumber(of: c.id)
        test = lib.test(test.id)!
        let mc = test.items[0], essay = test.items[1]
        for e in roster {
            var sub = lib.recordScan(test: test, enrollmentId: e.id, classId: c.id, page: 1, choices: [mc.id: (1, false)], images: [essay.id: "x.jpg"])
            sub.responses[essay.id]?.rubricPoints = [essay.rubric[0].id: 2, essay.rubric[1].id: 1]
            sub.responses[essay.id]?.points = 3
            lib.save(sub)
        }
        return (course.id, c.id)
    }

    private func dadsLibrary() -> (Library, a1: (course: UUID, cls: UUID), a3: (course: UUID, cls: UUID), b3: (course: UUID, cls: UUID), b1: (course: UUID, cls: UUID)) {
        var lib = Library()
        let a1 = addCourse(&lib, "PHIL 109-A1", "A days, 1st period", students: ["Ada Lovelace", "Alan Turing", "Grace Hopper"])
        let a3 = addCourse(&lib, "PHIL 109-A3", "A day, 3rd period", students: ["Kurt Gödel", "Emmy Noether"])
        let b3 = addCourse(&lib, "PHIL 109", "B-3", students: ["Hypatia Alexandria", "Euclid Megara"])
        let b1 = addCourse(&lib, "PHIL 109", "B-1", students: ["Mary Jackson", "Ada Lovelace"])
        return (lib, a1, a3, b3, b1)
    }

    func testCombineFoldsTheDuplicatedModule() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        let keepQuiz = lib.questionSets(in: a1.course)[0], keepTest = lib.tests(in: a1.course)[0]
        let dropQuiz = lib.questionSets(in: a3.course)[0], dropTest = lib.tests(in: a3.course)[0]
        XCTAssertEqual(lib.duplicate(of: dropQuiz, in: a1.course)?.id, keepQuiz.id)
        XCTAssertEqual(lib.duplicate(of: dropTest, in: a1.course)?.id, keepTest.id)

        let r = try lib.combineCourses(a3.course, into: a1.course)

        // One course, two classes, one copy of each quiz and test.
        XCTAssertNil(lib.course(a3.course))
        XCTAssertEqual(lib.classes(in: a1.course).map(\.id).sorted { $0.uuidString < $1.uuidString }, [a1.cls, a3.cls].sorted { $0.uuidString < $1.uuidString })
        XCTAssertEqual(lib.questionSets(in: a1.course).map(\.name), ["Quiz 1", "Quiz 2", "Quiz 3", "Quiz 4"])
        XCTAssertEqual(lib.tests(in: a1.course).map(\.id), [keepTest.id])
        XCTAssertEqual(lib.questionSets.count, 4 * 3, "the other two courses still have theirs")
        XCTAssertEqual(r.mergedQuizzes.count, 4)
        XCTAssertEqual(r.mergedTests, ["Chapter 4 Test"])
        XCTAssertTrue(r.movedQuizzes.isEmpty && r.movedTests.isEmpty && r.renamed.isEmpty)
        XCTAssertTrue(r.deletedSource)
        XCTAssertEqual(r.classes.map(\.name), ["A day, 3rd period"])
        XCTAssertEqual(r.classes.map(\.students), [2])

        // A3's session now points at A1's quiz, question ids included.
        let s = lib.sessions.first { $0.classId == a3.cls }!
        XCTAssertEqual(s.setId, keepQuiz.id)
        XCTAssertEqual(s.asked.map(\.question.id), keepQuiz.questions.map(\.id))
        XCTAssertFalse(lib.sessions.contains { $0.setId == dropQuiz.id })

        // A3's submissions point at A1's test, item and rubric ids included, and keep their grades.
        let subs = lib.submissions.filter { $0.classId == a3.cls }
        XCTAssertEqual(subs.count, 2)
        let essay = keepTest.items[1]
        for sub in subs {
            XCTAssertEqual(sub.testId, keepTest.id)
            XCTAssertEqual(Set(sub.responses.keys), Set(keepTest.items.map(\.id)))
            XCTAssertEqual(sub.responses[essay.id]?.rubricPoints, [essay.rubric[0].id: 2, essay.rubric[1].id: 1])
            XCTAssertEqual(sub.responses[essay.id]?.image, "x.jpg")
            XCTAssertEqual(sub.score(on: lib.test(keepTest.id)!).points, 4)
        }
        XCTAssertNil(lib.test(dropTest.id))

        // Both were test 1 and class 1: the test keeps 1; A3 becomes class 2, and its printed copies need reprinting.
        XCTAssertEqual(lib.test(keepTest.id)?.number, 1)
        XCTAssertEqual(lib.classGroup(a1.cls)?.period, 1)
        XCTAssertEqual(lib.classGroup(a3.cls)?.period, 2)
        XCTAssertEqual(r.reprints, ["Reprint Chapter 4 Test for A day, 3rd period: its pages carry the old class number."])
        XCTAssertTrue(r.cardChanges.isEmpty)
    }

    func testPreviewChangesNothingAndMatchesTheResult() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        let before = try lib.encoded()
        let preview = try lib.previewCombine(a3.course, into: a1.course)
        XCTAssertEqual(try lib.encoded(), before)
        let done = try lib.combineCourses(a3.course, into: a1.course)
        XCTAssertEqual(preview, done)
    }

    func testFourCoursesBecomeOne() throws {
        var (lib, a1, a3, b3, b1) = dadsLibrary()
        try lib.renameCourse(a1.course, to: "PHIL 109")
        for c in [a3, b3, b1] { try lib.combineCourses(c.course, into: a1.course) }
        XCTAssertEqual(lib.courses.map(\.name), ["PHIL 109"])
        XCTAssertEqual(lib.classes(in: a1.course).count, 4)
        XCTAssertEqual(Set(lib.classes.compactMap(\.period)), [1, 2, 3, 4])
        XCTAssertEqual(lib.questionSets.count, 4)
        XCTAssertEqual(lib.tests.count, 1)
        XCTAssertEqual(lib.submissions.count, 9)
        XCTAssertTrue(lib.submissions.allSatisfy { $0.testId == lib.tests[0].id })
        XCTAssertTrue(lib.sessions.allSatisfy { s in lib.questionSets.contains { $0.id == s.setId } })
        // Ada Lovelace was typed into A1 and B-1 as two students; combining doesn't merge people, and no class has two of a card.
        for c in lib.classes { XCTAssertEqual(Set(lib.roster(c.id).map(\.card)).count, lib.roster(c.id).count) }
    }

    func testNonDuplicatesMoveAndAreRenamedWhenTheNameClashes() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        // A3's Quiz 2 was edited, so it's not the same as A1's any more; A3 also has a quiz of its own.
        var q2 = lib.questionSets(in: a3.course)[1]
        q2.questions[0].text = "Edited"
        lib.save(q2)
        lib.addQuestionSet(to: a3.course, name: "Extra", questions: q2.questions)
        // And a test of its own, printed as test 2 in A3.
        var own = PaperTest(courseId: a3.course, name: "Quiz paper", items: [TestItem(kind: .trueFalse, prompt: "?", correct: 0)])
        own.printSettings = .standard
        lib.save(own)
        _ = lib.testNumber(of: own.id)
        // A1 already uses number 2 for a different test, so A3's must take the next free number.
        var clash = PaperTest(courseId: a1.course, name: "Pop quiz", items: [TestItem(kind: .trueFalse, prompt: "!", correct: 1)])
        clash.number = 2
        lib.save(clash)

        let r = try lib.combineCourses(a3.course, into: a1.course)
        XCTAssertEqual(Set(lib.questionSets(in: a1.course).map(\.name)), ["Quiz 1", "Quiz 2", "Quiz 2 (2)", "Quiz 3", "Quiz 4", "Extra"])
        XCTAssertEqual(r.renamed, ["Quiz 2 → Quiz 2 (2)"])
        XCTAssertEqual(Set(r.movedQuizzes), ["Quiz 2 (2)", "Extra"])
        XCTAssertEqual(r.mergedQuizzes.count, 3)
        XCTAssertEqual(lib.test(own.id)?.courseId, a1.course)
        XCTAssertEqual(lib.test(own.id)?.number, 3)
        XCTAssertTrue(r.reprints.contains("Reprint Quiz paper: its pages carry the old test number."))
    }

    func testADifferentTestNumberIsKeptAsAnAliasSoOldCopiesStillScan() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        // In A3 the module's test was numbered 5 (others came and went).
        let dropId = lib.tests(in: a3.course)[0].id
        lib.tests[lib.tests.firstIndex { $0.id == dropId }!].number = 5
        let keepId = lib.tests(in: a1.course)[0].id
        let r = try lib.combineCourses(a3.course, into: a1.course)
        XCTAssertEqual(lib.test(keepId)?.formerNumbers, [5])
        XCTAssertEqual(lib.test(number: 5, in: a1.course)?.id, keepId)
        XCTAssertEqual(lib.test(number: 1, in: a1.course)?.id, keepId)
        XCTAssertFalse(r.reprints.contains { $0.contains("test number") })
        // New tests skip the alias.
        let t = PaperTest(courseId: a1.course, name: "Next", items: [])
        lib.save(t)
        XCTAssertEqual(lib.testNumber(of: t.id), 2)
        let t3 = PaperTest(courseId: a1.course, name: "Later", items: [])
        lib.save(t3)
        XCTAssertEqual(lib.testNumber(of: t3.id), 3)
        let t4 = PaperTest(courseId: a1.course, name: "Later still", items: [])
        lib.save(t4)
        XCTAssertEqual(lib.testNumber(of: t4.id), 4)
        let t6 = PaperTest(courseId: a1.course, name: "Skips 5", items: [])
        lib.save(t6)
        XCTAssertEqual(lib.testNumber(of: t6.id), 6)
    }

    func testCurvesCarryOver() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        let curve = TestCurve(method: .meanSD, targetMean: 80, targetSD: 10, neverDown: true, original: [:], final: [:])
        let dropId = lib.tests(in: a3.course)[0].id
        var drop = lib.test(dropId)!
        drop.setCurve(curve, .course)
        lib.save(drop)
        let keepId = lib.tests(in: a1.course)[0].id
        let r = try lib.combineCourses(a3.course, into: a1.course)
        XCTAssertEqual(lib.test(keepId)?.curve(forClass: a3.cls)?.curve, curve)
        XCTAssertEqual(lib.test(keepId)?.curve(forClass: a3.cls)?.scope, .classGroup(a3.cls))
        XCTAssertNil(lib.test(keepId)?.curve(forClass: a1.cls))
        XCTAssertEqual(r.notes.count, 1)
    }

    func testCombineSyncsToTheOtherDevice() throws {
        var (mac, a1, a3, _, _) = dadsLibrary()
        var ipad = Library()
        ipad.merge(mac.changes(for: ipad.manifest()))
        let old = mac
        let dropQuiz = mac.questionSets(in: a3.course)[0].id
        try mac.combineCourses(a3.course, into: a1.course)
        mac.stampChanges(from: old, at: SyncClock.now() + 1000)
        // Tombstones for the course and its duplicate quizzes and test; stamps on what moved.
        XCTAssertNotNil(mac.sync.deleted[a3.course])
        XCTAssertNotNil(mac.sync.deleted[dropQuiz])
        XCTAssertNotNil(mac.sync.stamps[a3.cls])
        XCTAssertTrue(mac.sessions.filter { $0.classId == a3.cls }.allSatisfy { mac.sync.stamps[$0.id] != nil })

        ipad.merge(mac.changes(for: ipad.manifest()))
        XCTAssertEqual(Set(ipad.courses), Set(mac.courses))
        XCTAssertEqual(Set(ipad.classes), Set(mac.classes))
        XCTAssertEqual(Set(ipad.questionSets), Set(mac.questionSets))
        XCTAssertEqual(Set(ipad.sessions), Set(mac.sessions))
        XCTAssertEqual(Set(ipad.tests), Set(mac.tests))
        XCTAssertEqual(Set(ipad.submissions), Set(mac.submissions))
        XCTAssertTrue(mac.changes(for: ipad.manifest()).isEmpty)
    }

    func testCombiningIsIdempotent() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        try lib.combineCourses(a3.course, into: a1.course)
        let after = try lib.encoded()
        XCTAssertThrowsError(try lib.combineCourses(a3.course, into: a1.course))
        XCTAssertThrowsError(try lib.combineCourses(a1.course, into: a1.course)) { XCTAssertEqual($0 as? LibraryError, .sameCourse) }
        XCTAssertEqual(try lib.encoded(), after)
        // Folding an identical copy in again (the module added to a fresh course) changes nothing new.
        let (fresh, _) = lib.addCourse(name: "Again", firstClassName: "C")
        lib.addModule(module(), to: fresh.id)
        let r = try lib.combineCourses(fresh.id, into: a1.course)
        XCTAssertEqual(r.mergedQuizzes.count, 4)
        XCTAssertEqual(lib.questionSets(in: a1.course).count, 4)
        XCTAssertEqual(lib.tests(in: a1.course).count, 1)
    }

    func testMoveOneClass() throws {
        var (lib, a1, a3, _, _) = dadsLibrary()
        // A3 gets a second class first, so moving one leaves the course.
        let other = lib.addClass(to: a3.course, name: "Spare", pastedNames: "Someone Else")
        let keepTest = lib.tests(in: a1.course)[0]
        let r = try lib.moveClass(a3.cls, to: a1.course)
        XCTAssertNotNil(lib.course(a3.course))
        XCTAssertEqual(lib.classes(in: a3.course).map(\.id), [other.id])
        XCTAssertEqual(lib.classGroup(a3.cls)?.courseId, a1.course)
        XCTAssertEqual(lib.questionSets(in: a3.course).count, 4, "the source course keeps its quizzes")
        XCTAssertEqual(lib.questionSets(in: a1.course).count, 4)
        XCTAssertEqual(r.mergedQuizzes, ["Quiz 1"])
        XCTAssertEqual(r.mergedTests, ["Chapter 4 Test"])
        XCTAssertFalse(r.deletedSource)
        XCTAssertTrue(lib.submissions.filter { $0.classId == a3.cls }.allSatisfy { $0.testId == keepTest.id })
        XCTAssertEqual(lib.sessions.first { $0.classId == a3.cls }?.setId, lib.questionSets(in: a1.course)[0].id)
    }

    func testMoveOneClassCopiesWhatTheTargetLacks() throws {
        var lib = Library()
        let (logic, c1) = lib.addCourse(name: "Logic", firstClassName: "1st", pastedNames: "Ada Lovelace\nAlan Turing")
        let (ethics, _) = lib.addCourse(name: "Ethics", firstClassName: "2nd")
        let set = lib.addQuestionSet(to: logic.id, name: "Syllogisms", questions: [Question(text: "?", options: ["a", "b"], correct: 0)])
        var s = Session(classId: c1.id, setId: set.id, setName: set.name, game: false, speedBonus: false)
        s.asked = [AskedQuestion(question: set.questions[0], openedAt: Date(), lockedAt: Date(), timerSec: 10, rosterIds: [], responses: [])]
        lib.save(s)
        let test = PaperTest(courseId: logic.id, name: "Unit test", items: [TestItem(kind: .trueFalse, prompt: "T?", correct: 0)])
        lib.save(test)
        _ = lib.testNumber(of: test.id)
        let e = lib.roster(c1.id)[0]
        lib.recordScan(test: test, enrollmentId: e.id, classId: c1.id, page: 1, choices: [test.items[0].id: (0, false)], images: [:])
        let r = try lib.moveClass(c1.id, to: ethics.id)
        XCTAssertTrue(r.copiedMaterial)
        XCTAssertEqual(lib.questionSets(in: ethics.id).map(\.name), ["Syllogisms"])
        XCTAssertEqual(lib.questionSets(in: logic.id).map(\.name), ["Syllogisms"], "the original stays")
        let copy = lib.questionSets(in: ethics.id)[0]
        XCTAssertEqual(lib.sessions[0].setId, copy.id)
        XCTAssertEqual(lib.sessions[0].asked[0].question.id, copy.questions[0].id)
        let testCopy = lib.tests(in: ethics.id)[0]
        XCTAssertEqual(testCopy.number, 1, "free in Ethics, so old copies still scan")
        XCTAssertEqual(lib.submissions[0].testId, testCopy.id)
        XCTAssertEqual(lib.submissions[0].score(on: testCopy).points, 1)
        XCTAssertTrue(lib.classes(in: logic.id).isEmpty)
        XCTAssertNotNil(lib.course(logic.id))
    }

    func testRenamingIsValidated() throws {
        var lib = Library()
        let (c, cls) = lib.addCourse(name: "PHIL 109-A1", firstClassName: "A days, 1st period")
        try lib.renameCourse(c.id, to: "  PHIL 109 ")
        try lib.renameClass(cls.id, to: "A1")
        XCTAssertEqual(lib.course(c.id)?.name, "PHIL 109")
        XCTAssertEqual(lib.classGroup(cls.id)?.name, "A1")
        XCTAssertThrowsError(try lib.renameCourse(c.id, to: "   ")) { XCTAssertEqual($0 as? LibraryError, .emptyName) }
        XCTAssertThrowsError(try lib.renameClass(cls.id, to: "")) { XCTAssertEqual($0 as? LibraryError, .emptyName) }
        XCTAssertEqual(lib.classGroup(cls.id)?.name, "A1")
    }

    func testNewCourseWithSeveralClasses() {
        var lib = Library()
        let c = lib.addCourse(name: "PHIL 109", classes: [("A1", "Ada Lovelace\nAlan Turing"), ("A3", ""), (" ", "ignored"), ("B1", "Grace Hopper")])
        XCTAssertEqual(lib.classes(in: c.id).map(\.name), ["A1", "A3", "B1"])
        XCTAssertEqual(lib.classes(in: c.id).map { lib.roster($0.id).count }, [2, 0, 1])
        let empty = lib.addCourse(name: "Empty", classes: [])
        XCTAssertEqual(lib.classes(in: empty.id).map(\.name), ["Class 1"])
    }

    func testSurnameOrder() {
        XCTAssertEqual(NameOrder.key("Ada Lovelace"), "Lovelace Ada")
        XCTAssertEqual(NameOrder.key("Lovelace, Ada"), "Lovelace Ada")
        XCTAssertEqual(NameOrder.key("Martin Luther King Jr."), "King Martin Luther")
        XCTAssertEqual(NameOrder.key("Plato"), "Plato")
        let names = ["Alan Turing", "Grace Hopper", "Ada Lovelace", "Brian Hopper", "Plato"]
        XCTAssertEqual(names.sorted(by: NameOrder.precedes), ["Brian Hopper", "Grace Hopper", "Ada Lovelace", "Plato", "Alan Turing"])
    }
}
