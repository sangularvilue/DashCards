import SwiftUI
import DashCardsCore

struct QuestionSetEditor: View {
    @Environment(LibraryStore.self) private var store
    let setId: UUID
    @State private var editing: Question?
    @State private var showPaste = false
    @State private var sharing: ShareChoice?

    var body: some View {
        if let set = store.library.questionSets.first(where: { $0.id == setId }) {
            List {
                Section {
                    TextField("Set name", text: Binding(get: { set.name }, set: { v in var s = set; s.name = v; store.update { $0.save(s) } }))
                    Toggle("Review set", isOn: Binding(get: { set.isReview }, set: { v in var s = set; s.isReview = v; store.update { $0.save(s) } }))
                }
                Section {
                    ForEach(Array(set.questions.enumerated()), id: \.element.id) { i, q in
                        Button { editing = q } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(rich: "\(i + 1). " + q.text, weight: .semibold)
                                    Spacer(minLength: 0)
                                    if let img = q.image { QuestionImageThumb(image: img, side: 40) }
                                }
                                ForEach(Array(q.options.enumerated()), id: \.offset) { k, o in
                                    HStack(spacing: 8) {
                                        LetterTile(letter: q.letter(k), size: 20, fill: k == q.correct ? Theme.right : Theme.ink)
                                        Text(o + (k == q.correct ? "  ✓" : "")).font(.callout).fontWeight(k == q.correct ? .semibold : .regular)
                                    }
                                }
                                if q.correct == nil || q.isUngradedCheck || !q.tags.isEmpty {
                                    Text(([q.correct == nil ? "opinion" : q.isUngradedCheck ? "doesn't count" : nil] + q.tags.map(Optional.some)).compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                ShuffleNote(options: q.options)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onMove { from, to in var s = set; s.questions.move(fromOffsets: from, toOffset: to); store.update { $0.save(s) } }
                    .onDelete { idx in var s = set; s.questions.remove(atOffsets: idx); store.update { $0.save(s) } }
                    Button { editing = Question(text: "", options: ["", "", "", ""], correct: 0, graded: store.library.settings.newQuestionGraded) } label: { Label("Add question", systemImage: "plus") }
                    Button { showPaste = true } label: { Label("Paste questions as text", systemImage: "doc.on.clipboard") }
                } header: { Text("\(set.questions.count) questions") }
            }
            .navigationTitle(set.name)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { sharing = .quiz(set.id) } label: { Label(set.isReview ? "Share…" : "Share quiz…", systemImage: "doc.badge.plus") }
                        ShareLink(item: QuestionsText.text(for: set.questions)) { Label("Copy as text", systemImage: "doc.on.doc") }
                    } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .disabled(set.questions.isEmpty)
                }
            }
            .sheet(item: $editing) { q in
                QuestionEditor(question: q) { saved in
                    var s = set
                    if let i = s.questions.firstIndex(where: { $0.id == saved.id }) { s.questions[i] = saved } else { s.questions.append(saved) }
                    store.update { $0.save(s) }
                }
            }
            .shareSheet($sharing, library: store.library)
            .sheet(isPresented: $showPaste) {
                PasteQuestionsSheet { qs in var s = set; s.questions += qs; store.update { $0.save(s) } }
            }
        }
    }
}

struct QuestionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var question: Question
    @State private var tags = ""
    let onSave: (Question) -> Void

    init(question: Question, onSave: @escaping (Question) -> Void) {
        var q = question
        while q.options.count < 4 { q.options.append("") }
        _question = State(initialValue: q)
        _tags = State(initialValue: question.tags.joined(separator: ", "))
        self.onSave = onSave
    }

    var body: some View {
        let filled = question.options.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        NavigationStack {
            Form {
                Section {
                    TextField("Question", text: $question.text, axis: .vertical).lineLimit(2...6)
                } header: {
                    Text("Question")
                } footer: {
                    Text(verbatim: "**bold** and *italic* work in questions and answers.")
                }
                Section {
                    QuestionImageEditor(image: $question.image)
                } header: {
                    Text("Picture (optional)")
                } footer: {
                    Text("A diagram, map or photo, shown with the question on the projector. Drop one on this window, or paste one.")
                }
                let twoOnly = question.options[2].trimmingCharacters(in: .whitespaces).isEmpty && question.options[3].trimmingCharacters(in: .whitespaces).isEmpty
                Section {
                    ForEach(0..<4, id: \.self) { i in
                        HStack {
                            Button { question.correct = i } label: {
                                Image(systemName: question.correct == i ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Right answer")
                            Text(twoOnly ? (i == 0 ? "A" : i == 1 ? "C" : "–") : ["A", "B", "C", "D"][i]).bold()
                            TextField(i < 2 ? "Answer" : "Answer (optional)", text: $question.options[i])
                        }
                    }
                    Toggle("No right answer (opinion question)", isOn: Binding(get: { question.correct == nil }, set: { question.correct = $0 ? nil : 0 }))
                    if question.correct != nil {
                        Toggle("Counts toward scores", isOn: Binding(get: { question.graded != false }, set: { question.graded = $0 ? nil : false }))
                    }
                    Button("Make it true / false") {
                        question.options = ["True", "False", "", ""]
                        if let c = question.correct, c > 1 { question.correct = 0 }
                    }
                } header: {
                    Text("Answers (tap the circle to mark the right one)")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if question.isUngradedCheck {
                            Text("A quick check: the right answer is still revealed, but it isn't counted in game scores, team scores or anyone's percentage.")
                        }
                        ShuffleNote(options: question.options)
                        if twoOnly {
                            Text("With two answers, students hold A or C up (top or bottom edge), so the card stands the same way for both and neighbours can't tell which was chosen.")
                        }
                    }
                }
                Section("Topics (comma separated, optional)") { TextField("e.g. grammar, vocabulary", text: $tags) }
            }
            .formStyle(.grouped)
            .acceptsQuestionImage { question.image = $0 }
            .navigationTitle("Question")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var q = question
                        var kept = [String]()
                        var correct: Int?
                        for (i, o) in q.options.enumerated() where !o.trimmingCharacters(in: .whitespaces).isEmpty {
                            if q.correct == i { correct = kept.count }
                            kept.append(o.trimmingCharacters(in: .whitespaces))
                        }
                        q.options = kept
                        q.correct = correct
                        if correct == nil { q.graded = nil }
                        q.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        onSave(q)
                        dismiss()
                    }
                    .disabled(question.text.trimmingCharacters(in: .whitespaces).isEmpty || filled < 2)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }
}

struct PasteQuestionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let onAdd: ([Question]) -> Void

    var body: some View {
        let parsed = QuestionImport.parse(text)
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text).frame(minHeight: 220).font(.body.monospaced())
                } footer: {
                    Text("One question per block, separated by a blank line: the question, then 2–4 answers. Put * before the right answer (leave it off for opinion questions). Optional last line: tags: topic, topic")
                }
                if !text.isEmpty {
                    Section {
                        Text("\(parsed.questions.count) questions ready")
                        ForEach(parsed.problems, id: \.self) { Text($0).foregroundStyle(.red) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Paste questions")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { onAdd(parsed.questions); dismiss() }.disabled(parsed.questions.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
    }
}
