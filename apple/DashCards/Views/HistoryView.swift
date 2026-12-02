import UniformTypeIdentifiers
import SwiftUI
import DashCardsCore

struct HistoryView: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage("history.classId") private var classId = ""

    var body: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        NavigationStack {
            List {
                if let cls {
                    let st = Stats.forClass(cls.id, in: lib)
                    Section {
                        Picker("Class", selection: Binding(get: { cls.id.uuidString }, set: { classId = $0 })) {
                            ForEach(lib.classes) { c in Text(lib.displayName(c)).tag(c.id.uuidString) }
                        }
                    }
                    if st.sessions.isEmpty {
                        Text("No sessions with this class yet.").foregroundStyle(.secondary)
                    }
                    let flagged = st.questions.filter { $0.flag != nil }
                    if !flagged.isEmpty {
                        Section("Questions to check") {
                            ForEach(flagged) { q in
                                VStack(alignment: .leading) { Text(q.question.text).bold(); Text(q.flag!).font(.callout).foregroundStyle(.orange) }
                            }
                        }
                    }
                    if !st.sessions.isEmpty {
                        Section("Students") {
                            ForEach(st.students) { s in
                                HStack {
                                    Text("#\(s.enrollment.card)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                                    Text(s.enrollment.name)
                                    Spacer()
                                    VStack(alignment: .trailing) {
                                        Text("answered \(s.answered) of \(s.asked)")
                                        Text(s.keyed > 0 ? "\(Int((100 * Double(s.correct) / Double(s.keyed)).rounded()))% correct" : "–")
                                            .foregroundStyle(.secondary)
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                        Section("Questions") {
                            ForEach(st.questions) { q in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(q.question.text)
                                        Spacer(minLength: 0)
                                        if let img = q.question.image { QuestionImageThumb(image: img, side: 28) }
                                    }
                                    HStack(spacing: 12) {
                                        Text("asked \(q.timesAsked)×")
                                        Text("\(q.n) answers")
                                        if q.question.correct != nil, q.n > 0 { Text("\(Int((100 * Double(q.correct) / Double(q.n)).rounded()))% correct") }
                                        if let tw = q.topWrong { Text("most common wrong: \(q.question.letter(tw.answer))") }
                                        if !q.enoughData && q.question.correct != nil { Text("not enough answers yet").foregroundStyle(.tertiary) }
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !st.topics.isEmpty {
                            Section("Topics") {
                                ForEach(st.topics) { t in
                                    LabeledContent(t.tag, value: t.n > 0 ? "\(Int((100 * Double(t.correct) / Double(t.n)).rounded()))% of \(t.n)" : "–")
                                }
                            }
                        }
                        Section("Sessions") {
                            ForEach(st.sessions.reversed()) { s in
                                LabeledContent("\(s.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(s.setName)", value: "\(s.asked.count) questions")
                            }
                            .onDelete { idx in
                                let list = Array(st.sessions.reversed())
                                store.update { l in idx.forEach { l.deleteSession(list[$0].id) } }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No classes yet", systemImage: "chart.bar")
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let cls, let url = csvURL(cls) {
                        ExportButton("Export CSV", systemImage: "tablecells", type: .commaSeparatedText,
                                     fileName: url.deletingPathExtension().lastPathComponent) { url }
                    }
                }
            }
        }
    }

    private func csvURL(_ cls: ClassGroup) -> URL? {
        let lib = store.library
        guard lib.sessions.contains(where: { $0.classId == cls.id }) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(lib.displayName(cls)) answers.csv")
        try? Stats.csv(cls.id, in: lib).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
