// Item analysis for one class's graded paper test: how hard each question was, how well it
// told stronger students from weaker ones, how reliable the test was as a whole, what wrong
// answers drew people, how each topic went, and (with a principal component analysis and
// k-means) whether the class falls into groups that stumbled on different things.
//
// Pure arithmetic on a students × questions matrix, no UI. Only students whose every
// question has a score are included.
//
// Choices, stated once:
// - A student's score on a question is a fraction 0…1: points / the question's points (an
//   essay's points are its rubric total).
// - Difficulty p is the mean fraction ("% right" for a bubble).
// - Discrimination is the corrected item–total correlation: the Pearson correlation of the
//   question's score with the total of the *other* questions (points), so a question isn't
//   correlated with itself. For a 0/1 question this is the point-biserial. A second readout,
//   the upper–lower index, is the top 27%'s mean fraction minus the bottom 27%'s (by total).
// - Reliability is Cronbach's alpha on points, with population variances (for 0/1 questions
//   this is exactly KR-20).
// - The PCA standardizes each question (centre, divide by its SD; questions everyone got the
//   same are dropped), i.e. it diagonalizes the correlation matrix, so a 10-point essay
//   doesn't outweigh everything else just by its size. Eigenvectors come from a cyclic
//   Jacobi iteration. Signs: axis 1 is flipped to rise with the total score; later axes so
//   their biggest loading is positive.
// - Groups are k-means on the first two PC scores (the third is mostly noise in a class of
//   25, and blurred planted groups in testing), k = 2…4, k-means++ seeded from a
//   fixed RNG with several restarts, k picked by the mean silhouette.

import Foundation

public struct TestAnalysis: Sendable {
    // MARK: Results

    public struct Student: Sendable, Hashable {
        public var id: UUID
        /// Points earned on each question, in test order.
        public var points: [Double]
        /// The bubble chosen on each question (nil: blank, or not a bubble).
        public var choices: [Int?]
        public var total: Double
        public var percent: Double
        /// Their class, when the analysis covers several.
        public var classId: UUID?

        public init(id: UUID, points: [Double], choices: [Int?], total: Double, percent: Double, classId: UUID? = nil) {
            self.id = id
            self.points = points
            self.choices = choices
            self.total = total
            self.percent = percent
            self.classId = classId
        }
    }

    /// How one class did, when the analysis covers a course.
    public struct ClassFacet: Sendable, Hashable, Identifiable {
        public var id: UUID { classId }
        public var classId: UUID
        /// Indices into `students`.
        public var members: [Int]
        public var meanPercent: Double
        /// Population SD of its members' percents.
        public var sd: Double
        /// Mean fraction 0…1 on each question, in test order.
        public var itemMeans: [Double]
    }

    /// A question the classes did differently on: the lowest and highest class means (0…1).
    public struct ClassGap: Sendable, Hashable {
        public var item: Int
        public var lowest: UUID
        public var lowestMean: Double
        public var highest: UUID
        public var highestMean: Double
        public var range: Double { highestMean - lowestMean }
    }

    /// One option of a bubbled question: how many chose it, overall and in the top and bottom groups.
    public struct OptionCount: Sendable, Hashable {
        /// The option's index; nil is "left blank".
        public var option: Int?
        public var isKey: Bool
        public var all: Int
        public var upper: Int
        public var lower: Int
    }

    public enum Flag: Sendable, Hashable {
        /// Everyone got full marks: it can't tell anyone apart.
        case everyoneRight
        /// Nobody scored anything on it.
        case everyoneWrong
        /// Stronger students did worse on it than weaker ones: check the key or the wording.
        case negativeDiscrimination
        /// It barely tells stronger from weaker students (corrected r below 0.2).
        case weakDiscrimination
        /// A wrong option drew more of the top group than of the bottom: possible miskey or ambiguity.
        case distractorDrawsTopGroup(option: Int)
        /// A wrong option was chosen by more students than the key.
        case distractorBeatsKey(option: Int)

        public var text: String {
            switch self {
            case .everyoneRight: "Everyone got it right"
            case .everyoneWrong: "Nobody got it right"
            case .negativeDiscrimination: "Strong students did worse: check the key or wording"
            case .weakDiscrimination: "Barely tells stronger from weaker students"
            case .distractorDrawsTopGroup(let o): "Wrong answer \(Self.letter(o)) drew more of the top group than the bottom"
            case .distractorBeatsKey(let o): "More chose wrong answer \(Self.letter(o)) than the key"
            }
        }

        /// "!" for flags worth a look at the question itself, "·" for the rest.
        public var isWarning: Bool {
            switch self {
            case .negativeDiscrimination, .distractorDrawsTopGroup, .distractorBeatsKey: true
            default: false
            }
        }

        static func letter(_ o: Int) -> String { String(UnicodeScalar(UInt8(65 + min(max(o, 0), 25)))) }
    }

    public struct ItemStats: Sendable, Hashable, Identifiable {
        public var id: UUID { itemId }
        /// Position in the test, 0-based.
        public var index: Int
        public var itemId: UUID
        /// Mean fraction 0…1.
        public var difficulty: Double
        /// Standard deviation of the fraction (population).
        public var sd: Double
        /// Corrected item–total correlation; nil when the question or the rest of the test has no spread.
        public var discrimination: Double?
        /// Upper 27% mean fraction minus lower 27%; nil with fewer than 4 students.
        public var upperLower: Double?
        /// Bubbled questions only: the key, each option, then blanks (when there are any).
        public var options: [OptionCount]
        public var flags: [Flag]
    }

    public struct TopicStats: Sendable, Hashable, Identifiable {
        public var id: String { name }
        public var name: String
        /// Indices of its questions.
        public var items: [Int]
        /// Points earned / points possible on its questions, over everyone.
        public var mean: Double
    }

    /// How one group did on one question, against everyone else.
    public struct ItemDiff: Sendable, Hashable {
        public var item: Int
        /// The group's mean fraction, and everyone else's.
        public var group: Double
        public var rest: Double
        public var diff: Double { group - rest }
    }

    /// One student-group found in the PCA scores.
    public struct Group: Sendable, Hashable, Identifiable {
        public var id: Int { index }
        /// 0 = A (highest mean), 1 = B, …
        public var index: Int
        public var letter: String { Flag.letter(index) }
        /// Indices into `students`.
        public var members: [Int]
        /// Mean percent of its members.
        public var meanPercent: Double
        /// Questions this group did notably worse on than everyone else, biggest gap first.
        public var weaker: [ItemDiff]
        /// Questions it did notably better on.
        public var stronger: [ItemDiff]
    }

    public struct Clustering: Sendable, Hashable {
        public var k: Int
        /// Mean silhouette, −1…1: above about 0.5 the groups are distinct, below 0.25 hardly there.
        public var silhouette: Double
        /// Group of each student (index into `groups`).
        public var assignment: [Int]
        public var groups: [Group]
    }

    public struct PCA: Sendable, Hashable {
        /// Questions used (those with any spread), as test indices.
        public var items: [Int]
        /// Variance each component explains, as a share of all variance, largest first (up to 3).
        public var explained: [Double]
        /// Each student's score on each component: scores[student][component].
        public var scores: [[Double]]
        /// Correlation of each used question with each component: loadings[component][k] for items[k].
        public var loadings: [[Double]]
        /// How the components' signs were fixed, and whether axis 1 is mostly "overall score".
        public var firstIsOverall: Bool
    }

    // MARK: Inputs and outputs

    public let itemIds: [UUID]
    public let itemPoints: [Double]
    public let students: [Student]
    /// Students left out because some question isn't scored yet.
    public let leftOut: Int
    public let items: [ItemStats]
    public let alpha: Double?
    public let topics: [TopicStats]
    public let pca: PCA?
    /// Groups for k = 2, 3, 4 (those that could be made).
    public let clusterings: [Clustering]
    /// The k with the best silhouette.
    public let bestK: Int?
    /// Size of the top (and bottom) group: 27% of the class, at least 1.
    public let groupSize: Int
    /// Each class's results, when students come from more than one (in `classOrder`, then first appearance).
    public let classes: [ClassFacet]
    /// Questions by how far apart the classes' means are, widest first (classes of at least 3 students; empty with one class).
    public let classGaps: [ClassGap]

    /// Fractions, students × questions.
    public var matrix: [[Double]] { students.map { s in zip(s.points, itemPoints).map { $1 > 0 ? min(1, max(0, $0 / $1)) : 0 } } }

    public var bestClustering: Clustering? { clusterings.first { $0.k == bestK } }

    /// Analyse the fully scored submissions of one class, or of a course's classes (ordered by `classOrder`).
    public init(test: PaperTest, submissions: [TestSubmission], classOrder: [UUID] = []) {
        var rows = [Student]()
        var left = 0
        let total = test.totalPoints
        for s in submissions {
            guard s.score(on: test).graded else { left += 1; continue }
            let pts = test.items.map { s.responses[$0.id]?.points ?? 0 }
            let ch = test.items.map { $0.kind.isBubbled ? s.responses[$0.id]?.choice : nil }
            let t = pts.reduce(0, +)
            rows.append(Student(id: s.enrollmentId, points: pts, choices: ch, total: t, percent: total > 0 ? t / total * 100 : 0, classId: s.classId))
        }
        self.init(items: test.items, students: rows, leftOut: left, classOrder: classOrder)
    }

    public init(items testItems: [TestItem], students: [Student], leftOut: Int = 0, classOrder: [UUID] = []) {
        itemIds = testItems.map(\.id)
        itemPoints = testItems.map(\.points)
        self.students = students
        self.leftOut = leftOut
        let n = students.count, k = testItems.count
        let pts = students.map(\.points)
        let frac = students.map { s in zip(s.points, testItems).map { $1.points > 0 ? min(1, max(0, $0 / $1.points)) : 0 } }
        let totals = students.map(\.total)

        // Top and bottom groups by total, ties broken by position for a steady answer.
        let g = max(1, Int((Double(n) * 0.27).rounded()))
        groupSize = g
        let ranked = Array(0..<n).sorted { totals[$0] != totals[$1] ? totals[$0] > totals[$1] : $0 < $1 }
        let upper = n >= 4 ? Set(ranked.prefix(g)) : []
        let lower = n >= 4 ? Set(ranked.suffix(g)) : []

        var stats = [ItemStats]()
        for j in 0..<k {
            let col = frac.map { $0[j] }
            let p = Self.mean(col)
            let sd = Self.sd(col)
            let rest = (0..<n).map { totals[$0] - pts[$0][j] }
            let r = Self.correlation(col, rest)
            let ul: Double? = n >= 4 ? Self.mean(upper.sorted().map { col[$0] }) - Self.mean(lower.sorted().map { col[$0] }) : nil
            let item = testItems[j]
            var options = [OptionCount]()
            var flags = [Flag]()
            if n > 0, sd < 1e-9 {
                if p >= 1 - 1e-9 { flags.append(.everyoneRight) } else if p <= 1e-9 { flags.append(.everyoneWrong) }
            }
            if let r {
                if r < -0.05 { flags.append(.negativeDiscrimination) } else if r < 0.2 { flags.append(.weakDiscrimination) }
            }
            if item.kind.isBubbled, n > 0 {
                let choices = students.map { $0.choices[safe: j] ?? nil }
                func count(_ o: Int?, _ who: Set<Int>?) -> Int {
                    (0..<n).filter { (who == nil || who!.contains($0)) && choices[$0] == o }.count
                }
                for o in item.options.indices {
                    options.append(OptionCount(option: o, isKey: o == item.correct, all: count(o, nil), upper: count(o, upper), lower: count(o, lower)))
                }
                let blanks = count(nil, nil)
                if blanks > 0 { options.append(OptionCount(option: nil, isKey: false, all: blanks, upper: count(nil, upper), lower: count(nil, lower))) }
                if let key = item.correct, let keyCount = options.first(where: { $0.option == key })?.all {
                    // A wrong option drawing at least two of the top group, and more of them than of the bottom.
                    for o in options where !o.isKey && o.option != nil && o.upper >= 2 && o.upper > o.lower {
                        flags.append(.distractorDrawsTopGroup(option: o.option!))
                    }
                    if let worst = options.filter({ !$0.isKey && $0.option != nil }).max(by: { $0.all < $1.all }), worst.all > keyCount {
                        flags.append(.distractorBeatsKey(option: worst.option!))
                    }
                }
            }
            stats.append(ItemStats(index: j, itemId: item.id, difficulty: p, sd: sd, discrimination: r, upperLower: ul, options: options, flags: flags))
        }
        items = stats
        alpha = Self.cronbachAlpha(pts)

        // Topics, in the order they first appear.
        var order = [String](), members = [String: [Int]]()
        for (j, item) in testItems.enumerated() {
            for t in item.topics.map({ $0.trimmingCharacters(in: .whitespaces) }) where !t.isEmpty {
                if members[t] == nil { order.append(t) }
                members[t, default: []].append(j)
            }
        }
        topics = order.map { t in
            let js = members[t]!
            let possible = js.reduce(0.0) { $0 + testItems[$1].points } * Double(n)
            let earned = pts.reduce(0.0) { acc, row in acc + js.reduce(0.0) { $0 + row[$1] } }
            return TopicStats(name: t, items: js, mean: possible > 0 ? earned / possible : 0)
        }

        // Principal components and groups.
        let pca = Self.pca(frac, totals: totals)
        self.pca = pca
        var cl = [Clustering]()
        if let pca, n >= 6 {
            let dims = min(2, pca.explained.count)
            let x = pca.scores.map { Array($0.prefix(dims)) }
            for kk in 2...min(4, n - 2) {
                let a = Self.kMeans(x, k: kk)
                let s = Self.silhouette(x, a)
                cl.append(Self.describe(assignment: a, k: kk, silhouette: s, frac: frac, percents: students.map(\.percent)))
            }
        }
        clusterings = cl
        bestK = cl.max { $0.silhouette != $1.silhouette ? $0.silhouette < $1.silhouette : $0.k > $1.k }?.k

        // Classes, when there's more than one.
        var seen = [UUID](), byClass = [UUID: [Int]]()
        for (i, s) in students.enumerated() {
            guard let c = s.classId else { continue }
            if byClass[c] == nil { seen.append(c) }
            byClass[c, default: []].append(i)
        }
        let rank = Dictionary(classOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = seen.enumerated().sorted { (rank[$0.element] ?? classOrder.count + $0.offset) < (rank[$1.element] ?? classOrder.count + $1.offset) }.map(\.element)
        let facets: [ClassFacet] = ids.count < 2 ? [] : ids.map { c in
            let m = byClass[c] ?? []
            let ps = m.map { students[$0].percent }
            return ClassFacet(classId: c, members: m, meanPercent: Self.mean(ps), sd: Self.sd(ps),
                              itemMeans: (0..<k).map { j in Self.mean(m.map { frac[$0][j] }) })
        }
        classes = facets
        let big = facets.filter { $0.members.count >= 3 }
        classGaps = big.count < 2 ? [] : (0..<k).map { j -> ClassGap in
            let lo = big.min { $0.itemMeans[j] < $1.itemMeans[j] }!
            let hi = big.max { $0.itemMeans[j] < $1.itemMeans[j] }!
            return ClassGap(item: j, lowest: lo.classId, lowestMean: lo.itemMeans[j], highest: hi.classId, highestMean: hi.itemMeans[j])
        }.sorted { $0.range != $1.range ? $0.range > $1.range : $0.item < $1.item }
    }

    // MARK: Plain words

    /// "excellent", "good", …: the usual reading of Cronbach's alpha.
    public static func alphaWord(_ a: Double) -> String {
        switch a {
        case 0.9...: "excellent"
        case 0.8..<0.9: "good"
        case 0.7..<0.8: "acceptable"
        case 0.6..<0.7: "questionable"
        case 0.5..<0.6: "poor"
        default: "low"
        }
    }

    /// The questions that matter most to a component: biggest loadings first, with their sign.
    public func topLoadings(component c: Int, count: Int = 3, minimum: Double = 0.25) -> [(item: Int, loading: Double)] {
        guard let pca, c < pca.loadings.count else { return [] }
        return zip(pca.items, pca.loadings[c]).filter { abs($0.1) >= minimum }
            .sorted { abs($0.1) != abs($1.1) ? abs($0.1) > abs($1.1) : $0.0 < $1.0 }
            .prefix(count).map { ($0.0, $0.1) }
    }

    // MARK: CSV

    /// A row per question: its statistics and, for bubbles, how many chose each option.
    public func csv(test: PaperTest) -> String {
        func q(_ s: String) -> String { s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func f(_ d: Double?, _ places: Int = 2) -> String { d.map { String(format: "%.\(places)f", $0) } ?? "" }
        var lines = ["Question,Kind,Topics,Points,Students,Percent right,Discrimination (item-rest r),Upper-lower index,Options (all / top / bottom),Flags,Prompt"]
        for s in items {
            let item = test.items[s.index]
            let opts = s.options.map { o in
                (o.option.map { Flag.letter($0) } ?? "Blank") + (o.isKey ? "*" : "") + " \(o.all) / \(o.upper) / \(o.lower)"
            }.joined(separator: "; ")
            lines.append([
                "\(s.index + 1)", item.kind.name, item.topics.joined(separator: "; "), formatPoints(item.points), "\(students.count)",
                f(s.difficulty * 100, 1), f(s.discrimination), f(s.upperLower), opts, s.flags.map(\.text).joined(separator: "; "), RichText.plain(item.prompt),
            ].map(q).joined(separator: ","))
        }
        lines.append("")
        lines.append("Cronbach's alpha," + f(alpha))
        lines.append("Top and bottom groups,\(groupSize) students each (27%)")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Statistics

    static func mean(_ x: [Double]) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }

    /// Population standard deviation.
    static func sd(_ x: [Double]) -> Double { variance(x).squareRoot() }

    static func variance(_ x: [Double]) -> Double {
        guard !x.isEmpty else { return 0 }
        let m = mean(x)
        return x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(x.count)
    }

    /// Pearson correlation; nil if either side has no spread.
    public static func correlation(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, a.count >= 2 else { return nil }
        let ma = mean(a), mb = mean(b)
        var sab = 0.0, saa = 0.0, sbb = 0.0
        for i in a.indices {
            sab += (a[i] - ma) * (b[i] - mb)
            saa += (a[i] - ma) * (a[i] - ma)
            sbb += (b[i] - mb) * (b[i] - mb)
        }
        guard saa > 1e-12, sbb > 1e-12 else { return nil }
        return sab / (saa * sbb).squareRoot()
    }

    /// Cronbach's alpha of a students × questions matrix of points; nil with under 2 questions or 2 students, or no spread in totals.
    public static func cronbachAlpha(_ x: [[Double]]) -> Double? {
        guard x.count >= 2, let k = x.first?.count, k >= 2 else { return nil }
        let itemVar = (0..<k).reduce(0.0) { acc, j in acc + variance(x.map { $0[j] }) }
        let totalVar = variance(x.map { $0.reduce(0, +) })
        guard totalVar > 1e-12 else { return nil }
        return Double(k) / Double(k - 1) * (1 - itemVar / totalVar)
    }

    // MARK: PCA

    /// Eigenvalues (largest first) and unit eigenvectors (`vectors[i]` goes with `values[i]`) of a
    /// symmetric matrix, by cyclic Jacobi rotations.
    public static func symmetricEigen(_ a: [[Double]]) -> (values: [Double], vectors: [[Double]]) {
        let n = a.count
        guard n > 0 else { return ([], []) }
        var m = a
        var v = (0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }
        for _ in 0..<100 {
            var off = 0.0
            for p in 0..<n { for q in (p + 1)..<n where q < n { off += m[p][q] * m[p][q] } }
            if off < 1e-22 { break }
            for p in 0..<n {
                for q in (p + 1)..<n where abs(m[p][q]) > 1e-300 {
                    let theta = (m[q][q] - m[p][p]) / (2 * m[p][q])
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot(), s = t * c
                    for k in 0..<n {
                        let mkp = m[k][p], mkq = m[k][q]
                        m[k][p] = c * mkp - s * mkq
                        m[k][q] = s * mkp + c * mkq
                    }
                    for k in 0..<n {
                        let mpk = m[p][k], mqk = m[q][k]
                        m[p][k] = c * mpk - s * mqk
                        m[q][k] = s * mpk + c * mqk
                    }
                    for k in 0..<n {
                        let vkp = v[k][p], vkq = v[k][q]
                        v[k][p] = c * vkp - s * vkq
                        v[k][q] = s * vkp + c * vkq
                    }
                }
            }
        }
        let order = (0..<n).sorted { m[$0][$0] != m[$1][$1] ? m[$0][$0] > m[$1][$1] : $0 < $1 }
        return (order.map { m[$0][$0] }, order.map { i in (0..<n).map { v[$0][i] } })
    }

    /// Principal components of a students × questions matrix of fractions, standardized per question.
    /// nil with fewer than 3 students or 2 questions that vary.
    public static func pca(_ x: [[Double]], totals: [Double], components: Int = 3) -> PCA? {
        let n = x.count
        guard n >= 3, let k = x.first?.count else { return nil }
        let used = (0..<k).filter { j in sd(x.map { $0[j] }) > 1e-9 }
        guard used.count >= 2 else { return nil }
        let z: [[Double]] = {
            let cols = used.map { j -> (Double, Double) in let c = x.map { $0[j] }; return (mean(c), sd(c)) }
            return x.map { row in used.enumerated().map { (row[$1] - cols[$0].0) / cols[$0].1 } }
        }()
        let d = used.count
        var corr = Array(repeating: Array(repeating: 0.0, count: d), count: d)
        for a in 0..<d {
            for b in a..<d {
                let c = z.reduce(0.0) { $0 + $1[a] * $1[b] } / Double(n)
                corr[a][b] = c
                corr[b][a] = c
            }
        }
        let (values, vectors) = symmetricEigen(corr)
        let sum = values.reduce(0) { $0 + max(0, $1) }
        let m = min(components, d, n - 1)
        guard sum > 0, m >= 1 else { return nil }
        var vecs = Array(vectors.prefix(m))
        var scores = z.map { row in vecs.map { v in zip(row, v).reduce(0) { $0 + $1.0 * $1.1 } } }
        for c in 0..<m {
            let flip: Bool
            if c == 0 {
                let r = correlation(scores.map { $0[0] }, totals)
                flip = (r ?? vecs[0].reduce(0, +)) < 0
            } else {
                let big = vecs[c].indices.max { abs(vecs[c][$0]) != abs(vecs[c][$1]) ? abs(vecs[c][$0]) < abs(vecs[c][$1]) : $0 > $1 }!
                flip = vecs[c][big] < 0
            }
            if flip {
                vecs[c] = vecs[c].map { -$0 }
                for i in scores.indices { scores[i][c] = -scores[i][c] }
            }
        }
        let loadings = (0..<m).map { c in vecs[c].map { $0 * max(0, values[c]).squareRoot() } }
        // "Overall score": nearly every question loads the same way on axis 1.
        let positive = loadings[0].filter { $0 > 0.1 }.count
        let overall = Double(positive) >= 0.75 * Double(d) && (correlation(scores.map { $0[0] }, totals) ?? 0) > 0.7
        return PCA(items: used, explained: (0..<m).map { max(0, values[$0]) / sum }, scores: scores, loadings: loadings, firstIsOverall: overall)
    }

    // MARK: Groups

    /// A small fixed-seed generator, so the same class always falls into the same groups.
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func dist2(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }

    /// k-means with k-means++ starts from a fixed seed, best of `restarts` by within-group spread.
    /// Groups are numbered by first appearance in the input order.
    public static func kMeans(_ x: [[Double]], k: Int, restarts: Int = 12, seed: UInt64 = 0xDA5C) -> [Int] {
        let n = x.count
        guard n > 0, k > 1 else { return Array(repeating: 0, count: n) }
        guard n > k else { return Array(0..<n) }
        var rng = SplitMix64(state: seed)
        var best: (cost: Double, a: [Int])?
        for _ in 0..<restarts {
            var centres = [x[Int(rng.next() % UInt64(n))]]
            while centres.count < k {
                let d = x.map { p in centres.map { dist2(p, $0) }.min()! }
                let total = d.reduce(0, +)
                if total <= 0 { centres.append(x[Int(rng.next() % UInt64(n))]); continue }
                var r = Double(rng.next() >> 11) / Double(1 << 53) * total
                var pick = n - 1
                for i in 0..<n { r -= d[i]; if r <= 0 { pick = i; break } }
                centres.append(x[pick])
            }
            var a = Array(repeating: -1, count: n)
            for _ in 0..<100 {
                let next = x.map { p in (0..<k).min { dist2(p, centres[$0]) < dist2(p, centres[$1]) }! }
                if next == a { break }
                a = next
                for c in 0..<k {
                    let pts = (0..<n).filter { a[$0] == c }.map { x[$0] }
                    if pts.isEmpty {
                        // An empty group takes the point farthest from its centre.
                        let far = (0..<n).max { dist2(x[$0], centres[a[$0]]) < dist2(x[$1], centres[a[$1]]) }!
                        centres[c] = x[far]
                    } else {
                        centres[c] = (0..<pts[0].count).map { d in pts.reduce(0) { $0 + $1[d] } / Double(pts.count) }
                    }
                }
            }
            let cost = (0..<n).reduce(0.0) { $0 + dist2(x[$1], centres[a[$1]]) }
            if Set(a).count == k, best == nil || cost < best!.cost - 1e-12 { best = (cost, a) }
        }
        let a = best?.a ?? Array(repeating: 0, count: n)
        var rename = [Int: Int]()
        for c in a where rename[c] == nil { rename[c] = rename.count }
        return a.map { rename[$0]! }
    }

    /// Mean silhouette of an assignment: for each point, (b − a) / max(a, b), where a is its mean
    /// distance to its own group and b to the nearest other group. A point alone in its group scores 0.
    public static func silhouette(_ x: [[Double]], _ a: [Int]) -> Double {
        let n = x.count
        let ks = Set(a)
        guard n > 1, ks.count > 1 else { return 0 }
        var total = 0.0
        for i in 0..<n {
            var sums = [Int: (Double, Int)]()
            for j in 0..<n where j != i {
                let d = dist2(x[i], x[j]).squareRoot()
                sums[a[j], default: (0, 0)].0 += d
                sums[a[j], default: (0, 0)].1 += 1
            }
            guard let own = sums[a[i]], own.1 > 0 else { continue }
            let ai = own.0 / Double(own.1)
            let bi = sums.filter { $0.key != a[i] && $0.value.1 > 0 }.map { $0.value.0 / Double($0.value.1) }.min() ?? 0
            let m = max(ai, bi)
            total += m > 0 ? (bi - ai) / m : 0
        }
        return total / Double(n)
    }

    /// Groups lettered by mean score (A highest), each with the questions it did notably worse
    /// and better on than everyone else (a difference of at least 0.15 in mean fraction).
    static func describe(assignment a: [Int], k: Int, silhouette: Double, frac: [[Double]], percents: [Double]) -> Clustering {
        let n = frac.count, items = frac.first?.count ?? 0
        let raw = (0..<k).map { c in (0..<n).filter { a[$0] == c } }
        let groupMean = raw.map { ids in mean(ids.map { percents[$0] }) }
        let order = (0..<k).sorted { groupMean[$0] != groupMean[$1] ? groupMean[$0] > groupMean[$1] : $0 < $1 }
        var newIndex = [Int: Int]()
        for (i, c) in order.enumerated() { newIndex[c] = i }
        let groups = order.enumerated().map { i, c -> Group in
            let members = raw[c]
            let rest = (0..<n).filter { a[$0] != c }
            var diffs = [ItemDiff]()
            for j in 0..<items where !rest.isEmpty {
                diffs.append(ItemDiff(item: j, group: mean(members.map { frac[$0][j] }), rest: mean(rest.map { frac[$0][j] })))
            }
            let weaker = diffs.filter { $0.diff <= -0.15 }.sorted { $0.diff != $1.diff ? $0.diff < $1.diff : $0.item < $1.item }
            let stronger = diffs.filter { $0.diff >= 0.15 }.sorted { $0.diff != $1.diff ? $0.diff > $1.diff : $0.item < $1.item }
            return Group(index: i, members: members, meanPercent: mean(members.map { percents[$0] }), weaker: weaker, stronger: stronger)
        }
        return Clustering(k: k, silhouette: silhouette, assignment: a.map { newIndex[$0]! }, groups: groups)
    }
}
