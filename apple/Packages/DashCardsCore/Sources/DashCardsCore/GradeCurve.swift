// Grades on a test: the teacher's grading scale (A+ … F, or their own), the
// class's statistics, and the Curv-o-matic, which moves everyone's percent so
// the class lands on a mean and spread, or on a number of each grade, without
// changing anyone's place in the order.
//
// Pure rules only; the Results tab draws them.

import Foundation

// MARK: Grading scale

/// The grades a teacher gives, highest first, each with the lowest percent that earns it.
/// The last grade is the floor (its minimum is normally 0).
public struct GradingScale: Codable, Hashable, Sendable {
    public struct Grade: Codable, Hashable, Sendable {
        public var label: String
        /// The lowest percent that earns this grade.
        public var minPercent: Double
        public init(_ label: String, _ minPercent: Double) {
            self.label = label
            self.minPercent = minPercent
        }
    }

    /// The preset it started from ("A–F with + and −") or "Custom".
    public var name: String
    public var grades: [Grade]

    public init(name: String, grades: [Grade]) {
        self.name = name
        self.grades = grades
    }

    /// Cutoffs are compared to two decimal places, so 26/30 (86.666…%) earns a B+ whose cutoff shows as 86.67.
    public static let tolerance = 0.005

    /// The grade (index into `grades`) a percent earns.
    public func index(for percent: Double) -> Int {
        grades.firstIndex { percent >= $0.minPercent - Self.tolerance } ?? max(0, grades.count - 1)
    }

    public func label(for percent: Double) -> String { grades.isEmpty ? "" : grades[index(for: percent)].label }

    /// The percents grade `i` covers, [lo, hi): from its cutoff up to the next grade's. The top grade runs to
    /// 100 (or to its own cutoff if that's 100 or more, so an A+ at 100 is exactly 100).
    public func band(_ i: Int) -> (lo: Double, hi: Double) {
        let lo = grades[i].minPercent
        let hi = i == 0 ? max(100, lo) : grades[i - 1].minPercent
        return (lo, hi)
    }

    /// Why the scale can't be used, or nil if it's fine: at least two grades, every one named,
    /// cutoffs strictly falling from the top, none below 0.
    public var problem: String? {
        if grades.count < 2 { return "A scale needs at least two grades." }
        if grades.contains(where: { $0.label.trimmingCharacters(in: .whitespaces).isEmpty }) { return "Every grade needs a name." }
        let labels = grades.map { $0.label.trimmingCharacters(in: .whitespaces) }
        if Set(labels).count != labels.count { return "Two grades have the same name." }
        for i in grades.indices.dropFirst() where grades[i].minPercent >= grades[i - 1].minPercent {
            return "\(grades[i].label)'s cutoff must be below \(grades[i - 1].label)'s."
        }
        if let last = grades.last, last.minPercent < 0 { return "Cutoffs can't be below 0%." }
        return nil
    }

    // MARK: Presets

    /// A+ 100, A 94, A− 90, then each ten points split in thirds (B+ 86.67, B 83.33, B− 80 …) down to D− 60; F below.
    public static let standard: GradingScale = {
        var g = [Grade("A+", 100), Grade("A", 94), Grade("A−", 90)]
        for (letter, base) in [("B", 80.0), ("C", 70.0), ("D", 60.0)] {
            g += [Grade(letter + "+", base + 20.0 / 3), Grade(letter, base + 10.0 / 3), Grade(letter + "−", base)]
        }
        g.append(Grade("F", 0))
        return GradingScale(name: "A–F with + and −", grades: g)
    }()

    public static let plain = GradingScale(name: "A–F", grades: [Grade("A", 90), Grade("B", 80), Grade("C", 70), Grade("D", 60), Grade("F", 0)])

    public static let withE = GradingScale(name: "A–E", grades: [Grade("A", 90), Grade("B", 80), Grade("C", 70), Grade("D", 60), Grade("E", 0)])

    /// 7 (highest) to 1, as in IB-style scales.
    public static let sevenPoint = GradingScale(name: "7 to 1", grades: [
        Grade("7", 85), Grade("6", 72), Grade("5", 58), Grade("4", 45), Grade("3", 32), Grade("2", 18), Grade("1", 0),
    ])

    public static let passFail = GradingScale(name: "Pass / fail", grades: [Grade("Pass", 60), Grade("Fail", 0)])

    public static let presets: [GradingScale] = [standard, plain, withE, sevenPoint, passFail]
}

extension Library {
    /// The grading scale of a test's course.
    public func gradingScale(course courseId: UUID) -> GradingScale { course(courseId)?.scale ?? .standard }

    public mutating func setGradingScale(_ scale: GradingScale?, course courseId: UUID) {
        guard let i = courses.firstIndex(where: { $0.id == courseId }) else { return }
        courses[i].gradingScale = scale
    }
}

extension Course {
    /// The course's grading scale (the standard A–F with + and − if the teacher hasn't set one).
    public var scale: GradingScale { gradingScale ?? .standard }
}

// MARK: Statistics

/// The spread of a class's percents.
public struct GradeStats: Hashable, Sendable {
    public var count: Int
    public var mean: Double
    /// Population standard deviation: the spread of this class itself (divides by n, not n − 1).
    public var sd: Double
    public var min: Double
    /// Quartiles by linear interpolation between ranked scores (the method of Excel's QUARTILE.INC and NumPy's default).
    public var q1: Double
    public var median: Double
    public var q3: Double
    public var max: Double

    /// Nil for an empty class.
    public init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        let v = values.sorted()
        count = v.count
        mean = v.reduce(0, +) / Double(v.count)
        let m = mean
        sd = (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot()
        min = v[0]
        max = v[v.count - 1]
        q1 = Self.quantile(v, 0.25)
        median = Self.quantile(v, 0.5)
        q3 = Self.quantile(v, 0.75)
    }

    /// The p-quantile of sorted values: position p·(n − 1), interpolated.
    public static func quantile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = p * Double(sorted.count - 1)
        let i = Int(pos.rounded(.down)), f = pos - Double(i)
        return i + 1 < sorted.count ? sorted[i] + (sorted[i + 1] - sorted[i]) * f : sorted[i]
    }

    /// The middle value (or the mean of the middle two).
    public static func median(_ values: [Double]) -> Double { quantile(values.sorted(), 0.5) }
}

// MARK: Curving

/// How a curve was asked for, and the grades it gave. Saved on the test for the whole course or one class, so the results,
/// CSV and PDFs use the final grades until the teacher removes it.
public struct TestCurve: Codable, Hashable, Sendable {
    public enum Method: String, Codable, Sendable {
        /// Linear: scaled to a target mean and standard deviation.
        case meanSD
        /// Slotted into a number of students per grade, keeping the order.
        case counts
    }
    public var method: Method
    public var targetMean: Double?
    public var targetSD: Double?
    /// Students wanted per grade of `scale`, highest first.
    public var targetCounts: [Int]?
    /// The scale the counts were for.
    public var scale: GradingScale?
    /// Nobody's grade went down: each student keeps the higher of before and after.
    public var neverDown: Bool
    /// Linear curves stop at 100%.
    public var capAt100: Bool
    public var appliedAt: Date
    /// Each student's percent when the curve was applied (enrollment id → percent).
    public var original: [UUID: Double]
    /// Each student's grade after the curve.
    public var final: [UUID: Double]

    public init(method: Method, targetMean: Double? = nil, targetSD: Double? = nil, targetCounts: [Int]? = nil, scale: GradingScale? = nil,
                neverDown: Bool, capAt100: Bool = true, appliedAt: Date = Date(), original: [UUID: Double], final: [UUID: Double]) {
        self.method = method
        self.targetMean = targetMean
        self.targetSD = targetSD
        self.targetCounts = targetCounts
        self.scale = scale
        self.neverDown = neverDown
        self.capAt100 = capAt100
        self.appliedAt = appliedAt
        self.original = original
        self.final = final
    }

    /// Students whose score has changed since the curve was applied (a regrade): their curved grade is out of date.
    public func stale(_ current: [UUID: Double]) -> [UUID] {
        current.compactMap { id, p in
            guard let o = original[id] else { return id }
            return abs(o - p) > 0.0001 ? id : nil
        }.sorted { $0.uuidString < $1.uuidString }
    }
}

/// Which students a curve covers: everyone taking the test in the course, or one class.
public enum CurveScope: Hashable, Sendable {
    case course
    case classGroup(UUID)
}

extension PaperTest {
    /// Where a scope's curve is kept in `curves`: under the course's id for a course-wide curve,
    /// under the class's id for one class. (Curves saved before course-wide grading are per class
    /// and read the same way.)
    public func curveKey(_ scope: CurveScope) -> UUID {
        switch scope {
        case .course: courseId
        case .classGroup(let id): id
        }
    }

    /// The curve applied to exactly this scope, if any.
    public func curve(_ scope: CurveScope) -> TestCurve? { curves?[curveKey(scope)] }

    /// Apply (or with nil, remove) a scope's curve. A course-wide curve replaces every class's own
    /// curve, so after it each student has exactly one curve; a class's curve leaves the course's
    /// in place for the other classes.
    public mutating func setCurve(_ curve: TestCurve?, _ scope: CurveScope) {
        var c = curves ?? [:]
        if scope == .course, curve != nil { c = [:] }
        c[curveKey(scope)] = curve
        curves = c.isEmpty ? nil : c
    }

    /// Classes with a curve of their own.
    public var classesWithOwnCurve: [UUID] { (curves ?? [:]).keys.filter { $0 != courseId }.sorted { $0.uuidString < $1.uuidString } }

    /// The curve that decides a student's grade, by their class: the class's own curve if it has
    /// one, else the course-wide curve, else none. The more specific curve wins.
    public func curve(forClass classId: UUID) -> (curve: TestCurve, scope: CurveScope)? {
        if let own = curves?[classId] { return (own, .classGroup(classId)) }
        if let all = curves?[courseId] { return (all, .course) }
        return nil
    }
}

/// A course's results split by class: how many fully graded students each has, and their spread.
public enum CourseStats {
    public struct ClassRow: Hashable, Sendable {
        public var classId: UUID
        public var stats: GradeStats
    }

    /// One row per class with at least one percent, in `order` (classes not in it come last).
    public static func byClass(_ percents: [(classId: UUID, percent: Double)], order: [UUID] = []) -> [ClassRow] {
        var groups = [UUID: [Double]](), seen = [UUID]()
        for p in percents {
            if groups[p.classId] == nil { seen.append(p.classId) }
            groups[p.classId, default: []].append(p.percent)
        }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = seen.enumerated().sorted { (rank[$0.element] ?? order.count + $0.offset) < (rank[$1.element] ?? order.count + $1.offset) }.map(\.element)
        return ids.compactMap { id in GradeStats(groups[id] ?? []).map { ClassRow(classId: id, stats: $0) } }
    }
}

public enum Curve {
    /// Linear: new = μ' + (x − μ)·σ'/σ. With no spread (σ = 0) everyone just moves to the new mean.
    /// Never below 0; with `cap`, never above 100.
    public static func linear(_ xs: [Double], mean target: Double, sd targetSD: Double, cap: Bool = true) -> [Double] {
        guard let s = GradeStats(xs) else { return [] }
        return xs.map { x in
            let v = s.sd > 0 ? target + (x - s.mean) * targetSD / s.sd : target + (x - s.mean)
            return Swift.min(cap ? 100 : .infinity, Swift.max(0, v))
        }
    }

    /// Slots students into grades: `counts[g]` students get grade g of `scale`, filled from the top in order of
    /// their percent (highest first). Within a grade's band [lo, hi) the k students there are spaced evenly by rank:
    /// the i-th (0-based) gets lo + (hi − lo)·(k − i)/(k + 1), so all sit strictly inside the band, the first near the top.
    /// The bottom grade's band starts at the class's lowest score rather than at 0.
    ///
    /// Ties: students with the same percent all get the value of the highest-ranked of them (so a tie can
    /// carry someone above the grade their slot was in); the next student after a tie gets the value of their
    /// own rank, as if the tied students had been told apart.
    ///
    /// Returns the new percents in the order of `xs`. `counts` must add up to `xs.count` (extra students
    /// fall into the lowest grade; missing ones leave empty slots).
    public static func toCounts(_ xs: [Double], counts: [Int], scale: GradingScale) -> [Double] {
        guard !xs.isEmpty, !scale.grades.isEmpty else { return xs }
        // Every rank's value, as if no one were tied.
        var slotValues = [Double]()
        let lowest = xs.min() ?? 0
        for g in scale.grades.indices {
            let k = g < counts.count ? Swift.max(0, counts[g]) : 0
            var (lo, hi) = scale.band(g)
            // The bottom grade runs from the lowest score, not from 0, so nobody is spread down
            // toward zero just to fill it (it stays below the next grade's cutoff).
            if g == scale.grades.count - 1 { lo = Swift.min(Swift.max(lo, lowest), hi - 1) }
            for i in 0..<k { slotValues.append(lo + (hi - lo) * Double(k - i) / Double(k + 1)) }
        }
        let floor = scale.band(scale.grades.count - 1).lo
        while slotValues.count < xs.count { slotValues.append(floor) }

        // Rank highest first; equal percents keep their input order, so results don't depend on sorting.
        let order = xs.indices.sorted { xs[$0] != xs[$1] ? xs[$0] > xs[$1] : $0 < $1 }
        var out = xs
        var tieValue: Double?
        for (rank, idx) in order.enumerated() {
            if rank > 0, xs[idx] == xs[order[rank - 1]], let t = tieValue {
                out[idx] = t
            } else {
                out[idx] = slotValues[rank]
                tieValue = slotValues[rank]
            }
        }
        return out
    }

    /// How many of `xs` fall in each grade of the scale.
    public static func counts(_ xs: [Double], scale: GradingScale) -> [Int] {
        var c = [Int](repeating: 0, count: scale.grades.count)
        for x in xs where !c.isEmpty { c[scale.index(for: x)] += 1 }
        return c
    }

    /// The counts a curve to these grades would hit if no one were tied: the students in each grade now.
    /// (The starting point for picking counts.)
    public static func startingCounts(_ xs: [Double], scale: GradingScale) -> [Int] { counts(xs, scale: scale) }
}

/// A curve worked out for a class: before and after for every student, and what changed.
public struct CurveResult: Sendable {
    public struct Row: Hashable, Sendable {
        public var id: UUID
        public var original: Double
        /// What the curve gave, before "never down".
        public var curved: Double
        /// The grade they get: the curved one, or the higher of the two with "never down".
        public var final: Double
        public var before: String
        public var after: String
        public var boost: Double { final - original }
    }

    public var rows: [Row]
    public var before: GradeStats?
    public var after: GradeStats?

    /// Inputs: each student's id and percent.
    public init(_ students: [(id: UUID, percent: Double)], curved: [Double], neverDown: Bool, scale: GradingScale) {
        rows = zip(students, curved).map { s, c in
            let f = neverDown ? Swift.max(s.percent, c) : c
            return Row(id: s.id, original: s.percent, curved: c, final: f, before: scale.label(for: s.percent), after: scale.label(for: f))
        }
        before = GradeStats(rows.map(\.original))
        after = GradeStats(rows.map(\.final))
    }

    public static func linear(_ students: [(id: UUID, percent: Double)], mean: Double, sd: Double, cap: Bool = true,
                              neverDown: Bool, scale: GradingScale) -> CurveResult {
        CurveResult(students, curved: Curve.linear(students.map(\.percent), mean: mean, sd: sd, cap: cap), neverDown: neverDown, scale: scale)
    }

    public static func counts(_ students: [(id: UUID, percent: Double)], counts: [Int], neverDown: Bool, scale: GradingScale) -> CurveResult {
        CurveResult(students, curved: Curve.toCounts(students.map(\.percent), counts: counts, scale: scale), neverDown: neverDown, scale: scale)
    }

    public var boosts: [Double] { rows.map(\.boost) }
    public var meanBoost: Double { boosts.isEmpty ? 0 : boosts.reduce(0, +) / Double(boosts.count) }
    public var medianBoost: Double { boosts.isEmpty ? 0 : GradeStats.median(boosts) }
    public var maxBoost: Double { boosts.max() ?? 0 }
    public var minBoost: Double { boosts.min() ?? 0 }
    /// Students whose grade went up a letter (or more), and down.
    public var gradeUp: Int { rows.filter { $0.after != $0.before && $0.final > $0.original }.count }
    public var gradeDown: Int { rows.filter { $0.after != $0.before && $0.final < $0.original }.count }
    public var raised: Int { rows.filter { $0.final > $0.original + 0.0001 }.count }
    public var lowered: Int { rows.filter { $0.final < $0.original - 0.0001 }.count }

    /// The curve to save on the test.
    public func saved(method: TestCurve.Method, targetMean: Double? = nil, targetSD: Double? = nil, targetCounts: [Int]? = nil,
                      scale: GradingScale? = nil, neverDown: Bool, capAt100: Bool = true) -> TestCurve {
        TestCurve(method: method, targetMean: targetMean, targetSD: targetSD, targetCounts: targetCounts, scale: scale, neverDown: neverDown,
                  capAt100: capAt100, original: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.original) }),
                  final: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.final) }))
    }

    /// The summary of a saved curve, worked out again from what it stored.
    public init(saved curve: TestCurve, scale: GradingScale) {
        let ids = curve.original.keys.sorted { (curve.original[$0] ?? 0) > (curve.original[$1] ?? 0) }
        self.init(ids.map { ($0, curve.original[$0] ?? 0) }, curved: ids.map { curve.final[$0] ?? curve.original[$0] ?? 0 }, neverDown: false, scale: scale)
    }
}
