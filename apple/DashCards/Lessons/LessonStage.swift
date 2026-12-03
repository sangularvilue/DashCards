import SwiftUI
import DashCardsCore

// The lesson editor's stage: the selected item exactly as the class will see it.
// Slides are drawn from the PDF at the stage's pixel size; questions use the
// projector's own measurements (ProjectorView: everything scales with the
// screen height) and are edited in place.

// MARK: - Edits

/// Changes to one lesson, saved through the store (lessons sync). Structural changes
/// (insert, delete, move, answers) can be undone; typing is left to the text field's own undo.
@MainActor
struct LessonEdits {
    let store: LibraryStore
    let lessonId: UUID
    let undoManager: UndoManager?

    var lesson: Lesson? { store.library.lesson(lessonId) }

    /// A change that isn't registered for undo (each keystroke of a title or option).
    func update(_ change: (inout Lesson) -> Void) {
        store.update { lib in
            guard var l = lib.lesson(lessonId) else { return }
            change(&l)
            lib.save(l)
        }
    }

    /// A change that Edit ▸ Undo (⌘Z) can take back.
    func change(_ name: String, _ change: (inout Lesson) -> Void) {
        guard let before = lesson else { return }
        update(change)
        if let undoManager { Self.registerUndo(restoring: before, name: name, store: store, undoManager: undoManager) }
    }

    /// Puts back a lesson as it was before something that already happened (a drag that's finished).
    func registerUndo(restoring before: Lesson, name: String) {
        guard let undoManager, before != lesson else { return }
        Self.registerUndo(restoring: before, name: name, store: store, undoManager: undoManager)
    }

    private static func registerUndo(restoring before: Lesson, name: String, store: LibraryStore, undoManager: UndoManager) {
        undoManager.registerUndo(withTarget: store) { store in
            MainActor.assumeIsolated {
                let now = store.library.lesson(before.id)
                store.update { $0.save(before) }
                // Redo: put back what undo replaced.
                if let now { registerUndo(restoring: now, name: name, store: store, undoManager: undoManager) }
            }
        }
        undoManager.setActionName(name)
    }

    func setQuestion(_ q: Question, undo name: String? = nil) {
        if let name { change(name) { $0.replace(.question(q)) } } else { update { $0.replace(.question(q)) } }
    }

    func setSlide(_ s: LessonSlide, undo name: String? = nil) {
        if let name { change(name) { $0.replace(.slide(s)) } } else { update { $0.replace(.slide(s)) } }
    }

    func insert(_ items: [LessonItem], at index: Int, name: String) {
        change(name) { l in l.items.insert(contentsOf: items, at: min(max(0, index), l.items.count)) }
    }

    /// Removes an item; returns the one to select next (the one after it, or before it at the end).
    @discardableResult
    func delete(_ id: UUID) -> UUID? {
        guard let l = lesson, let i = l.items.firstIndex(where: { $0.id == id }) else { return nil }
        let kind: String = switch l.items[i] {
        case .slide: "Slide"
        case .question: "Question"
        case .quiz: "Quiz"
        }
        change("Delete \(kind)") { $0.remove(id) }
        let rest = l.items.filter { $0.id != id }
        return rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
    }

    /// A copy of a question right after it; returns the copy's id.
    @discardableResult
    func duplicate(_ id: UUID) -> UUID? {
        guard let l = lesson, let i = l.items.firstIndex(where: { $0.id == id }), var q = l.items[i].question else { return nil }
        q.id = UUID()
        change("Duplicate Question") { $0.items.insert(.question(q), at: i + 1) }
        return q.id
    }

    /// Drops answers left blank past the second, keeping the right answer on the same option.
    func tidy(_ id: UUID?) {
        guard let id, let q = lesson?.items.first(where: { $0.id == id })?.question else { return }
        var t = q
        var k = t.options.count - 1
        while t.options.count > 2, k >= 0 {
            if t.options[k].trimmingCharacters(in: .whitespaces).isEmpty, t.correct != k {
                t.options.remove(at: k)
                if let c = t.correct, c > k { t.correct = c - 1 }
            }
            k -= 1
        }
        if t != q { update { $0.replace(.question(t)) } }
    }
}

/// What's being typed into on the stage, or the timeline (for ←/→ and ⌫).
enum LessonEditorFocus: Hashable {
    case timeline
    case question
    case option(Int)
}

// MARK: - Labels

extension Question {
    /// The short kind name used on timeline cards and in the inspector.
    var lessonKind: String {
        correct == nil ? "Opinion" : isUngradedCheck ? "Quick check" : "Question"
    }

    /// The line the projector shows above it (LessonController's labels, plus the quick-check note).
    var projectorLabel: String {
        correct == nil ? "Opinion question" : isUngradedCheck ? "Question · Quick check, doesn't count" : "Question"
    }

    /// The letter a new option would get (two options read A and C; a third makes them A B C).
    var nextLetter: String {
        var q = self
        q.options.append("")
        return q.letter(q.options.count - 1)
    }
}

// MARK: - Stage

/// The stage box: a 16:9 projector screen holding the selected item.
struct LessonStageScreen<Content: View>: View {
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height * 16 / 9)
            let h = w * 9 / 16
            content(h)
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line))
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// A question as the projector shows it while answers are open, with the question and its
/// answers editable where they stand. Uses ProjectorView's proportions and the presentation's
/// theme (from the environment) so what you type is what the class sees.
struct StageQuestionEditor: View {
    let question: Question
    let h: CGFloat
    let edits: LessonEdits
    var focus: FocusState<LessonEditorFocus?>.Binding
    @Environment(\.projectorTheme) private var theme
    private var ink: Color { theme.text }
    private var muted: Color { theme.muted }

    var body: some View {
        ZStack {
            ProjectorBackground(theme: theme).equatable()
            VStack(alignment: .leading, spacing: h * 0.04) {
                topBar
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, h * 0.1)
            .padding(.top, h * 0.08)
            .padding(.bottom, h * 0.07)
        }
        .foregroundStyle(ink)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        // A picture dropped on the stage (or pasted) goes on the question.
        .acceptsQuestionImage { img in
            var q = edits.lesson?.items.first { $0.id == question.id }?.question ?? question
            q.image = img
            edits.setQuestion(q, undo: question.image == nil ? "Add Picture" : "Replace Picture")
        }
    }

    private var topBar: some View {
        HStack(spacing: h * 0.018) {
            DashCardsMark(size: h * 0.042, inverted: theme.isDark)
            Text(question.projectorLabel).font(theme.body(h * 0.027, weight: .medium)).foregroundStyle(muted)
            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        // ProjectorView.content: short questions grow; long ones step down a size. A picture takes some of the room.
        let qLen = question.text.count, longest = question.options.map(\.count).max() ?? 0
        let big: CGFloat = qLen < 50 && longest < 22 ? 1.3 : qLen < 90 && longest < 34 ? 1.15 : 1
        let k: CGFloat = question.image == nil ? big : min(big, 0.9)
        let fit: CGFloat = qLen > 140 ? 0.72 : qLen > 90 ? 0.82 : 1
        if let img = question.image {
            // The projector's own rule for where the picture goes (QuestionPictureLayout).
            let layout = QuestionPictureLayout(image: img, options: question.options, h: h, w: h * 16 / 9 - h * 0.2, k: k)
            switch layout.place {
            case .beside:
                HStack(alignment: .top, spacing: layout.gap) {
                    VStack(alignment: .leading, spacing: h * 0.05 * k) {
                        questionField(k: k, fit: fit)
                        options(k: k, columns: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    picture(img, size: layout.size)
                }
            case .besideAnswers:
                VStack(alignment: .leading, spacing: h * 0.05 * k) {
                    questionField(k: k, fit: fit)
                    HStack(alignment: .top, spacing: layout.gap) {
                        picture(img, size: layout.size)
                        options(k: k, columns: 1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .above:
                VStack(alignment: .leading, spacing: h * 0.04 * k) {
                    questionField(k: k, fit: fit)
                    picture(img, size: layout.size)
                    options(k: k)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: h * 0.05 * k) {
                questionField(k: k, fit: fit)
                options(k: k)
            }
        }
    }

    /// The picture as the class sees it, with Remove on it while the pointer is over it.
    private func picture(_ img: QuestionImage, size: CGSize) -> some View {
        StagePicture(image: img, size: size, h: h) {
            var q = question
            q.image = nil
            edits.setQuestion(q, undo: "Remove Picture")
        }
    }

    private func questionField(k: CGFloat, fit: CGFloat) -> some View {
            TextField("Type the question", text: Binding(get: { question.text }, set: { v in
                var q = question
                q.text = v
                edits.setQuestion(q)
            }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(theme.display(h * 0.094 * k * fit))
            .tracking(theme.tracking(h * 0.094 * k * fit))
            .lineLimit(1...4)
            .focused(focus, equals: .question)
            .editable(focused: focus.wrappedValue == .question, h: h)
    }

    private func options(k: CGFloat, columns: Int = 2) -> some View {
        LazyVGrid(columns: columns == 1 ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: h * 0.05), GridItem(.flexible())],
                  alignment: .leading, spacing: h * 0.028 * k) {
            ForEach(question.options.indices, id: \.self) { i in option(i, k: k) }
            // True or false has exactly two answers (cards A and C); otherwise up to four.
            if question.options.count < 4 && question.options != ["True", "False"] {
                Button { add() } label: {
                    HStack(spacing: h * 0.027) {
                        // With two answers the letters are A and C (card up / upside down); a third makes them
                        // A, B, C, so the button doesn't promise a letter it can't keep.
                        Text(question.options.count == 2 ? "+" : "+ \(question.nextLetter)")
                            .font(theme.display(h * 0.089 * k * 0.42))
                            .foregroundStyle(muted)
                            .frame(width: h * 0.089 * k, height: h * 0.089 * k)
                            .overlay(RoundedRectangle(cornerRadius: theme.radius(h * 0.089 * k * 0.26), style: .continuous)
                                .strokeBorder(muted.opacity(0.6), style: StrokeStyle(lineWidth: max(1, h * 0.003), dash: [h * 0.01, h * 0.008])))
                        Text("Add an answer").font(theme.body(h * 0.036, weight: .medium)).foregroundStyle(muted)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add answer \(question.nextLetter)")
            }
        }
    }

    private func option(_ i: Int, k: CGFloat) -> some View {
        let right = question.correct == i
        let card = theme.answerFill(i)
        let tile = h * 0.089 * k * (card == nil ? 1 : 0.8)
        let shape = RoundedRectangle(cornerRadius: theme.radius(h * 0.016 * k), style: .continuous)
        return HStack(spacing: h * 0.027) {
            Button { markRight(i) } label: {
                Group {
                    if let card {
                        ThemedLetterTile(letter: question.letter(i), size: tile, fill: theme.onAnswer, letterColor: card)
                    } else {
                        ThemedLetterTile(letter: question.letter(i), size: tile, fill: right ? theme.right : theme.tile,
                                         letterColor: right ? theme.onRight : theme.onTile)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if right {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: tile * 0.34, weight: .bold))
                            .foregroundStyle(.white, Theme.right)
                            .background(Circle().fill(.white).padding(-1))
                            .offset(x: tile * 0.12, y: tile * 0.12)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(right ? "The right answer" : "Make \(question.letter(i)) the right answer")
            .accessibilityLabel(right ? "\(question.letter(i)), the right answer" : "Make \(question.letter(i)) the right answer")
            TextField("Answer", text: Binding(get: { question.options[safe: i] ?? "" }, set: { v in
                var q = question
                guard q.options.indices.contains(i) else { return }
                q.options[i] = v
                edits.setQuestion(q)
            }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(theme.body(h * 0.05 * k, weight: card == nil ? .medium : .semibold))
            .foregroundStyle(card == nil ? ink : theme.onAnswer)
            .lineLimit(1...2)
            .focused(focus, equals: .option(i))
            .editable(focused: focus.wrappedValue == .option(i), h: h)
            if question.options.count > 2 {
                Button { remove(i) } label: {
                    Image(systemName: "xmark").font(.system(size: max(9, h * 0.026), weight: .semibold)).foregroundStyle(card == nil ? muted : theme.onAnswer)
                        .frame(width: max(18, h * 0.05), height: max(18, h * 0.05))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove answer \(question.letter(i))")
                .accessibilityLabel("Remove answer \(question.letter(i))")
            }
        }
        .padding(card != nil || theme.outline != nil ? h * 0.016 * k : 0)
        .background { if let card { shape.fill(card) } }
        .overlay { if let o = theme.outline { shape.strokeBorder(o, lineWidth: theme.outlineWidth(h)) } }
    }

    private func markRight(_ i: Int) {
        guard question.correct != i else { return }
        var q = question
        q.correct = i
        edits.setQuestion(q, undo: "Mark Right Answer")
    }

    private func add() {
        var q = question
        q.options.append("")
        edits.setQuestion(q, undo: "Add Answer")
        focus.wrappedValue = .option(q.options.count - 1)
    }

    private func remove(_ i: Int) {
        var q = question
        guard q.options.count > 2, q.options.indices.contains(i) else { return }
        q.options.remove(at: i)
        if let c = q.correct { q.correct = c == i ? 0 : c > i ? c - 1 : c }
        if case .option = focus.wrappedValue { focus.wrappedValue = nil }
        edits.setQuestion(q, undo: "Remove Answer")
    }
}

/// A question's picture on the stage: exactly where the projector puts it, with a Remove button on hover.
private struct StagePicture: View {
    let image: QuestionImage
    let size: CGSize
    let h: CGFloat
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        QuestionImageView(image: image, cornerRadius: h * 0.012)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: remove) {
                        Label("Remove picture", systemImage: "xmark").labelStyle(.iconOnly)
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.ink.opacity(0.8)))
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("Remove the picture (⌘Z puts it back)")
                }
            }
            .onHover { hovering = $0 }
    }
}

private extension View {
    /// A faint ring round text that can be edited in place: teal while typing.
    func editable(focused: Bool, h: CGFloat) -> some View {
        padding(.horizontal, h * 0.012)
            .padding(.vertical, h * 0.004)
            .background(RoundedRectangle(cornerRadius: h * 0.014, style: .continuous)
                .fill(focused ? Theme.accent.opacity(0.06) : .clear))
            .overlay(RoundedRectangle(cornerRadius: h * 0.014, style: .continuous)
                .strokeBorder(focused ? Theme.accent : Theme.line, style: StrokeStyle(lineWidth: max(1, h * 0.0028), dash: focused ? [] : [h * 0.01, h * 0.008])))
            .padding(.horizontal, -h * 0.012)
            .padding(.vertical, -h * 0.004)
    }
}

/// A quiz block on the stage: its name and questions, on the projector's white.
struct StageQuiz: View {
    let set: QuestionSet?
    let h: CGFloat
    let onEdit: () -> Void
    @Environment(\.projectorTheme) private var theme
    private var muted: Color { theme.muted }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ProjectorBackground(theme: theme).equatable()
            VStack(alignment: .leading, spacing: h * 0.03) {
                HStack(spacing: h * 0.018) {
                    DashCardsMark(size: h * 0.042, inverted: theme.isDark)
                    Text("QUIZ").font(theme.display(h * 0.022)).tracking(h * 0.002).foregroundStyle(theme.onAccent)
                        .padding(.horizontal, h * 0.014).padding(.vertical, h * 0.006)
                        .background(Capsule().fill(theme.accent))
                    Text(set.map { "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s"), asked one after another" } ?? "")
                        .font(theme.body(h * 0.027, weight: .medium)).foregroundStyle(muted)
                    Spacer()
                }
                Text(set?.name ?? "Deleted quiz").font(theme.display(h * 0.08)).tracking(theme.tracking(h * 0.08) * 0.4).lineLimit(2).minimumScaleFactor(0.6)
                if let set {
                    list(set)
                } else {
                    Text("This quiz was deleted, so this block is skipped when you present. Pick another quiz on the right.")
                        .font(theme.body(h * 0.036)).foregroundStyle(theme.wrong)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, h * 0.08)
            .padding(.vertical, h * 0.07)
            .overlay(alignment: .bottomTrailing) {
                if set != nil {
                    Button("Edit quiz…", action: onEdit).buttonStyle(SecondaryButtonStyle())
                        .padding(h * 0.05)
                }
            }
        }
        .foregroundStyle(theme.text)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    private func list(_ set: QuestionSet) -> some View {
        let shown = 8
        let rows = Array(set.questions.prefix(shown).enumerated())
        return VStack(alignment: .leading, spacing: h * 0.014) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: h * 0.04, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                      alignment: .leading, spacing: h * 0.014) {
                ForEach(rows, id: \.element.id) { i, q in
                    HStack(alignment: .firstTextBaseline, spacing: h * 0.014) {
                        Text("\(i + 1)").font(theme.display(h * 0.03)).monospacedDigit().foregroundStyle(muted)
                            .frame(minWidth: h * 0.035, alignment: .trailing)
                        Text(rich: q.text).font(theme.body(h * 0.032, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let c = q.correct {
                            ThemedLetterTile(letter: q.letter(c), size: h * 0.045, fill: q.isUngradedCheck ? theme.tile : theme.right,
                                             letterColor: q.isUngradedCheck ? theme.onTile : theme.onRight)
                        } else {
                            Image(systemName: "chart.bar").font(.system(size: h * 0.028)).foregroundStyle(muted)
                        }
                    }
                    .padding(.horizontal, h * 0.016).padding(.vertical, h * 0.012)
                    .background(RoundedRectangle(cornerRadius: theme.radius(h * 0.016), style: .continuous).fill(theme.text.opacity(0.05)))
                }
            }
            if set.questions.count > shown {
                Text("and \(set.questions.count - shown) more").font(.system(size: h * 0.03)).foregroundStyle(muted)
            }
        }
    }
}
