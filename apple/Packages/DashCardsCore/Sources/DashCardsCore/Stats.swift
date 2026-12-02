// History statistics. Port of src/stats.ts, working on enrollments.

import Foundation

public struct StudentStats: Identifiable, Sendable {
    public var id: UUID { enrollment.id }
    public var enrollment: Enrollment
    public var asked = 0
    public var answered = 0
    public var keyed = 0
    public var correct = 0
    public var avgRtMs: Double?
}

public struct QuestionStats: Identifiable, Sendable {
    public var id: UUID { question.id }
    public var question: Question
    public var timesAsked = 0
    public var n = 0
    public var correct = 0
    public var counts = [0, 0, 0, 0]
    public var topWrong: (answer: Int, share: Double)?
    public var discrimination: Double?
    public var enoughData = false
    public var flag: String?
}

public struct TopicStats: Identifiable, Sendable {
    public var id: String { tag }
    public var tag: String
    public var n = 0
    public var correct = 0
}

public struct ClassStats: Sendable {
    public var students: [StudentStats]
    public var questions: [QuestionStats]
    public var topics: [TopicStats]
    public var sessions: [Session]
}

public enum Stats {
    /// Below this many responses, a question's numbers are mostly noise.
    public static let minResponses = 15

    static func pearson(_ xs: [Double], _ ys: [Double]) -> Double? {
        let n = Double(xs.count)
        if xs.count < 3 { return nil }
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0, syy = 0.0
        for i in xs.indices {
            let dx = xs[i] - mx, dy = ys[i] - my
            sxy += dx * dy; sxx += dx * dx; syy += dy * dy
        }
        if sxx == 0 || syy == 0 { return nil }
        return sxy / (sxx * syy).squareRoot()
    }

    public static func forClass(_ classId: UUID, in lib: Library) -> ClassStats {
        let sessions = lib.sessions.filter { $0.classId == classId }.sorted { $0.startedAt < $1.startedAt }
        let roster = lib.enrollments.filter { $0.classId == classId }
        var per = [UUID: StudentStats]()
        var rt = [UUID: (sum: Double, n: Int)]()
        for e in roster { per[e.id] = StudentStats(enrollment: e) }
        var qs = [UUID: (q: Question, times: Int, counts: [Int], keyed: [(UUID, Int)])]()
        var qOrder = [UUID]()
        var topics = [String: TopicStats]()
        for s in sessions {
            for a in s.asked {
                let q = a.question
                if qs[q.id] == nil { qs[q.id] = (q, 0, [0, 0, 0, 0], []); qOrder.append(q.id) }
                qs[q.id]!.q = q
                qs[q.id]!.times += 1
                for id in a.rosterIds { per[id]?.asked += 1 }
                for r in a.responses {
                    qs[q.id]!.counts[r.answer] += 1
                    per[r.enrollmentId]?.answered += 1
                    if !r.manual { rt[r.enrollmentId, default: (0, 0)].sum += Double(r.rtMs); rt[r.enrollmentId, default: (0, 0)].n += 1 }
                    // An ungraded check ("Counts toward scores" off) shows on the question, not in anyone's percentage.
                    if let key = q.correct {
                        let ok = r.answer == key ? 1 : 0
                        qs[q.id]!.keyed.append((r.enrollmentId, ok))
                        guard q.countsTowardScores else { continue }
                        per[r.enrollmentId]?.keyed += 1
                        per[r.enrollmentId]?.correct += ok
                        for t in q.tags {
                            topics[t, default: TopicStats(tag: t)].n += 1
                            topics[t, default: TopicStats(tag: t)].correct += ok
                        }
                    }
                }
            }
        }
        for (id, v) in rt where v.n > 0 { per[id]?.avgRtMs = v.sum / Double(v.n) }

        var questions = [QuestionStats]()
        for id in qOrder {
            let acc = qs[id]!
            var st = QuestionStats(question: acc.q)
            st.timesAsked = acc.times
            st.counts = acc.counts
            st.n = acc.counts.reduce(0, +)
            if let key = acc.q.correct {
                st.correct = acc.counts[key]
                for i in acc.q.options.indices where i != key && acc.counts[i] > 0 {
                    if st.topWrong == nil || acc.counts[i] > acc.counts[st.topWrong!.answer] {
                        st.topWrong = (i, Double(acc.counts[i]) / Double(st.n))
                    }
                }
                // Does getting this right go along with doing well on everything else?
                var own = [UUID: (k: Int, c: Int)]()
                for (sid, ok) in acc.keyed { own[sid, default: (0, 0)].k += 1; own[sid, default: (0, 0)].c += ok }
                var xs = [Double](), ys = [Double]()
                for (sid, ok) in acc.keyed {
                    guard let p = per[sid], var o = own[sid] else { continue }
                    if !acc.q.countsTowardScores { o = (0, 0) } // not in the student's totals to begin with
                    let restK = p.keyed - o.k
                    if restK < 3 { continue }
                    xs.append(Double(ok))
                    ys.append(Double(p.correct - o.c) / Double(restK))
                }
                st.discrimination = pearson(xs, ys)
            }
            st.enoughData = st.n >= minResponses
            if st.enoughData, acc.q.correct != nil {
                if let d = st.discrimination, d < -0.1 {
                    st.flag = "Students who do well overall missed this one more often. Check the wording or the answer key."
                } else if let tw = st.topWrong, tw.share > 0.5, Double(st.correct) / Double(st.n) < 0.3 {
                    st.flag = "Most students chose \(acc.q.letter(tw.answer)). Is the answer key right?"
                }
            }
            questions.append(st)
        }
        questions.sort { ($0.flag != nil ? 1 : 0, $0.n) > ($1.flag != nil ? 1 : 0, $1.n) }
        return ClassStats(
            students: per.values.sorted { $0.enrollment.card < $1.enrollment.card },
            questions: questions,
            topics: topics.values.sorted { $0.tag < $1.tag },
            sessions: sessions
        )
    }

    /// CSV of every answer in a class.
    public static func csv(_ classId: UUID, in lib: Library) -> String {
        func cell(_ v: String) -> String { v.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"\(v.replacingOccurrences(of: "\"", with: "\"\""))\"" : v }
        let fmt = ISO8601DateFormatter()
        var rows = [["date", "question set", "question", "topics", "student", "card", "answer", "correct answer", "correct", "response seconds", "entered by hand"]]
        for s in lib.sessions where s.classId == classId {
            for a in s.asked {
                for r in a.responses {
                    let e = lib.enrollment(r.enrollmentId)
                    let q = a.question
                    rows.append([
                        fmt.string(from: a.openedAt), s.setName, q.text, q.tags.joined(separator: "; "),
                        e?.name ?? "(removed)", e.map { String($0.card) } ?? "", q.letter(r.answer),
                        q.correct.map { q.letter($0) } ?? "", q.correct.map { r.answer == $0 ? "yes" : "no" } ?? "",
                        r.manual ? "" : String(format: "%.1f", Double(r.rtMs) / 1000), r.manual ? "yes" : "",
                    ])
                }
            }
        }
        return rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
