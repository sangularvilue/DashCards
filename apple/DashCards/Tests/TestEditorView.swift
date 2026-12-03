import SwiftUI
import DashCardsCore

/// Writes a paper test: its name, instructions and questions, edited in place
/// (no sheets) so it's quick to type on a Mac. Every change saves as you type.
struct TestEditorView: View {
    @Environment(LibraryStore.self) private var store
    let testId: UUID
    @FocusState private var focus: Field?
    @State private var sharing: ShareChoice?

    enum Field: Hashable { case name, prompt(UUID) }

    var body: some View {
        if let test = store.library.test(testId) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Test name", text: testBinding(\.name))
                            .textFieldStyle(.plain)
                            .font(.system(size: 22, weight: .bold))
                            .focused($focus, equals: .name)
                        TextField("Instructions printed under the title (optional), e.g. Answer every question. Show your reasoning.",
                                  text: testBinding(\.instructions), axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)
                    }
                    HStack {
                        SectionLabel("\(test.items.count) question\(test.items.count == 1 ? "" : "s")")
                        Spacer()
                        Text("Total \(formatPoints(test.totalPoints)) point\(test.totalPoints == 1 ? "" : "s")")
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.top, 4)
                    ForEach(Array(test.items.enumerated()), id: \.element.id) { i, item in
                        TestItemEditor(item: itemBinding(item.id, fallback: item), number: i + 1,
                                       canMoveUp: i > 0, canMoveDown: i < test.items.count - 1,
                                       focus: $focus) { action in
                            perform(action, on: item.id)
                        }
                    }
                    if test.items.isEmpty {
                        Text("Add the first question. Multiple choice and true or false are read from bubbles when you scan; the rest you grade by hand.")
                            .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    addRow
                }
                .padding(24)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.canvas)
            .navigationTitle(test.displayName)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { addMenu }
                ToolbarItem {
                    Button { sharing = .test(test.id) } label: { Label("Share test…", systemImage: "square.and.arrow.up") }
                        .disabled(test.items.isEmpty)
                        .help("Share this test with another teacher as a DashCards file")
                }
            }
            .shareSheet($sharing, library: store.library)
            .onAppear { if test.name.isEmpty && test.items.isEmpty { focus = .name } }
        } else {
            ContentUnavailableView("This test was deleted", systemImage: "doc.text")
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(Array(TestItemKind.allCases.enumerated()), id: \.element) { i, kind in
                Button(kind.name) { add(kind) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        } label: { Label("Add question", systemImage: "plus") }
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Add a question")
            FlowLayout(spacing: 8) {
                ForEach(Array(TestItemKind.allCases.enumerated()), id: \.element) { i, kind in
                    Button { add(kind) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: Self.symbol(kind))
                            Text(kind.name)
                            #if os(macOS)
                            Text("⌘\(i + 1)").foregroundStyle(Theme.textFaint)
                            #endif
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .padding(.top, 4)
    }

    static func symbol(_ kind: TestItemKind) -> String {
        switch kind {
        case .multipleChoice: "list.bullet.circle"
        case .trueFalse: "checkmark.circle"
        case .fillInBlank: "text.cursor"
        case .shortAnswer: "text.alignleft"
        case .essay: "doc.richtext"
        }
    }

    // MARK: Changes

    enum Action { case moveUp, moveDown, duplicate, delete }

    private func add(_ kind: TestItemKind) {
        let item: TestItem = switch kind {
        case .multipleChoice: TestItem(kind: kind, prompt: "", options: ["", "", "", ""], correct: 0)
        case .trueFalse: TestItem(kind: kind, prompt: "", correct: 0)
        case .fillInBlank: TestItem(kind: kind, prompt: "", acceptedAnswers: [""])
        case .shortAnswer: TestItem(kind: kind, prompt: "", acceptedAnswers: [""], points: 2)
        case .essay: TestItem(kind: kind, prompt: "", points: 10,
                              rubric: [RubricCriterion(name: "", maxPoints: 4, levels: []), RubricCriterion(name: "", maxPoints: 4, levels: [])])
        }
        mutate { $0.items.append(item) }
        focus = .prompt(item.id)
    }

    private func perform(_ action: Action, on id: UUID) {
        mutate { t in
            guard let i = t.items.firstIndex(where: { $0.id == id }) else { return }
            switch action {
            case .moveUp where i > 0: t.items.swapAt(i, i - 1)
            case .moveDown where i < t.items.count - 1: t.items.swapAt(i, i + 1)
            case .duplicate:
                var copy = t.items[i]
                copy.id = UUID()
                copy.rubric = copy.rubric.map { var c = $0; c.id = UUID(); return c }
                t.items.insert(copy, at: i + 1)
            case .delete: t.items.remove(at: i)
            default: break
            }
        }
    }

    private func mutate(_ change: (inout PaperTest) -> Void) {
        guard var t = store.library.test(testId) else { return }
        change(&t)
        store.update { $0.save(t) }
    }

    private func testBinding<T>(_ kp: WritableKeyPath<PaperTest, T>) -> Binding<T> {
        let fallback = store.library.test(testId)?[keyPath: kp]
        return Binding(get: { store.library.test(testId)?[keyPath: kp] ?? fallback! }, set: { v in mutate { $0[keyPath: kp] = v } })
    }

    private func itemBinding(_ id: UUID, fallback: TestItem) -> Binding<TestItem> {
        Binding(get: { store.library.test(testId)?.items.first { $0.id == id } ?? fallback },
                set: { new in
                    var item = new
                    if !item.rubric.isEmpty { item.points = item.rubricTotal }
                    mutate { t in if let i = t.items.firstIndex(where: { $0.id == id }) { t.items[i] = item } }
                })
    }
}

// MARK: - One question

private struct TestItemEditor: View {
    @Binding var item: TestItem
    let number: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    var focus: FocusState<TestEditorView.Field?>.Binding
    let onAction: (TestEditorView.Action) -> Void

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                header
                TextField(promptPlaceholder, text: $item.prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...8)
                    .focused(focus, equals: .prompt(item.id))
                    .help("Type **bold** or *italic* to format words; it prints that way.")
                QuestionImageEditor(image: $item.image, previewHeight: 80)
                switch item.kind {
                case .multipleChoice: choices
                case .trueFalse: trueFalse
                case .fillInBlank: fillInBlank
                case .shortAnswer: shortAnswer
                case .essay: essay
                }
            }
        }
        // Drop a picture on the question (or paste one when it isn't being typed in): it prints under the question.
        .acceptsQuestionImage { item.image = $0 }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("\(number)").font(.system(size: 13, weight: .bold)).monospacedDigit()
            Label(item.kind.name, systemImage: TestEditorView.symbol(item.kind))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textFaint)
            Spacer()
            if item.kind.isBubbled || item.kind == .fillInBlank {
                pointsField
            } else {
                Text("\(formatPoints(item.points)) point\(item.points == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted).monospacedDigit()
            }
            Button { onAction(.moveUp) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(!canMoveUp).accessibilityLabel("Move up").help("Move up")
            Button { onAction(.moveDown) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(!canMoveDown).accessibilityLabel("Move down").help("Move down")
            Menu {
                Button("Duplicate") { onAction(.duplicate) }
                Divider()
                Button("Delete question", role: .destructive) { onAction(.delete) }
            } label: { Image(systemName: "ellipsis.circle") }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .fixedSize()
                .accessibilityLabel("More")
        }
    }

    private var promptPlaceholder: String {
        switch item.kind {
        case .multipleChoice, .trueFalse: "Question"
        case .fillInBlank: "Sentence, with ___ where the blank goes"
        case .shortAnswer: "Question"
        case .essay: "Essay question"
        }
    }

    private var pointsField: some View {
        HStack(spacing: 4) {
            TextField("Points", value: $item.points, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 52)
                .monospacedDigit()
            Text(item.points == 1 ? "point" : "points").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
        }
    }

    // MARK: Multiple choice

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(item.options.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    Button { item.correct = i } label: {
                        Image(systemName: item.correct == i ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.correct == i ? Theme.right : Theme.textFaint)
                            .font(.system(size: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.correct == i ? "Right answer" : "Make this the right answer")
                    LetterTile(letter: letter(i), size: 22)
                    TextField(i < 2 ? "Answer" : "Answer (optional)", text: option(i))
                        .textFieldStyle(.roundedBorder)
                    if item.options.count > 2 {
                        Button { removeOption(i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.textFaint).accessibilityLabel("Remove answer")
                    }
                }
            }
            HStack {
                if item.options.count < 4 {
                    Button { item.options.append("") } label: { Label("Add answer", systemImage: "plus") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.accentText)
                }
                Spacer()
                Text("Click the circle to mark the right answer.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func letter(_ i: Int) -> String { ["A", "B", "C", "D"][min(i, 3)] }

    private func option(_ i: Int) -> Binding<String> {
        Binding(get: { i < item.options.count ? item.options[i] : "" },
                set: { v in if i < item.options.count { item.options[i] = v } })
    }

    private func removeOption(_ i: Int) {
        guard i < item.options.count else { return }
        var it = item
        it.options.remove(at: i)
        if let c = it.correct { it.correct = c == i ? 0 : (c > i ? c - 1 : c) }
        item = it
    }

    // MARK: True or false

    private var trueFalse: some View {
        HStack {
            Text("Right answer").font(.system(size: 13)).foregroundStyle(Theme.textMuted)
            Picker("Right answer", selection: Binding(get: { item.correct ?? 0 }, set: { item.correct = $0 })) {
                Text("True").tag(0)
                Text("False").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
        }
    }

    // MARK: Written answers

    private var fillInBlank: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !item.prompt.contains("___") {
                    Label("Type ___ (three underscores) where the blank goes.", systemImage: "exclamationmark.circle")
                        .font(.system(size: 12)).foregroundStyle(Theme.wrong)
                } else {
                    Text("The blank prints where ___ is.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                Spacer()
                Button("Insert blank") { item.prompt += item.prompt.hasSuffix(" ") || item.prompt.isEmpty ? "___ " : " ___ " }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
            }
            AcceptedAnswersEditor(answers: $item.acceptedAnswers, title: "Accepted answers")
        }
    }

    private var shortAnswer: some View {
        VStack(alignment: .leading, spacing: 12) {
            AcceptedAnswersEditor(answers: $item.acceptedAnswers, title: "Accepted answers or key points")
            modelAnswerField
            HStack(spacing: 16) {
                pointsField
                answerLinesStepper
                Spacer()
            }
        }
    }

    private var essay: some View {
        VStack(alignment: .leading, spacing: 12) {
            modelAnswerField
            HStack(spacing: 16) {
                answerLinesStepper
                Spacer()
                if item.rubric.isEmpty { pointsField }
            }
            RubricEditor(item: $item)
        }
    }

    private var modelAnswerField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Model answer (shown while grading, never printed)").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            TextField("What a full-marks answer says", text: Binding(get: { item.modelAnswer ?? "" },
                                                                     set: { item.modelAnswer = $0.isEmpty ? nil : $0 }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...10)
        }
    }

    private var answerLinesStepper: some View {
        Stepper(value: $item.answerLines, in: 1...40) {
            Text("\(item.answerLines) answer line\(item.answerLines == 1 ? "" : "s")").font(.system(size: 13)).monospacedDigit()
        }
        .fixedSize()
    }
}

/// A list of answers to accept, one field each.
private struct AcceptedAnswersEditor: View {
    @Binding var answers: [String]
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title + " (shown while grading)").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            ForEach(answers.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    TextField("Answer", text: Binding(get: { i < answers.count ? answers[i] : "" },
                                                      set: { v in if i < answers.count { answers[i] = v } }))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { if i == answers.count - 1 && !answers[i].isEmpty { answers.append("") } }
                    Button { answers.remove(at: i) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.textFaint).accessibilityLabel("Remove answer")
                }
            }
            Button { answers.append("") } label: { Label("Add another", systemImage: "plus") }
                .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
        }
    }
}

/// Essay rubric: criteria with what full marks look like, max points and optional level names.
private struct RubricEditor: View {
    @Binding var item: TestItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("Rubric")
                Spacer()
                if !item.rubric.isEmpty {
                    Text("Points: \(formatPoints(item.rubricTotal)) (the rubric's total)")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted).monospacedDigit()
                }
            }
            ForEach(item.rubric.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("Criterion, e.g. Argument", text: field(i, \.name)).textFieldStyle(.roundedBorder)
                        TextField("Max", value: field(i, \.maxPoints), format: .number)
                            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 52).monospacedDigit()
                        Text("points").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                        Button { item.rubric.remove(at: i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.textFaint).accessibilityLabel("Remove criterion")
                    }
                    TextField("What full marks look like", text: field(i, \.description), axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4)
                    TextField("Level names, lowest first (optional), e.g. Missing, Partial, Complete",
                              text: Binding(get: { i < item.rubric.count ? item.rubric[i].levels.joined(separator: ",") : "" },
                                            set: { v in if i < item.rubric.count { item.rubric[i].levels = v.split(separator: ",", omittingEmptySubsequences: false).map(String.init) } }))
                        .textFieldStyle(.roundedBorder)
                    if i < item.rubric.count {
                        let c = item.rubric[i]
                        Text("Levels: " + c.levelPoints.indices.map { k in
                            c.levelNames.isEmpty ? formatPoints(c.levelPoints[k]) : "\(c.levelLabel(k)) \(formatPoints(c.levelPoints[k]))"
                        }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit()
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
            }
            Button { item.rubric.append(RubricCriterion(name: "", maxPoints: 4)) } label: { Label("Add criterion", systemImage: "plus") }
                .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
            if item.rubric.isEmpty {
                Text("Without a rubric you give one score out of the points above.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func field<T>(_ i: Int, _ kp: WritableKeyPath<RubricCriterion, T>) -> Binding<T> {
        let fallback = item.rubric.indices.contains(i) ? item.rubric[i] : RubricCriterion(name: "", maxPoints: 0)
        return Binding(get: { (item.rubric.indices.contains(i) ? item.rubric[i] : fallback)[keyPath: kp] },
                set: { v in if i < item.rubric.count { item.rubric[i][keyPath: kp] = v } })
    }
}
