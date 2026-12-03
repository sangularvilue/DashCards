import SwiftUI
import DashCardsCore

/// The settings of the selected item, beside the stage (or under it on a phone).
struct LessonInspector: View {
    @Environment(LibraryStore.self) private var store
    @Environment(RemoteCameraHost.self) private var remoteHost
    let lesson: Lesson
    let item: LessonItem?
    let edits: LessonEdits
    let onDelete: (UUID) -> Void
    let onDuplicate: (UUID) -> Void
    let onReplacePicture: (UUID) -> Void
    let onEditQuiz: (UUID) -> Void
    /// Select an item in the timeline (after breaking up a quiz, its first question).
    var onSelect: (UUID) -> Void = { _ in }
    @State private var sent: String?
    @AppStorage("run.shuffle") private var shuffleAnswers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch item {
            case .slide(let s)?: slide(s)
            case .question(let q)?: question(q)
            case .quiz(let id, let setId)?: quiz(blockId: id, setId: setId)
            case nil:
                Text("Select a slide or question in the timeline.").font(.system(size: 13)).foregroundStyle(Theme.textFaint)
            }
            if let item {
                Divider().overlay(Theme.line)
                HStack(spacing: 8) {
                    if item.question != nil {
                        Button("Duplicate") { onDuplicate(item.id) }.buttonStyle(SecondaryButtonStyle()).help("⌘D")
                    }
                    Button(role: .destructive) { onDelete(item.id) } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(SecondaryButtonStyle())
                        .foregroundStyle(Theme.wrong)
                        .help("⌫ in the timeline. Undo with ⌘Z.")
                }
            }
            pictures
            Divider().overlay(Theme.line)
            theme
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13))
    }

    // MARK: Theme

    /// The projector's look for this whole presentation (synced with it). "Default" follows Settings.
    private var theme: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Projector theme")
            ProjectorThemePicker(themeId: Binding(get: { lesson.themeId }, set: { v in edits.update { $0.themeId = v } }),
                                 defaultId: store.library.settings.presentationThemeId, swatchWidth: 108)
            Text("How questions look on the projector for this presentation. Slides keep their own look.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Question

    /// "Place after slide ▾": every slide by number and title; picking one moves the question right after it.
    private func placeAfterSlide(_ id: UUID) -> some View {
        let slides = lesson.items.enumerated().compactMap { i, item -> (n: Int, item: LessonItem)? in item.slide == nil ? nil : (i, item) }
        let current: UUID? = {
            guard let i = lesson.items.firstIndex(where: { $0.id == id }) else { return nil }
            return lesson.items[..<i].last(where: { $0.slide != nil })?.id
        }()
        let label: (Int, LessonSlide) -> String = { k, s in "\(k + 1) · \(s.title ?? s.text?.components(separatedBy: "\n").first ?? "Slide")" }
        return VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Place after slide")
            Menu {
                ForEach(Array(slides.enumerated()), id: \.element.item.id) { k, entry in
                    Button {
                        edits.change("Move Question") { $0.move(id, afterSlide: entry.item.id) }
                    } label: {
                        if entry.item.id == current { Label(label(k, entry.item.slide!), systemImage: "checkmark") } else { Text(label(k, entry.item.slide!)) }
                    }
                }
            } label: {
                let k = slides.firstIndex { $0.item.id == current }
                Text(k.map { label($0, slides[$0].item.slide!) } ?? "Before the first slide").lineLimit(1)
            }
            .disabled(slides.isEmpty)
            Text("⌥← and ⌥→ nudge it one place in the timeline.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
    }

    private func question(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            placeAfterSlide(q.id)
            SectionLabel(q.lessonKind)
            Text(q.correct == nil ? "The class sees how everyone answered. No right answer is revealed."
                 : q.isUngradedCheck ? "The class sees the results, then the right answer. Nobody's score moves."
                 : "The class sees the results, then the right answer.")
                .foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
            Toggle("Has a right answer", isOn: Binding(get: { q.correct != nil }, set: { on in
                var n = q
                n.correct = on ? 0 : nil
                if !on { n.graded = nil }
                edits.setQuestion(n, undo: on ? "Add Right Answer" : "Make Opinion Question")
            }))
            .toggleStyle(.switch)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Counts toward scores", isOn: Binding(get: { q.countsTowardScores }, set: { on in
                    var n = q
                    n.graded = on ? nil : false
                    edits.setQuestion(n, undo: on ? "Count Toward Scores" : "Make Quick Check")
                }))
                .toggleStyle(.switch)
                .disabled(q.correct == nil)
                Text(q.correct == nil ? "Only questions with a right answer count."
                     : "Off makes it a quick check: the answer is still revealed, but it isn't counted in game scores, team scores or anyone's percentage.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            if q.correct != nil {
                Text("Click a letter on the stage to make it the right answer.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("True or false", isOn: Binding(get: { q.options == ["True", "False"] }, set: { on in
                    var n = q
                    if on {
                        n.options = ["True", "False"]
                        if let c = n.correct, c > 1 { n.correct = 0 }
                    } else {
                        // Back to lettered answers: keep these two, with room for two more.
                        n.options = ["", "", "", ""]
                        if n.correct != nil { n.correct = 0 }
                    }
                    edits.setQuestion(n, undo: on ? "Make True or False" : "Make Multiple Choice")
                }))
                .toggleStyle(.switch)
                if q.options == ["True", "False"] {
                    Text("Students hold the card with A up for True and C up for False, so nobody can tell from the side.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                }
            }
            ShuffleNote(options: q.options)
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Picture")
                QuestionImageEditor(image: Binding(get: { q.image }, set: { img in
                    var n = edits.lesson?.items.first { $0.id == q.id }?.question ?? q
                    let name = img == nil ? "Remove Picture" : n.image == nil ? "Add Picture" : n.image?.name == img?.name ? nil : "Replace Picture"
                    n.image = img
                    edits.setQuestion(n, undo: name)
                }), previewHeight: 64)
                Text("Shown beside the question if it's tall, above the answers if it's wide. You can also drop a picture on the stage or paste one.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Topics")
                TextField("e.g. grammar, vocabulary", text: Binding(get: { q.tags.joined(separator: ", ") }, set: { v in
                    var n = q
                    n.tags = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    edits.setQuestion(n)
                }))
                .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Notes")
                Text(notesBefore(q.id).map { "While it's up you see the notes of the slide before it: “\($0)”" }
                     ?? "While it's up you see the notes of the slide before it (that slide has none).")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            if problems(q) != nil {
                Label(problems(q)!, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Theme.wrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func notesBefore(_ id: UUID) -> String? {
        guard let i = lesson.items.firstIndex(where: { $0.id == id }) else { return nil }
        return lesson.items.prefix(i).reversed().lazy.compactMap(\.slide).first?.notes
    }

    private func problems(_ q: Question) -> String? {
        if q.text.trimmingCharacters(in: .whitespaces).isEmpty { return "Type the question on the stage." }
        if q.options.filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count < 2 { return "Give it at least two answers." }
        if let c = q.correct, q.options[safe: c]?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { return "The right answer is blank." }
        return nil
    }

    // MARK: Slide

    private func slide(_ s: LessonSlide) -> some View {
        let ref = SlideRef(s, lessonId: lesson.id)
        let raster = SlideStore.shared.rasterSize(ref)
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Slide")
            VStack(alignment: .leading, spacing: 6) {
                Text("Title").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted)
                TextField("Slide title", text: Binding(get: { s.title ?? "" }, set: { v in
                    var n = s
                    n.title = v.isEmpty ? nil : v
                    edits.setSlide(n)
                }))
                .textFieldStyle(.roundedBorder)
                Text("For the timeline and the presenter's list; the class sees the picture.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Speaker notes").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted)
                TextEditor(text: Binding(get: { s.notes ?? "" }, set: { v in
                    var n = s
                    n.notes = v.isEmpty ? nil : v
                    edits.setSlide(n)
                }))
                .font(.system(size: 13))
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
                Text("Only you see these, beside the slide while you present.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Button("Replace slide picture…") { onReplacePicture(s.id) }.buttonStyle(SecondaryButtonStyle())
                Text(s.file == nil ? "No picture yet: the projector shows the slide's title and text."
                     : s.page != nil ? "Page \(s.page! + 1) of the imported PDF."
                     : raster.map { "A picture \(Int($0.width)) × \(Int($0.height)) px." } ?? "A picture.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Quiz

    private func quiz(blockId: UUID, setId: UUID) -> some View {
        let sets = store.library.questionSets(in: lesson.courseId)
        let set = sets.first { $0.id == setId }
        let counted = set?.questions.filter(\.countsTowardScores).count ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Quiz")
            Picker("Quiz", selection: Binding(get: { setId }, set: { new in
                edits.change("Change Quiz") { $0.replace(.quiz(id: blockId, setId: new)) }
            })) {
                if set == nil { Text("Deleted quiz").tag(setId) }
                ForEach(sets) { s in Text(s.name).tag(s.id) }
            }
            .labelsHidden()
            if let set {
                Text("Its \(set.questions.count) question\(set.questions.count == 1 ? " is" : "s are") asked one after another, with the countdown and game options you choose when you present.")
                    .foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                Label(counted == set.questions.count ? "All of them count toward scores."
                      : "\(counted) of \(set.questions.count) count toward scores; the rest are opinion questions or quick checks.",
                      systemImage: "checkmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                ShuffleSummary(questions: set.questions, on: shuffleAnswers)
                Button("Edit quiz…") { onEditQuiz(setId) }.buttonStyle(SecondaryButtonStyle())
                Text("Changes to the quiz show up everywhere it's used.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                Divider()
                SectionLabel("Break it up")
                Button("Break into questions") {
                    let qs = set.questions
                    var first: UUID?
                    edits.change("Break Up Quiz") { first = $0.breakUpQuiz(blockId, questions: qs).first }
                    if let first { onSelect(first) }
                }
                .buttonStyle(SecondaryButtonStyle())
                Text("Turns the block into separate questions, so you can put each one after the slide it goes with: use “Place after slide” on each question, or drag it in the timeline. The course quiz itself stays as it is.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This quiz was deleted, so this block is skipped when you present.").foregroundStyle(Theme.wrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Slide pictures (the whole lesson)

    @ViewBuilder
    private var pictures: some View {
        let missing = lesson.items.compactMap(\.slide).filter { s in s.file.map { !SlideStore.shared.exists(lesson.id, $0) } ?? false }.count
        let bytes = SlideStore.shared.bytes(of: lesson)
        if lesson.slideCount > 0 {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Slide pictures")
                if missing > 0 {
                    Text("\(missing) slide picture\(missing == 1 ? " isn't" : "s aren't") on this device yet. On the device that imported the slides, open this presentation and choose Send slide pictures.")
                        .foregroundStyle(Theme.wrong)
                } else {
                    Text("They stay on this device. The presentation's order, questions and notes sync to your other devices.")
                        .foregroundStyle(Theme.textFaint)
                }
                if remoteHost.isConnected, bytes > 0, case .connected(let name) = remoteHost.state {
                    Button("Send slide pictures to \(name) (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))") {
                        let n = remoteHost.sync.sendSlides(of: lesson)
                        // Bluetooth moves roughly 10–20 KB a second.
                        let minutes = max(1, n / 15_000 / 60)
                        sent = "Sending. About \(minutes) minute\(minutes == 1 ? "" : "s") over Bluetooth; keep both devices close."
                    }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText)
                    if let sent { Text(sent).foregroundStyle(Theme.textMuted) }
                }
            }
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        }
    }
}
