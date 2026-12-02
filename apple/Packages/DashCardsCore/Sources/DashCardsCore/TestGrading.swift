// Grading paper tests: the pure rules behind the grading screens (anonymous
// order, rubric levels, scoring a changed bubble, averages, the CSV export).
// The model itself is in PaperTests.swift.

import Foundation

// MARK: Anonymous order

/// Students in a shuffled but stable order, so grading doesn't follow the
/// roster (or the teacher's expectations of who's who).
///
/// Each student is ranked by a hash of the seed and their enrollment id. While
/// grading, the seed is the test, class and question: each question has its own
/// order and numbers (stable while going back and forth on it, on every device
/// and launch), so a number never becomes a student the teacher gets to know.
/// Adding a student slots them in without reshuffling everyone else.
public enum AnonymousOrder {
    public static func seed(test: UUID, class classId: UUID) -> UUID { xor(test, classId) }

    /// The seed for grading a test across its whole course (every class's students shuffled together).
    /// Grading one class uses the same order, filtered, so moving between the two keeps everyone's place.
    public static func seed(test: UUID, course courseId: UUID) -> UUID { xor(test, courseId) }

    /// The seed for one question across the course.
    public static func seed(test: UUID, course courseId: UUID, item: UUID) -> UUID { xor(seed(test: test, course: courseId), item) }

    /// Shuffled, then numbered 1…n in that order.
    public static func numbered<T>(_ items: [T], seed: UUID, id: (T) -> UUID) -> (order: [T], number: [UUID: Int]) {
        let o = order(items, seed: seed, id: id)
        return (o, Dictionary(o.enumerated().map { (id($1), $0 + 1) }, uniquingKeysWith: { a, _ in a }))
    }

    /// The seed for one question: while names are hidden, every question gets its own order and
    /// numbers, so "Student 13" on one question isn't "Student 13" on the next.
    public static func seed(test: UUID, class classId: UUID, item: UUID) -> UUID {
        xor(seed(test: test, class: classId), item)
    }

    static func xor(_ x: UUID, _ y: UUID) -> UUID {
        var a = x.uuid, b = y.uuid
        var out = [UInt8](repeating: 0, count: 16)
        withUnsafeBytes(of: &a) { ab in withUnsafeBytes(of: &b) { bb in for i in 0..<16 { out[i] = ab[i] ^ bb[i] } } }
        return UUID(uuid: (out[0], out[1], out[2], out[3], out[4], out[5], out[6], out[7],
                           out[8], out[9], out[10], out[11], out[12], out[13], out[14], out[15]))
    }

    public static func order<T>(_ items: [T], seed: UUID, id: (T) -> UUID) -> [T] {
        items.map { (rank(id($0), seed: seed), id($0).uuidString, $0) }
            .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            .map(\.2)
    }

    /// FNV-1a over the seed's and the id's bytes (Swift's Hasher is randomized per launch, so it can't be used).
    static func rank(_ id: UUID, seed: UUID) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        var s = seed.uuid, i = id.uuid
        for bytes in [withUnsafeBytes(of: &s) { Array($0) }, withUnsafeBytes(of: &i) { Array($0) }] {
            for b in bytes {
                h ^= UInt64(b)
                h = h &* 0x100_0000_01b3
            }
        }
        // FNV's low bits mix poorly for similar inputs; finish with a splitmix step.
        h ^= h >> 30; h = h &* 0xbf58_476d_1ce4_e5b9
        h ^= h >> 27; h = h &* 0x94d0_49bb_1331_11eb
        return h ^ (h >> 31)
    }
}

// MARK: Rubrics

extension RubricCriterion {
    /// The level names, trimmed, without blanks.
    public var levelNames: [String] {
        levels.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Points for each level, lowest first. Named levels are spread evenly over
    /// 0…maxPoints; without names, every whole point from 0 (plus maxPoints if it's fractional).
    public var levelPoints: [Double] {
        let names = levelNames
        if names.count == 1 { return [maxPoints] }
        if names.count > 1 {
            return names.indices.map { i in (maxPoints * Double(i) / Double(names.count - 1) * 100).rounded() / 100 }
        }
        guard maxPoints > 0 else { return [0] }
        var pts = Array(stride(from: 0.0, through: maxPoints, by: 1))
        if pts.last != maxPoints { pts.append(maxPoints) }
        return pts
    }

    /// The label for level `i`: its name, or its points.
    public func levelLabel(_ i: Int) -> String {
        let names = levelNames
        return i < names.count ? names[i] : formatPoints(levelPoints[i])
    }

    /// The level that awards exactly `points`, if any.
    public func level(for points: Double?) -> Int? {
        guard let points else { return nil }
        return levelPoints.firstIndex { abs($0 - points) < 0.001 }
    }
}

extension TestItem {
    /// Each criterion's max points summed (the item's points when it has a rubric).
    public var rubricTotal: Double { rubric.reduce(0) { $0 + $1.maxPoints } }
}

// MARK: Scoring

extension ItemResponse {
    /// The teacher confirms or changes a bubble: scored again against the key.
    public mutating func choose(_ choice: Int?, on item: TestItem) {
        self.choice = choice
        needsReview = false
        points = choice != nil && choice == item.correct ? item.points : 0
    }

    /// Score one rubric criterion (nil clears it). The item's points are the
    /// criteria's sum once every criterion has a score, and ungraded until then.
    public mutating func score(_ criterion: UUID, _ value: Double?, on item: TestItem) {
        rubricPoints[criterion] = value
        let scored = item.rubric.compactMap { rubricPoints[$0.id] }
        points = scored.count == item.rubric.count ? scored.reduce(0, +) : nil
    }

    /// Full marks or zero for every criterion (or the whole item without a rubric).
    public mutating func scoreAll(full: Bool, on item: TestItem) {
        if item.rubric.isEmpty {
            points = full ? item.points : 0
        } else {
            for c in item.rubric { rubricPoints[c.id] = full ? c.maxPoints : 0 }
            points = full ? item.rubricTotal : 0
        }
    }

    /// Sum of the rubric scores given so far.
    public var rubricSoFar: Double { rubricPoints.values.reduce(0, +) }
}

// MARK: Suggestions

/// Comparing a written answer (as handwriting recognition read it) with the
/// answers the teacher accepts. Only ever a suggestion: the teacher still clicks.
public enum AnswerMatch {
    /// Lowercased letters and digits only, accents folded: "Cross-Division." → "crossdivision".
    public static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// Whether any reading matches any accepted answer: exactly once normalized,
    /// or one letter off for answers of six letters or more.
    public static func matches(_ readings: [String], accepted: [String]) -> Bool {
        let keys = accepted.map(normalize).filter { !$0.isEmpty }
        for r in readings.map(normalize) where !r.isEmpty {
            for k in keys {
                if r == k { return true }
                if k.count >= 6, abs(r.count - k.count) <= 1, distance(r, k) <= 1 { return true }
            }
        }
        return false
    }

    /// Levenshtein distance.
    public static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

// MARK: Results

/// One student's line in the results: who they are and what they've handed in.
public struct ResultRow: Sendable {
    public var name: String
    public var card: Int
    public var submission: TestSubmission?
    /// How their results sheet is printed (large print, OpenDyslexic): the same as their test.
    public var printStyle: StudentPrintStyle
    /// Their grade on the teacher's scale (after any curve), once fully graded.
    public var grade: String?
    /// Their percent after a curve, if they were curved.
    public var curvedPercent: Double?
    /// Their class, when results cover several classes (a column in the CSV, on their results sheet).
    public var className: String?

    public init(name: String, card: Int, submission: TestSubmission?, printStyle: StudentPrintStyle = .standard,
                grade: String? = nil, curvedPercent: Double? = nil, className: String? = nil) {
        self.className = className
        self.name = name
        self.card = card
        self.submission = submission
        self.printStyle = printStyle
        self.grade = grade
        self.curvedPercent = curvedPercent
    }
}

public enum TestResults {
    /// How many students have a score for this question.
    public static func gradedCount(_ item: TestItem, in subs: [TestSubmission]) -> Int {
        subs.filter { $0.responses[item.id]?.points != nil }.count
    }

    /// Average points on one question, over the students who have a score for it.
    public static func average(_ item: TestItem, in subs: [TestSubmission]) -> Double? {
        let pts = subs.compactMap { $0.responses[item.id]?.points }
        return pts.isEmpty ? nil : pts.reduce(0, +) / Double(pts.count)
    }

    /// Average total over students who have handed something in.
    public static func classAverage(_ test: PaperTest, in subs: [TestSubmission]) -> Double? {
        let started = subs.filter { s in s.responses.values.contains { $0.points != nil } }
        return started.isEmpty ? nil : started.reduce(0) { $0 + $1.score(on: test).points } / Double(started.count)
    }

    /// Things to look at again: flagged answers and bubbles the scanner wasn't sure of.
    public static func flagCount(_ s: TestSubmission?) -> Int {
        s?.responses.values.filter { $0.flagged || $0.needsReview }.count ?? 0
    }

    /// Questions without a score yet.
    public static func leftToGrade(_ test: PaperTest, _ s: TestSubmission?) -> Int {
        test.items.filter { s?.responses[$0.id]?.points == nil }.count
    }

    /// A student's percent, if every question has a score (the grades and statistics only count finished tests).
    public static func percent(_ test: PaperTest, _ s: TestSubmission?) -> Double? {
        guard let s, test.totalPoints > 0 else { return nil }
        let sc = s.score(on: test)
        return sc.graded ? sc.points / test.totalPoints * 100 : nil
    }

    /// Every fully graded student's percent, by enrollment.
    public static func percents(_ test: PaperTest, in subs: [TestSubmission]) -> [(id: UUID, percent: Double)] {
        subs.compactMap { s in percent(test, s).map { (s.enrollmentId, $0) } }
    }

    /// A student's curved percent, if the class was curved and their score hasn't changed since.
    public static func curvedPercent(_ test: PaperTest, _ s: TestSubmission?, curve: TestCurve?) -> Double? {
        guard let s, let curve, let p = percent(test, s), let o = curve.original[s.enrollmentId], abs(o - p) < 0.0001 else { return nil }
        return curve.final[s.enrollmentId]
    }

    /// A student's grade as it stands: curved if the class was curved, else their own percent.
    public static func finalPercent(_ test: PaperTest, _ s: TestSubmission?, curve: TestCurve?) -> Double? {
        curvedPercent(test, s, curve: curve) ?? percent(test, s)
    }

    /// A student's curved percent under the curve that applies to them (their class's own, else the course's).
    public static func curvedPercent(_ test: PaperTest, _ s: TestSubmission?) -> Double? {
        guard let s else { return nil }
        return curvedPercent(test, s, curve: test.curve(forClass: s.classId)?.curve)
    }

    /// A student's grade as it stands, under the curve that applies to them.
    public static func finalPercent(_ test: PaperTest, _ s: TestSubmission?) -> Double? {
        curvedPercent(test, s) ?? percent(test, s)
    }

    /// One row per student, a column per question, then the total and percent; with a scale, the grade;
    /// with a curve, the curved percent and grade too (each row's curved percent from `curve`).
    public static func csv(_ test: PaperTest, rows: [ResultRow], scale: GradingScale? = nil, curve: TestCurve?) -> String {
        csv(test, rows: rows.map { r in
            var r = r
            r.curvedPercent = curvedPercent(test, r.submission, curve: curve)
            return r
        }, scale: scale, curved: curve != nil)
    }

    /// One row per student (with a Class column when any row has a class), a column per question, then the
    /// total and percent; with a scale, the grade; when `curved`, each row's curved percent and grade.
    public static func csv(_ test: PaperTest, rows: [ResultRow], scale: GradingScale? = nil, curved: Bool = false) -> String {
        let total = test.totalPoints
        let classes = rows.contains { $0.className != nil }
        var head = ["Student"] + (classes ? ["Class"] : []) + ["Card"] + test.items.indices.map { "Q\($0 + 1) (\(formatPoints(test.items[$0].points)))" }
            + ["Total (\(formatPoints(total)))", "Percent", "Fully graded"]
        if scale != nil { head.append("Grade") }
        if curved { head += ["Curved percent", "Curved grade"] }
        var lines = [head.map(csvField).joined(separator: ",")]
        for r in rows {
            var cells = [r.name] + (classes ? [r.className ?? ""] : []) + ["\(r.card)"]
            cells += test.items.map { item in r.submission?.responses[item.id]?.points.map(formatPoints) ?? "" }
            if let s = r.submission {
                let sc = s.score(on: test)
                cells += [formatPoints(sc.points), total > 0 ? formatPoints((sc.points / total * 1000).rounded() / 10) : "", sc.graded ? "yes" : "no"]
            } else {
                cells += ["", "", "no"]
            }
            if let scale { cells.append(percent(test, r.submission).map { scale.label(for: $0) } ?? "") }
            if curved {
                let c = r.curvedPercent
                cells.append(c.map { formatPoints(($0 * 10).rounded() / 10) } ?? "")
                cells.append(c.flatMap { c in scale.map { $0.label(for: c) } } ?? "")
            }
            lines.append(cells.map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func csvField(_ s: String) -> String {
        // Quote anything a spreadsheet could misread, and neutralise formulas.
        var v = s
        if let f = v.first, "=+-@".contains(f), Double(v) == nil { v = "'" + v }
        return v.contains { ",\"\n\r".contains($0) } || v != s ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
    }
}

/// "2", "2.5", "0.25": points without trailing zeros.
public func formatPoints(_ d: Double) -> String {
    let r = (d * 100).rounded() / 100
    return r == r.rounded() ? String(Int(r)) : String(format: "%g", r)
}
