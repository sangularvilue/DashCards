import XCTest
@testable import DashCardsCore

/// Grading a test across its whole course: several classes, one anonymous order, one curve.
final class CourseGradingTests: XCTestCase {
    private let plain = GradingScale.plain

    // MARK: Anonymous order

    func testCourseOrderShufflesClassesTogetherAndFiltersToAClass() {
        struct E { let id = UUID(); let cls: Int }
        let students = (0..<4).flatMap { c in (0..<25).map { _ in E(cls: c) } }
        let test = UUID(), course = UUID(), q = UUID()
        let (order, number) = AnonymousOrder.numbered(students, seed: AnonymousOrder.seed(test: test, course: course)) { $0.id }
        XCTAssertEqual(order.count, 100)
        XCTAssertEqual(Set(number.values), Set(1...100))
        // Classes are mixed, not one after another: the first 25 come from more than one class.
        XCTAssertGreaterThan(Set(order.prefix(25).map(\.cls)).count, 2)
        // Stable whatever order the rosters arrive in.
        XCTAssertEqual(AnonymousOrder.order(students.shuffled(), seed: AnonymousOrder.seed(test: test, course: course)) { $0.id }.map(\.id),
                       order.map(\.id))
        // One class alone keeps the course's order (a subsequence of it).
        let third = AnonymousOrder.order(students.filter { $0.cls == 2 }, seed: AnonymousOrder.seed(test: test, course: course)) { $0.id }
        XCTAssertEqual(third.map(\.id), order.filter { $0.cls == 2 }.map(\.id))
        // Each question reshuffles across the course.
        let onQ = AnonymousOrder.order(students, seed: AnonymousOrder.seed(test: test, course: course, item: q)) { $0.id }
        XCTAssertNotEqual(onQ.map(\.id), order.map(\.id))
        XCTAssertLessThan(zip(onQ, order).filter { $0.0.id == $0.1.id }.count, 10)
        // The course's order isn't any one class's order.
        XCTAssertNotEqual(AnonymousOrder.seed(test: test, course: course), AnonymousOrder.seed(test: test, class: UUID()))
    }

    // MARK: Statistics by class

    func testStatsByClass() {
        let a = UUID(), b = UUID(), c = UUID()
        let rows = CourseStats.byClass([(a, 60), (b, 90), (a, 80), (b, 70), (a, 100)], order: [b, a, c])
        XCTAssertEqual(rows.map(\.classId), [b, a], "in the order given; a class without percents has no row")
        XCTAssertEqual(rows[0].stats.count, 2)
        XCTAssertEqual(rows[0].stats.mean, 80)
        XCTAssertEqual(rows[1].stats.median, 80)
        XCTAssertEqual(rows[1].stats.sd, (800.0 / 3).squareRoot(), accuracy: 1e-9)
        // The whole course's stats are just everyone's.
        XCTAssertEqual(GradeStats([60, 90, 80, 70, 100])?.mean, 80)
    }

    // MARK: Curves across the course

    /// Two classes, 3 and 3 students, curved together to counts: the counts are filled from the whole course's ranking.
    func testCurveToCountsAcrossTwoClasses() throws {
        let c1 = UUID(), c2 = UUID()
        var test = PaperTest(courseId: UUID(), name: "Logic", items: [TestItem(kind: .shortAnswer, prompt: "Q", points: 100)])
        let item = test.items[0]
        func sub(_ cls: UUID, _ pts: Double) -> TestSubmission {
            var s = TestSubmission(testId: test.id, classId: cls, enrollmentId: UUID())
            s.responses[item.id] = ItemResponse(points: pts)
            return s
        }
        let subs = [sub(c1, 95), sub(c1, 72), sub(c1, 40), sub(c2, 88), sub(c2, 65), sub(c2, 55)]
        let students = TestResults.percents(test, in: subs)
        // One A, two B, two C, one F over the whole course.
        let r = CurveResult.counts(students, counts: [1, 2, 2, 0, 1], neverDown: false, scale: plain)
        XCTAssertEqual(Curve.counts(r.rows.map(\.final), scale: plain), [1, 2, 2, 0, 1])
        let byId = Dictionary(uniqueKeysWithValues: r.rows.map { ($0.id, $0.after) })
        XCTAssertEqual(subs.map { byId[$0.enrollmentId]! }, ["A", "B", "F", "B", "C", "C"],
                       "the top of the course gets the A whichever class they're in")
        test.setCurve(r.saved(method: .counts, targetCounts: [1, 2, 2, 0, 1], scale: plain, neverDown: false), .course)
        let back = try JSONDecoder().decode(PaperTest.self, from: JSONEncoder().encode(test))
        XCTAssertEqual(back.curves?.keys.first, back.courseId, "a course-wide curve is stored once, under the course")
        for s in subs {
            XCTAssertEqual(TestResults.finalPercent(back, s), r.rows.first { $0.id == s.enrollmentId }!.final)
        }
        // Per-class breakdown of the curved course.
        let finals = subs.map { (classId: $0.classId, percent: TestResults.finalPercent(back, $0)!) }
        XCTAssertEqual(CourseStats.byClass(finals, order: [c1, c2]).map(\.stats.count), [3, 3])
    }

    func testCurvePrecedence() throws {
        let course = UUID(), c1 = UUID(), c2 = UUID()
        var test = PaperTest(courseId: course, name: "Logic", items: [TestItem(kind: .shortAnswer, prompt: "Q", points: 10)])
        let item = test.items[0]
        func sub(_ cls: UUID, _ pts: Double) -> TestSubmission {
            var s = TestSubmission(testId: test.id, classId: cls, enrollmentId: UUID())
            s.responses[item.id] = ItemResponse(points: pts)
            return s
        }
        let a = sub(c1, 6), b = sub(c1, 8), c = sub(c2, 5), d = sub(c2, 9)
        let everyone = TestResults.percents(test, in: [a, b, c, d])
        XCTAssertNil(test.curve(forClass: c1))
        XCTAssertNil(TestResults.curvedPercent(test, a))
        XCTAssertEqual(TestResults.finalPercent(test, a), 60)

        // Whole course: everyone uses it.
        let course1 = CurveResult.linear(everyone, mean: 80, sd: 10, neverDown: false, scale: plain)
        test.setCurve(course1.saved(method: .meanSD, targetMean: 80, targetSD: 10, neverDown: false), .course)
        XCTAssertEqual(test.curve(forClass: c1)?.scope, .course)
        XCTAssertEqual(test.curve(forClass: c2)?.scope, .course)
        XCTAssertEqual(try XCTUnwrap(TestResults.finalPercent(test, c)), course1.rows.first { $0.id == c.enrollmentId }!.final, accuracy: 1e-9)

        // A class's own curve wins for that class; the other class keeps the course's.
        let own = CurveResult.linear(TestResults.percents(test, in: [a, b]), mean: 90, sd: 5, neverDown: false, scale: plain)
        test.setCurve(own.saved(method: .meanSD, targetMean: 90, targetSD: 5, neverDown: false), .classGroup(c1))
        XCTAssertEqual(test.curve(forClass: c1)?.scope, .classGroup(c1))
        XCTAssertEqual(test.curve(forClass: c2)?.scope, .course)
        XCTAssertEqual(TestResults.finalPercent(test, a), 85)
        XCTAssertEqual(TestResults.finalPercent(test, b), 95)
        XCTAssertEqual(test.classesWithOwnCurve, [c1])

        // Removing the class's curve falls back to the course's.
        var t2 = test
        t2.setCurve(nil, .classGroup(c1))
        XCTAssertEqual(t2.curve(forClass: c1)?.scope, .course)

        // Applying a new course-wide curve replaces the class's own, so each student has one curve.
        test.setCurve(course1.saved(method: .meanSD, targetMean: 80, targetSD: 10, neverDown: false), .course)
        XCTAssertTrue(test.classesWithOwnCurve.isEmpty)
        XCTAssertEqual(test.curve(forClass: c1)?.scope, .course)

        // Removing the course curve leaves nothing.
        test.setCurve(nil, .course)
        XCTAssertNil(test.curves)
        XCTAssertNil(test.curve(forClass: c2))
    }

    func testOldPerClassCurvesStillRead() throws {
        // A test saved before course-wide grading: curves keyed by class.
        let course = UUID(), cls = UUID(), e = UUID()
        let old = TestCurve(method: .meanSD, targetMean: 80, targetSD: 10, neverDown: true, original: [e: 60], final: [e: 75])
        var test = PaperTest(courseId: course, name: "Old", items: [TestItem(kind: .shortAnswer, prompt: "Q", points: 10)])
        test.curves = [cls: old]
        let back = try JSONDecoder().decode(PaperTest.self, from: JSONEncoder().encode(test))
        XCTAssertEqual(back.curve(forClass: cls)?.curve, old)
        XCTAssertEqual(back.curve(forClass: cls)?.scope, .classGroup(cls))
        XCTAssertNil(back.curve(.course))
        var s = TestSubmission(testId: test.id, classId: cls, enrollmentId: e)
        s.responses[test.items[0].id] = ItemResponse(points: 6)
        XCTAssertEqual(TestResults.finalPercent(back, s), 75)
    }

    func testCSVWithClassColumn() {
        let test = PaperTest(courseId: UUID(), name: "T", items: [TestItem(kind: .shortAnswer, prompt: "a", points: 10)])
        var s = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
        s.responses[test.items[0].id] = ItemResponse(points: 6)
        let csv = TestResults.csv(test, rows: [ResultRow(name: "Ada", card: 3, submission: s, curvedPercent: 70, className: "3rd Period"),
                                               ResultRow(name: "Ben", card: 4, submission: nil, className: "5th Period")],
                                  scale: plain, curved: true)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "Student,Class,Card,Q1 (10),Total (10),Percent,Fully graded,Grade,Curved percent,Curved grade")
        XCTAssertEqual(lines[1], "Ada,3rd Period,3,6,6,60,yes,D,70,C")
        XCTAssertEqual(lines[2], "Ben,5th Period,4,,,,no,,,")
    }

    // MARK: Handwriting

    func testRescanClearsTheReadTextAndItsNotes() {
        var lib = Library()
        let essay = TestItem(kind: .essay, prompt: "Why?", points: 4)
        let test = PaperTest(courseId: UUID(), name: "T", items: [essay])
        let e = UUID(), cls = UUID()
        lib.recordScan(test: test, enrollmentId: e, classId: cls, page: 1, choices: [:], images: [essay.id: "a/b.jpg"])
        var s = lib.submission(test: test.id, enrollment: e)!
        s.responses[essay.id]?.transcript = "Because it is."
        s.responses[essay.id]?.notes = [AnswerNote(kind: .comment, location: 0, length: 7, text: "Good")]
        s.responses[essay.id]?.points = 3
        lib.save(s)
        // Another page: the essay's text stays.
        lib.recordScan(test: test, enrollmentId: e, classId: cls, page: 2, choices: [:], images: [:])
        XCTAssertEqual(lib.submission(test: test.id, enrollment: e)?.responses[essay.id]?.transcript, "Because it is.")
        // The essay's page again: a new picture, so it's read again; the teacher's score stays.
        lib.recordScan(test: test, enrollmentId: e, classId: cls, page: 1, choices: [:], images: [essay.id: "a/b.jpg"])
        let r = lib.submission(test: test.id, enrollment: e)?.responses[essay.id]
        XCTAssertNil(r?.transcript)
        XCTAssertNil(r?.notes)
        XCTAssertEqual(r?.points, 3)
    }

    // MARK: Analyses across the course

    func testAnalysisByClass() throws {
        let c1 = UUID(), c2 = UUID()
        let items = (0..<3).map { TestItem(kind: .shortAnswer, prompt: "Q\($0 + 1)") }
        func st(_ pts: [Double], _ cls: UUID) -> TestAnalysis.Student {
            let t = pts.reduce(0, +)
            return .init(id: UUID(), points: pts, choices: [nil, nil, nil], total: t, percent: t / 3 * 100, classId: cls)
        }
        // Class 1 nails Q1 and misses Q3; class 2 the other way round.
        let rows = [st([1, 1, 0], c1), st([1, 0, 0], c1), st([1, 1, 0], c1), st([0, 1, 1], c2), st([0, 0, 1], c2), st([0, 1, 1], c2), st([1, 1, 1], c2)]
        let a = TestAnalysis(items: items, students: rows, classOrder: [c2, c1])
        XCTAssertEqual(a.classes.map(\.classId), [c2, c1])
        XCTAssertEqual(a.classes[1].itemMeans, [1, 2.0 / 3, 0])
        XCTAssertEqual(a.classes[0].itemMeans[0], 0.25)
        XCTAssertEqual(a.classes[0].members.count, 4)
        XCTAssertEqual(a.classes[1].meanPercent, (200.0 / 3 + 100.0 / 3 + 200.0 / 3) / 3, accuracy: 1e-9)
        let widest = try XCTUnwrap(a.classGaps.first)
        XCTAssertEqual(widest.item, 2)
        XCTAssertEqual(widest.lowest, c1)
        XCTAssertEqual(widest.highest, c2)
        XCTAssertEqual(widest.range, 1)
        XCTAssertEqual(a.classGaps.map(\.item), [2, 0, 1])
        // One class: no facets.
        XCTAssertTrue(TestAnalysis(items: items, students: Array(rows.prefix(3))).classes.isEmpty)
    }

    /// A course of 150 students and 40 questions: everything the Analyses tab shows, timed.
    func testAnalysisOfAHundredAndFiftyStudentsIsQuick() {
        var rng = SystemRandomNumberGenerator()
        let classes = (0..<6).map { _ in UUID() }
        let items = (0..<40).map { j in
            j < 30 ? TestItem(kind: .multipleChoice, prompt: "Q\(j)", options: ["a", "b", "c", "d"], correct: 0)
                   : TestItem(kind: .shortAnswer, prompt: "Q\(j)", points: 4)
        }
        let rows = (0..<150).map { i -> TestAnalysis.Student in
            let ability = Double.random(in: -1.5...1.5, using: &rng)
            var pts = [Double](), ch = [Int?]()
            for (j, item) in items.enumerated() {
                let p = 1 / (1 + exp(-(ability - Double(j % 7 - 3) * 0.4)))
                if item.kind.isBubbled {
                    let right = Double.random(in: 0...1, using: &rng) < p
                    pts.append(right ? 1 : 0); ch.append(right ? 0 : Int.random(in: 1...3, using: &rng))
                } else {
                    pts.append((p * 4).rounded()); ch.append(nil)
                }
            }
            let t = pts.reduce(0, +)
            return .init(id: UUID(), points: pts, choices: ch, total: t, percent: t / 70 * 100, classId: classes[i % 6])
        }
        let start = Date()
        let a = TestAnalysis(items: items, students: rows, classOrder: classes)
        let seconds = Date().timeIntervalSince(start)
        print(String(format: "Analysis of 150 students × 40 questions: %.0f ms", seconds * 1000))
        XCTAssertEqual(a.classes.count, 6)
        XCTAssertEqual(a.classGaps.count, 40)
        XCTAssertNotNil(a.pca)
        XCTAssertFalse(a.clusterings.isEmpty)
        XCTAssertLessThan(seconds, 2, "debug build; release is several times faster")
    }
}
