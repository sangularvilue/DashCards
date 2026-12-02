import XCTest
@testable import DashCardsCore

final class TestAnalysisTests: XCTestCase {
    private func student(_ pts: [Double], choices: [Int?]? = nil, total possible: Double? = nil) -> TestAnalysis.Student {
        let t = pts.reduce(0, +)
        return .init(id: UUID(), points: pts, choices: choices ?? pts.map { _ in nil }, total: t, percent: t / (possible ?? Double(pts.count)) * 100)
    }

    private func shortItems(_ n: Int, topics: [[String]] = []) -> [TestItem] {
        (0..<n).map { TestItem(kind: .shortAnswer, prompt: "Q\($0 + 1)", topics: topics.indices.contains($0) ? topics[$0] : []) }
    }

    // 1 1 1 / 1 1 0 / 1 0 0 / 0 0 0: a perfect Guttman pattern, worked by hand.
    func testDifficultyDiscriminationAndAlphaByHand() {
        let rows = [[1.0, 1, 1], [1, 1, 0], [1, 0, 0], [0, 0, 0]].map { student($0) }
        let a = TestAnalysis(items: shortItems(3), students: rows)
        XCTAssertEqual(a.items.map(\.difficulty), [0.75, 0.5, 0.25])
        // Item 1 against the rest (2, 1, 0, 0): r = 0.75 / √(0.75 · 2.75).
        XCTAssertEqual(a.items[0].discrimination!, 0.75 / (0.75 * 2.75).squareRoot(), accuracy: 1e-12)
        // Middle item: col 1,1,0,0 against rest 2,1,1,0.
        XCTAssertEqual(a.items[1].discrimination!, TestAnalysis.correlation([1, 1, 0, 0], [2, 1, 1, 0])!, accuracy: 1e-12)
        // 27% of 4 rounds to 1: the top student minus the bottom one.
        XCTAssertEqual(a.groupSize, 1)
        XCTAssertEqual(a.items.map(\.upperLower), [1, 1, 1])
        // Item variances 0.1875 + 0.25 + 0.1875 = 0.625, total variance 1.25: α = 3/2 · (1 − 0.5) = 0.75.
        XCTAssertEqual(a.alpha!, 0.75, accuracy: 1e-12)
        XCTAssertEqual(TestAnalysis.alphaWord(0.75), "acceptable")
        XCTAssertEqual(TestAnalysis.alphaWord(0.81), "good")
    }

    func testAlphaIsKR20ForZeroOne() {
        let m: [[Double]] = [[1, 0, 1, 1], [0, 0, 1, 0], [1, 1, 1, 1], [0, 1, 0, 0], [1, 1, 1, 0]]
        let k = 4.0
        let pq = (0..<4).reduce(0.0) { acc, j in let p = m.map { $0[j] }.reduce(0, +) / 5; return acc + p * (1 - p) }
        let totals = m.map { $0.reduce(0, +) }
        let mt = totals.reduce(0, +) / 5
        let vt = totals.reduce(0) { $0 + ($1 - mt) * ($1 - mt) } / 5
        XCTAssertEqual(TestAnalysis.cronbachAlpha(m)!, k / (k - 1) * (1 - pq / vt), accuracy: 1e-12)
    }

    func testRubricItemsUsePointsAndFractions() {
        let essay = TestItem(kind: .essay, prompt: "Essay", rubric: [RubricCriterion(name: "A", maxPoints: 4), RubricCriterion(name: "B", maxPoints: 6)])
        let a = TestAnalysis(items: [essay, TestItem(kind: .shortAnswer, prompt: "s")],
                             students: [student([5, 1], total: 11), student([10, 0], total: 11), student([0, 1], total: 11)])
        XCTAssertEqual(a.matrix.map { $0[0] }, [0.5, 1, 0])
        XCTAssertEqual(a.items[0].difficulty, 0.5, accuracy: 1e-12)
    }

    func testZeroVarianceAndNegativeFlags() {
        // Q1 everyone right, Q2 nobody, Q3 only the weakest students get it.
        let rows = [[1.0, 0, 0, 1, 1], [1, 0, 0, 1, 1], [1, 0, 1, 0, 1], [1, 0, 1, 0, 0]].map { student($0) }
        let a = TestAnalysis(items: shortItems(5), students: rows)
        XCTAssertNil(a.items[0].discrimination)
        XCTAssertEqual(a.items[0].flags, [.everyoneRight])
        XCTAssertNil(a.items[1].discrimination)
        XCTAssertEqual(a.items[1].flags, [.everyoneWrong])
        XCTAssertLessThan(a.items[2].discrimination!, 0)
        XCTAssertTrue(a.items[2].flags.contains(.negativeDiscrimination))
    }

    func testDistractors() {
        // Key A. The top two (by the other questions) pick C; the bottom two pick B.
        let mc = TestItem(kind: .multipleChoice, prompt: "MC", options: ["a", "b", "c", "d"], correct: 0)
        let items = [mc] + shortItems(3)
        let data: [(Int?, [Double])] = [
            (2, [1, 1, 1]), (2, [1, 1, 1]), (0, [1, 1, 0]), (0, [1, 0, 1]),
            (0, [1, 0, 0]), (nil, [0, 1, 0]), (1, [0, 0, 0]), (1, [0, 0, 0]),
        ]
        let rows = data.map { c, rest in student([c == 0 ? 1 : 0] + rest, choices: [c, nil, nil, nil]) }
        let a = TestAnalysis(items: items, students: rows)
        XCTAssertEqual(a.groupSize, 2)
        let opts = a.items[0].options
        XCTAssertEqual(opts.map(\.option), [0, 1, 2, 3, nil])
        XCTAssertEqual(opts.map(\.all), [3, 2, 2, 0, 1])
        XCTAssertEqual(opts[0].isKey, true)
        XCTAssertEqual(opts[2].upper, 2)
        XCTAssertEqual(opts[2].lower, 0)
        XCTAssertEqual(opts[1].lower, 2)
        XCTAssertTrue(a.items[0].flags.contains(.distractorDrawsTopGroup(option: 2)))
        XCTAssertFalse(a.items[0].flags.contains(.distractorDrawsTopGroup(option: 1)))
        XCTAssertFalse(a.items[0].flags.contains { if case .distractorBeatsKey = $0 { true } else { false } })

        // Now more choose C than the key.
        var rows2 = rows
        rows2[6] = student([0, 0, 0, 0], choices: [2, nil, nil, nil])
        rows2[7] = student([0, 0, 0, 0], choices: [2, nil, nil, nil])
        let b = TestAnalysis(items: items, students: rows2)
        XCTAssertTrue(b.items[0].flags.contains(.distractorBeatsKey(option: 2)))
    }

    func testTopics() {
        let items = shortItems(3, topics: [["Division"], ["Division", "Definition"], ["Definition"]])
        let a = TestAnalysis(items: items, students: [student([1, 0, 1]), student([1, 1, 0])])
        XCTAssertEqual(a.topics.map(\.name), ["Division", "Definition"])
        XCTAssertEqual(a.topics[0].items, [0, 1])
        XCTAssertEqual(a.topics[0].mean, 0.75, accuracy: 1e-12)
        XCTAssertEqual(a.topics[1].mean, 0.5, accuracy: 1e-12)
    }

    // MARK: Eigen and PCA

    func testJacobi2x2() {
        let (values, vectors) = TestAnalysis.symmetricEigen([[2, 1], [1, 2]])
        XCTAssertEqual(values[0], 3, accuracy: 1e-12)
        XCTAssertEqual(values[1], 1, accuracy: 1e-12)
        XCTAssertEqual(abs(vectors[0][0]), 1 / 2.0.squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(vectors[0][0] * vectors[0][1], 0.5, accuracy: 1e-12)
        XCTAssertEqual(vectors[1][0] * vectors[1][1], -0.5, accuracy: 1e-12)
    }

    func testJacobi3x3() {
        // Block diagonal: 2, and [[3,4],[4,9]] with eigenvalues 11 and 1.
        let m: [[Double]] = [[2, 0, 0], [0, 3, 4], [0, 4, 9]]
        let (values, vectors) = TestAnalysis.symmetricEigen(m)
        XCTAssertEqual(values[0], 11, accuracy: 1e-10)
        XCTAssertEqual(values[1], 2, accuracy: 1e-10)
        XCTAssertEqual(values[2], 1, accuracy: 1e-10)
        for (l, v) in zip(values, vectors) {
            for i in 0..<3 {
                XCTAssertEqual((0..<3).reduce(0) { $0 + m[i][$1] * v[$1] }, l * v[i], accuracy: 1e-10)
            }
            XCTAssertEqual(v.reduce(0) { $0 + $1 * $1 }, 1, accuracy: 1e-10)
        }
        // A dense one: check A·v = λ·v and orthogonality.
        let d: [[Double]] = [[4, 1, -2, 2], [1, 2, 0, 1], [-2, 0, 3, -2], [2, 1, -2, -1]]
        let (dv, dvec) = TestAnalysis.symmetricEigen(d)
        XCTAssertEqual(dv.reduce(0, +), 8, accuracy: 1e-10) // the trace
        for (l, v) in zip(dv, dvec) {
            for i in 0..<4 { XCTAssertEqual((0..<4).reduce(0) { $0 + d[i][$1] * v[$1] }, l * v[i], accuracy: 1e-9) }
        }
        XCTAssertEqual(zip(dvec[0], dvec[1]).reduce(0) { $0 + $1.0 * $1.1 }, 0, accuracy: 1e-10)
    }

    func testPCATwoItemsKnownCase() {
        // Two questions with correlation r: the correlation matrix [[1,r],[r,1]] has eigenvalues 1 ± r.
        let x: [[Double]] = [[0, 0], [0, 1], [1, 0], [1, 1], [1, 1], [0, 0]]
        let r = TestAnalysis.correlation(x.map { $0[0] }, x.map { $0[1] })!
        let p = TestAnalysis.pca(x, totals: x.map { $0.reduce(0, +) })!
        XCTAssertEqual(p.explained[0], (1 + r) / 2, accuracy: 1e-12)
        XCTAssertEqual(p.explained[1], (1 - r) / 2, accuracy: 1e-12)
        XCTAssertEqual(p.loadings[0][0], ((1 + r) / 2).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(p.loadings[0][1], ((1 + r) / 2).squareRoot(), accuracy: 1e-12)
        // Axis 1 rises with the total.
        XCTAssertGreaterThan(TestAnalysis.correlation(p.scores.map { $0[0] }, x.map { $0.reduce(0, +) })!, 0)
    }

    func testPCADropsConstantItemsAndSignsAreDeterministic() {
        let x: [[Double]] = [[1, 1, 0, 1, 0.5], [1, 0, 0, 1, 1], [1, 1, 1, 0, 0], [1, 0, 1, 0, 0.5], [1, 1, 1, 1, 1], [1, 0, 0, 0, 0]]
        let totals = x.map { $0.reduce(0, +) }
        let p = TestAnalysis.pca(x, totals: totals)!
        XCTAssertEqual(p.items, [1, 2, 3, 4])
        XCTAssertEqual(p.explained.reduce(0, +), p.explained.reduce(0, +))
        XCTAssertLessThanOrEqual(p.explained.reduce(0, +), 1 + 1e-12)
        XCTAssertEqual(p.explained, p.explained.sorted(by: >))
        // Same students in reverse order: same scores for each student, same loadings.
        let q = TestAnalysis.pca(x.reversed(), totals: totals.reversed())!
        for c in p.explained.indices {
            XCTAssertEqual(p.loadings[c], q.loadings[c].map { $0 }, accuracy: 1e-9)
            XCTAssertEqual(p.scores.map { $0[c] }, q.scores.reversed().map { $0[c] }, accuracy: 1e-9)
        }
        // Later axes: their biggest loading is positive.
        for c in 1..<p.loadings.count {
            XCTAssertGreaterThan(p.loadings[c].max { abs($0) < abs($1) }!, 0)
        }
    }

    // MARK: Groups

    func testKMeansAndSilhouette() {
        let x: [[Double]] = [[0, 0], [0.1, 0], [0, 0.2], [5, 5], [5.1, 4.9], [4.8, 5], [10, 0], [10.2, 0.1]]
        let a = TestAnalysis.kMeans(x, k: 3)
        XCTAssertEqual(a, [0, 0, 0, 1, 1, 1, 2, 2])
        XCTAssertEqual(TestAnalysis.kMeans(x, k: 3), a)
        XCTAssertGreaterThan(TestAnalysis.silhouette(x, a), 0.9)
        XCTAssertLessThan(TestAnalysis.silhouette(x, [0, 1, 0, 1, 0, 1, 0, 1]), 0.2)
    }

    /// A class with planted structure: strong all round, weak on topic X, weak on topic Y.
    static func plantedClass(seed: UInt64 = 7) -> (items: [TestItem], students: [TestAnalysis.Student], truth: [Int]) {
        var rng = TestAnalysis.SplitMix64(state: seed)
        func u() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        let topics = ["Division", "Definition", "Fallacies"]
        let items = (0..<18).map { TestItem(kind: .multipleChoice, prompt: "Q\($0 + 1)", options: ["a", "b", "c", "d"], correct: 0, topics: [topics[$0 / 6]]) }
        var students = [TestAnalysis.Student](), truth = [Int]()
        let sizes = [10, 8, 8]
        for (g, size) in sizes.enumerated() {
            for _ in 0..<size {
                let ability = 0.75 + 0.15 * u()
                let pts = items.indices.map { j -> Double in
                    var p = ability
                    if g == 1 && j / 6 == 0 { p = 0.2 }
                    if g == 2 && j / 6 == 1 { p = 0.2 }
                    return u() < p ? 1 : 0
                }
                let t = pts.reduce(0, +)
                students.append(.init(id: UUID(), points: pts, choices: pts.map { $0 == 1 ? 0 : 1 }, total: t, percent: t / 18 * 100))
                truth.append(g)
            }
        }
        return (items, students, truth)
    }

    func testPlantedGroupsAreRecovered() {
        let (items, students, truth) = Self.plantedClass()
        let a = TestAnalysis(items: items, students: students)
        XCTAssertNotNil(a.pca)
        XCTAssertEqual(a.bestK, 3)
        let c = a.bestClustering!
        // Each found group is mostly one planted group.
        var agree = 0
        for g in c.groups {
            let counts = Dictionary(grouping: g.members, by: { truth[$0] }).mapValues(\.count)
            agree += counts.values.max() ?? 0
        }
        XCTAssertGreaterThanOrEqual(Double(agree) / Double(students.count), 0.9)
        // The group that's weak on Division names Division questions as its hang-ups.
        let divisionGroup = c.groups.max { a, b in
            a.members.filter { truth[$0] == 1 }.count < b.members.filter { truth[$0] == 1 }.count
        }!
        XCTAssertTrue(divisionGroup.weaker.prefix(4).allSatisfy { $0.item < 6 })
        // Deterministic.
        XCTAssertEqual(TestAnalysis(items: items, students: students).bestClustering, c)
    }

    func testFromSubmissionsSkipsUngradedAndCSV() {
        let course = UUID()
        let items = [TestItem(kind: .multipleChoice, prompt: "Pick, \"one\"", options: ["a", "b"], correct: 1), TestItem(kind: .shortAnswer, prompt: "Why", points: 2)]
        let test = PaperTest(courseId: course, name: "T", items: items)
        func sub(_ c: Int?, _ p2: Double?) -> TestSubmission {
            var s = TestSubmission(testId: test.id, classId: UUID(), enrollmentId: UUID())
            var r = ItemResponse(choice: c, points: c == 1 ? 1 : 0)
            r.choice = c
            s.responses[items[0].id] = r
            s.responses[items[1].id] = ItemResponse(points: p2)
            return s
        }
        let a = TestAnalysis(test: test, submissions: [sub(1, 2), sub(0, 1), sub(1, nil), sub(1, 0)])
        XCTAssertEqual(a.students.count, 3)
        XCTAssertEqual(a.leftOut, 1)
        XCTAssertEqual(a.students[1].percent, 100.0 / 3, accuracy: 1e-9)
        let csv = a.csv(test: test)
        XCTAssertTrue(csv.hasPrefix("Question,Kind"))
        XCTAssertTrue(csv.contains("\"Pick, \"\"one\"\"\""))
        XCTAssertTrue(csv.contains("B* 2 / 0 / 0"))
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
