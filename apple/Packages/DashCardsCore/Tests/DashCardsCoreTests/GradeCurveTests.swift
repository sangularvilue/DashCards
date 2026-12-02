import XCTest
@testable import DashCardsCore

final class GradeCurveTests: XCTestCase {
    let std = GradingScale.standard
    let plain = GradingScale.plain

    // MARK: Scale

    func testStandardScaleLetters() {
        let cases: [(Double, String)] = [
            (100, "A+"), (99.9, "A"), (94, "A"), (93.99, "A−"), (90, "A−"),
            (26.0 / 30 * 100, "B+"), (86.6, "B"), (25.0 / 30 * 100, "B"), (83.3, "B−"), (80, "B−"), (79.99, "C+"),
            (23.0 / 30 * 100, "C+"), (73.34, "C"), (70, "C−"), (66.67, "D+"), (63.34, "D"), (60, "D−"), (59.99, "F"), (0, "F"), (-5, "F"),
            (105, "A+"),
        ]
        for (p, l) in cases { XCTAssertEqual(std.label(for: p), l, "\(p)%") }
        XCTAssertEqual(std.grades.map(\.label), ["A+", "A", "A−", "B+", "B", "B−", "C+", "C", "C−", "D+", "D", "D−", "F"])
    }

    func testBands() {
        XCTAssertEqual(std.band(0).lo, 100); XCTAssertEqual(std.band(0).hi, 100)   // A+ is exactly 100
        XCTAssertEqual(std.band(1).lo, 94); XCTAssertEqual(std.band(1).hi, 100)
        XCTAssertEqual(std.band(12).lo, 0); XCTAssertEqual(std.band(12).hi, 60)
        XCTAssertEqual(plain.band(0).lo, 90); XCTAssertEqual(plain.band(0).hi, 100)
    }

    func testValidation() {
        for p in GradingScale.presets { XCTAssertNil(p.problem, p.name) }
        var s = plain
        s.grades[2].minPercent = 85   // C above B
        XCTAssertNotNil(s.problem)
        s = plain; s.grades[1].minPercent = 90   // equal to A: not strictly falling
        XCTAssertNotNil(s.problem)
        s = plain; s.grades[0].label = " "
        XCTAssertEqual(s.problem, "Every grade needs a name.")
        s = plain; s.grades[1].label = "A"
        XCTAssertEqual(s.problem, "Two grades have the same name.")
        XCTAssertNotNil(GradingScale(name: "x", grades: [GradingScale.Grade("P", 50)]).problem)
    }

    func testCourseScaleSyncsWithTheCourse() throws {
        var lib = Library()
        let (course, _) = lib.addCourse(name: "Latin", firstClassName: "1st")
        XCTAssertEqual(lib.gradingScale(course: course.id), .standard)
        lib.setGradingScale(.withE, course: course.id)
        let back = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        XCTAssertEqual(back.gradingScale(course: course.id), .withE)
        // A course saved before scales existed still loads.
        let old = #"{"id":"\#(UUID().uuidString)","name":"Old","createdAt":0}"#
        XCTAssertNil(try JSONDecoder().decode(Course.self, from: Data(old.utf8)).gradingScale)
    }

    // MARK: Statistics

    func testStats() throws {
        let s = try XCTUnwrap(GradeStats([100, 70, 90, 80]))
        XCTAssertEqual(s.count, 4)
        XCTAssertEqual(s.mean, 85)
        XCTAssertEqual(s.sd, 125.0.squareRoot(), accuracy: 1e-9)   // population: √(Σ(x−μ)²/n) = √(500/4)
        XCTAssertEqual(s.min, 70); XCTAssertEqual(s.max, 100)
        XCTAssertEqual(s.q1, 77.5)      // position 0.25·3 = 0.75: 70 + 0.75·10
        XCTAssertEqual(s.median, 85)
        XCTAssertEqual(s.q3, 92.5)
        let one = try XCTUnwrap(GradeStats([42]))
        XCTAssertEqual(one.sd, 0); XCTAssertEqual(one.q1, 42); XCTAssertEqual(one.q3, 42)
        XCTAssertNil(GradeStats([]))
        XCTAssertEqual(GradeStats.median([3, 1, 2]), 2)
    }

    // MARK: Linear curve

    func testLinearHitsTargetMeanAndSD() throws {
        let xs = [55.0, 62, 70, 71, 78, 84, 90]
        let out = Curve.linear(xs, mean: 80, sd: 8)
        let s = try XCTUnwrap(GradeStats(out))
        XCTAssertEqual(s.mean, 80, accuracy: 1e-9)
        XCTAssertEqual(s.sd, 8, accuracy: 1e-9)
        XCTAssertEqual(out, out.sorted(), "order is kept")
    }

    func testLinearWithNoSpreadShifts() {
        XCTAssertEqual(Curve.linear([70, 70, 70], mean: 75, sd: 10), [75, 75, 75])
    }

    func testLinearClamps() {
        let out = Curve.linear([0, 50, 100], mean: 60, sd: 60)
        XCTAssertEqual(out.first, 0)
        XCTAssertEqual(out.last, 100)
        XCTAssertGreaterThan(Curve.linear([0, 50, 100], mean: 60, sd: 60, cap: false).last!, 100)
    }

    // MARK: Counts curve

    func testCountsWithoutTies() {
        // Plain A–F; ask for 2 A, 2 B, 1 C, 0 D, 1 F.
        let xs = [40.0, 95, 71, 88, 85, 52]
        let out = Curve.toCounts(xs, counts: [2, 2, 1, 0, 1], scale: plain)
        // A band [90,100), k = 2: 90 + 10·2/3, 90 + 10·1/3. B [80,90): 86.67, 83.33. C [70,80) k = 1: 75. F runs from the lowest score: [40,60), k = 1: 50.
        let expected = [50, 90 + 20.0 / 3, 80 + 10.0 / 3, 90 + 10.0 / 3, 80 + 20.0 / 3, 75]
        for (a, b) in zip(out, expected) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        XCTAssertEqual(Curve.counts(out, scale: plain), [2, 2, 1, 0, 1])
        // Same order as before.
        let rank = { (v: [Double]) in v.indices.sorted { v[$0] > v[$1] } }
        XCTAssertEqual(rank(out), rank(xs))
    }

    /// The tie rule, worked through:
    ///
    ///   Scale A–F (A ≥ 90, B ≥ 80, C ≥ 70, D ≥ 60, F below). Six students: 95, 88, 88, 88, 70, 50.
    ///   Asked for: A 2, B 2, C 1, D 0, F 1.
    ///
    ///   Slots by rank, as if nobody were tied:
    ///     rank 0, 1 → A band [90, 100), k = 2: 96.67, 93.33
    ///     rank 2, 3 → B band [80, 90),  k = 2: 86.67, 83.33
    ///     rank 4    → C band [70, 80),  k = 1: 75
    ///     rank 5    → F band [0, 60),   k = 1: 30
    ///
    ///   The three 88s are ranks 1–3; they all take rank 1's value, 93.33 (an A), so two of them
    ///   are carried above the B slots they'd have had. The 70 is rank 4 and gets rank 4's 75,
    ///   just as if the 88s had been told apart. Result: 96.67, 93.33, 93.33, 93.33, 75, 55 (F runs from the lowest score, 50, to 60)
    ///   (A 4, B 0, C 1, F 1).
    func testCountsTieRuleWorkedExample() {
        let xs = [95.0, 88, 88, 88, 70, 50]
        let out = Curve.toCounts(xs, counts: [2, 2, 1, 0, 1], scale: plain)
        let expected = [90 + 20.0 / 3, 90 + 10.0 / 3, 90 + 10.0 / 3, 90 + 10.0 / 3, 75, 55]
        for (a, b) in zip(out, expected) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        XCTAssertEqual(Curve.counts(out, scale: plain), [4, 0, 1, 0, 1])
    }

    func testTieInTheMiddleOfABand() {
        // 4 students in one B band: ranks 0..3 → 88, 86, 84, 82; ranks 1 and 2 tied → both 86; rank 3 keeps 82.
        let xs = [79.0, 75, 75, 60]
        let out = Curve.toCounts(xs, counts: [0, 4, 0, 0, 0], scale: plain)
        XCTAssertEqual(out, [88, 86, 86, 82])
    }

    func testCountsTopBandAtExactly100() {
        // A+ starts at 100 and its band is [100, 100]: everyone given an A+ gets exactly 100.
        var counts = [Int](repeating: 0, count: std.grades.count)
        counts[0] = 2; counts[1] = 1
        let out = Curve.toCounts([91, 89, 80], counts: counts, scale: std)
        XCTAssertEqual(out[0], 100); XCTAssertEqual(out[1], 100)
        XCTAssertEqual(out[2], 97)   // A [94, 100), k = 1: 94 + 6/2
        XCTAssertEqual(Curve.counts(out, scale: std)[0], 2)
    }

    func testCountsThatDontAddUp() {
        // Too few slots: the extra student lands on the bottom grade's floor.
        let out = Curve.toCounts([90, 80, 70], counts: [1, 1, 0, 0, 0], scale: plain)
        XCTAssertEqual(out[2], 0)
        XCTAssertEqual(plain.label(for: out[2]), "F")
    }

    func testNeverCurveDown() {
        let ids = (0..<3).map { _ in UUID() }
        let students = zip(ids, [95.0, 80, 60]).map { (id: $0, percent: $1) }
        let r = CurveResult.linear(students, mean: 80, sd: 5, neverDown: true, scale: plain)
        for row in r.rows {
            XCTAssertGreaterThanOrEqual(row.final, row.original)
            XCTAssertEqual(row.final, max(row.original, row.curved))
        }
        XCTAssertEqual(r.rows[0].final, 95)   // the curve would have lowered them
        XCTAssertLessThan(r.rows[0].curved, 95)
        XCTAssertEqual(r.lowered, 0)
        let down = CurveResult.linear(students, mean: 80, sd: 5, neverDown: false, scale: plain)
        XCTAssertEqual(down.lowered, 1)
    }

    func testBoostSummary() throws {
        let ids = (0..<4).map { _ in UUID() }
        let students = zip(ids, [50.0, 60, 70, 80]).map { (id: $0, percent: $1) }
        let r = CurveResult(students, curved: [60, 65, 80, 80], neverDown: false, scale: plain)
        XCTAssertEqual(r.boosts, [10, 5, 10, 0])
        XCTAssertEqual(r.meanBoost, 6.25)
        XCTAssertEqual(r.medianBoost, 7.5)
        XCTAssertEqual(r.maxBoost, 10)
        XCTAssertEqual(r.minBoost, 0)
        XCTAssertEqual(r.gradeUp, 2)   // 50→60 F→D and 70→80 C→B; 60→65 stays a D
        XCTAssertEqual(r.rows.map(\.after), ["D", "D", "B", "B"])
        XCTAssertEqual(try XCTUnwrap(r.after).mean, 71.25)
    }

    // MARK: Saving

    func testSavedCurveOnTheTest() throws {
        let cls = UUID(), e1 = UUID(), e2 = UUID()
        var test = PaperTest(courseId: UUID(), name: "Quiz", items: [TestItem(kind: .multipleChoice, prompt: "Q", options: ["a", "b"], correct: 0, points: 10)])
        let item = test.items[0]
        func sub(_ e: UUID, _ pts: Double) -> TestSubmission {
            var s = TestSubmission(testId: test.id, classId: cls, enrollmentId: e)
            s.responses[item.id] = ItemResponse(choice: 0, points: pts)
            return s
        }
        var subs = [sub(e1, 6), sub(e2, 9)]
        let students = TestResults.percents(test, in: subs)
        XCTAssertEqual(students.map(\.percent), [60, 90])
        let r = CurveResult.linear(students, mean: 80, sd: 10, neverDown: true, scale: plain)
        test.setCurve(r.saved(method: .meanSD, targetMean: 80, targetSD: 10, neverDown: true), .classGroup(cls))
        let back = try JSONDecoder().decode(PaperTest.self, from: JSONEncoder().encode(test))
        let curve = try XCTUnwrap(back.curve(.classGroup(cls)))
        XCTAssertEqual(curve.final[e1], 70)
        XCTAssertEqual(TestResults.finalPercent(back, subs[0], curve: curve), 70)
        XCTAssertEqual(TestResults.finalPercent(back, subs[1], curve: curve), 90)   // never down: kept 90 over 90
        XCTAssertNil(back.curve(.classGroup(UUID())))
        XCTAssertTrue(curve.stale(Dictionary(uniqueKeysWithValues: students.map { ($0.id, $0.percent) })).isEmpty)

        // A regrade after the curve: that student falls back to their own percent, and the curve is stale.
        subs[0] = sub(e1, 7)
        XCTAssertEqual(TestResults.finalPercent(back, subs[0], curve: curve), 70)
        XCTAssertNil(TestResults.curvedPercent(back, subs[0], curve: curve))
        XCTAssertEqual(curve.stale([e1: 70, e2: 90]), [e1])

        // CSV: grade, curved percent and curved grade columns.
        let csv = TestResults.csv(back, rows: [ResultRow(name: "B", card: 2, submission: sub(e1, 6))], scale: plain, curve: curve)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[0].hasSuffix("Percent,Fully graded,Grade,Curved percent,Curved grade"))
        XCTAssertTrue(lines[1].hasSuffix("60,yes,D,70,C"), lines[1])

        // Removing it.
        var t2 = back
        t2.setCurve(nil, .classGroup(cls))
        XCTAssertNil(t2.curves)
    }

    func testPartlyGradedStudentsAreLeftOut() {
        let test = PaperTest(courseId: UUID(), name: "Q", items: [TestItem(kind: .shortAnswer, prompt: "a", points: 2), TestItem(kind: .shortAnswer, prompt: "b", points: 2)])
        var s = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
        s.responses[test.items[0].id] = ItemResponse(points: 2)
        XCTAssertNil(TestResults.percent(test, s))
        XCTAssertTrue(TestResults.percents(test, in: [s]).isEmpty)
        s.responses[test.items[1].id] = ItemResponse(points: 1)
        XCTAssertEqual(TestResults.percent(test, s), 75)
    }
}
