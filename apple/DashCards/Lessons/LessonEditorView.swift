import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

// MARK: - A course's lessons

/// The lessons of a course (sidebar "Lessons" on Mac and iPad).
struct CourseLessonList: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    @State private var path = [UUID]()
    @State private var showNew = false

    var body: some View {
        let lib = store.library
        let lessons = lib.lessons(in: courseId)
        NavigationStack(path: $path) {
            List {
                ForEach(lessons) { l in
                    NavigationLink(value: l.id) { LessonRow(lesson: l) }
                }
                .onDelete { idx in
                    let ids = idx.map { lessons[$0].id }
                    store.update { l in ids.forEach { l.deleteLesson($0) } }
                    ids.forEach { SlideStore.shared.deleteLesson($0) }
                }
            }
            .overlay {
                if lessons.isEmpty {
                    ContentUnavailableView {
                        Label("No lessons yet", systemImage: "rectangle.on.rectangle")
                    } description: {
                        Text("A lesson is your slides with DashCards questions in between: a quiz at the start, a few questions on the way. Import a PowerPoint, Keynote or PDF deck, or a Google Slides link.")
                    } actions: {
                        Button("New lesson…") { showNew = true }
                    }
                }
            }
            .navigationTitle("\(lib.course(courseId)?.name ?? "") lessons")
            .navigationDestination(for: UUID.self) { LessonEditorView(lessonId: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNew = true } label: { Label("New lesson", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $showNew) { NewLessonSheet(courseId: courseId) { path = [$0] } }
        }
    }
}

struct LessonRow: View {
    let lesson: Lesson
    var body: some View {
        let questions = lesson.items.filter { $0.question != nil }.count
        let quizzes = lesson.items.filter { if case .quiz = $0 { true } else { false } }.count
        var parts = ["\(lesson.slideCount) slide\(lesson.slideCount == 1 ? "" : "s")"]
        if questions > 0 { parts.append("\(questions) question\(questions == 1 ? "" : "s")") }
        if quizzes > 0 { parts.append("\(quizzes) quiz\(quizzes == 1 ? "" : "zes")") }
        return LabeledContent(lesson.name, value: parts.joined(separator: " · "))
    }
}

// MARK: - Editor

/// A lesson: a filmstrip of slides, questions and quizzes (drag to reorder), the selected one
/// beside it with its speaker notes, Insert, and Present.
struct LessonEditorView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(RemoteCameraHost.self) private var remoteHost
    let lessonId: UUID
    /// What's selected when it opens (the first slide or question otherwise).
    var initialSelection: UUID? = nil
    @State private var selection: UUID?
    @State private var editing: EditingQuestion?
    @State private var pickingQuizAfter: InsertPoint?
    @State private var pdfPurpose: PDFPurpose?
    @State private var presenting = false
    @State private var error: String?
    @State private var sent: String?
    @State private var compactDetail: UUID?

    struct EditingQuestion: Identifiable {
        var question: Question
        /// Nil when editing one that's already in the lesson.
        var insertAfter: InsertPoint?
        var id: UUID { question.id }
    }
    struct InsertPoint: Identifiable { var after: UUID?; var id: String { after?.uuidString ?? "end" } }
    enum PDFPurpose { case addPictures, appendSlides }

    var body: some View {
        if let lesson = store.library.lesson(lessonId) {
            GeometryReader { geo in
                if geo.size.width > 720 {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            header(lesson)
                            Divider().overlay(Theme.line)
                            filmstrip(lesson)
                        }
                        .frame(width: min(360, geo.size.width * 0.36))
                        .background(Theme.canvas)
                        Divider().overlay(Theme.line)
                        detail(lesson)
                    }
                } else {
                    VStack(spacing: 0) {
                        header(lesson)
                        filmstrip(lesson)
                    }
                }
            }
            .background(Theme.window)
            .navigationTitle(lesson.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar(lesson) }
            .sheet(item: $editing) { e in
                QuestionEditor(question: e.question) { saved in
                    update { l in
                        if let at = e.insertAfter { l.insert([.question(saved)], after: at.after) } else { l.replace(.question(saved)) }
                    }
                    selection = saved.id
                }
            }
            .sheet(item: $pickingQuizAfter) { at in
                QuizPickerSheet(courseId: lesson.courseId) { setId in
                    let item = LessonItem.quiz(id: UUID(), setId: setId)
                    update { $0.insert([item], after: at.after) }
                    selection = item.id
                }
            }
            .sheet(isPresented: $presenting) { PresentLessonSheet(lessonId: lessonId) }
            .sheet(item: $compactDetail) { id in
                NavigationStack {
                    ScrollView { detailContent(lesson, id: id).padding(16) }
                        .navigationTitle("Slide")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { compactDetail = nil } } }
                }
            }
            .fileImporter(isPresented: Binding(get: { pdfPurpose != nil }, set: { if !$0 { pdfPurpose = nil } }), allowedContentTypes: [.pdf]) { result in
                let purpose = pdfPurpose
                pdfPurpose = nil
                guard case .success(let url) = result, let purpose else { return }
                addPDF(url, purpose: purpose, lesson: lesson)
            }
            .alert("Couldn't add the slides", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .onAppear { if selection == nil { selection = initialSelection ?? lesson.items.first?.id } }
        } else {
            ContentUnavailableView("This lesson was deleted", systemImage: "rectangle.on.rectangle")
        }
    }

    // MARK: Header

    private func header(_ lesson: Lesson) -> some View {
        let missing = lesson.items.compactMap(\.slide).filter { s in s.file.map { !SlideStore.shared.exists(lesson.id, $0) } ?? false }.count
        let bytes = SlideStore.shared.bytes(of: lesson)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Lesson name", text: Binding(get: { lesson.name }, set: { v in update { $0.name = v } }))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .bold))
            Text(summary(lesson)).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            Button { presenting = true } label: { Label("Present…", systemImage: "play.fill") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(lesson.items.isEmpty || runner.inSession)
            Group {
                if missing > 0 {
                    Text("\(missing) slide picture\(missing == 1 ? " isn't" : "s aren't") on this device yet. On the device that imported the slides, open this lesson and choose Send slide pictures.")
                        .foregroundStyle(Theme.wrong)
                } else if lesson.slideCount > 0 {
                    Text("Slide pictures stay on this device. The lesson's order, questions and notes sync to your other devices.")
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
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ lesson: Lesson) -> String {
        let lib = store.library
        let plan = LessonPlan(lesson: lesson, library: lib)
        let course = lib.course(lesson.courseId)?.name ?? ""
        return "\(course) · \(lesson.slideCount) slide\(lesson.slideCount == 1 ? "" : "s") · \(plan.questions.count) question\(plan.questions.count == 1 ? "" : "s")"
    }

    // MARK: Filmstrip

    private func filmstrip(_ lesson: Lesson) -> some View {
        List(selection: $selection) {
            ForEach(Array(lesson.items.enumerated()), id: \.element.id) { i, item in
                LessonItemCell(lesson: lesson, item: item, number: slideNumber(lesson, i), quiz: quizName(item))
                    .tag(item.id)
                    .contextMenu { itemMenu(lesson, item) }
                    #if os(iOS)
                    .onTapGesture { selection = item.id; compactDetailIfNarrow(item.id) }
                    #endif
            }
            .onMove { from, to in update { $0.items.move(fromOffsets: from, toOffset: to) } }
            .onDelete { idx in
                let ids = idx.map { lesson.items[$0].id }
                update { l in ids.forEach { l.remove($0) } }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .onDeleteCommand {
            if let s = selection { update { $0.remove(s) } }
        }
        #endif
        .overlay {
            if lesson.items.isEmpty {
                ContentUnavailableView("No slides yet", systemImage: "rectangle.on.rectangle",
                                       description: Text("Use Insert to add slides from a PDF, a quiz, or questions."))
            }
        }
    }

    private func compactDetailIfNarrow(_ id: UUID) {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone { compactDetail = id }
        #endif
    }

    private func slideNumber(_ lesson: Lesson, _ i: Int) -> Int? {
        guard lesson.items[i].slide != nil else { return nil }
        return lesson.items.prefix(i + 1).filter { $0.slide != nil }.count
    }

    private func quizName(_ item: LessonItem) -> QuestionSet? {
        if case .quiz(_, let setId) = item { return store.library.questionSets.first { $0.id == setId } }
        return nil
    }

    @ViewBuilder
    private func itemMenu(_ lesson: Lesson, _ item: LessonItem) -> some View {
        insertItems(after: item.id, lesson: lesson)
        Divider()
        if let q = item.question { Button("Edit question…") { editing = EditingQuestion(question: q) } }
        Button("Delete", role: .destructive) { update { $0.remove(item.id) } }
    }

    @ViewBuilder
    private func insertItems(after: UUID?, lesson: Lesson) -> some View {
        Button("Quiz…") { pickingQuizAfter = InsertPoint(after: after) }
            .disabled(store.library.questionSets(in: lesson.courseId).allSatisfy { $0.questions.isEmpty })
        Button("Opinion question (no right answer)") {
            editing = EditingQuestion(question: Question(text: "", options: ["", "", "", ""], correct: nil), insertAfter: InsertPoint(after: after))
        }
        Button("Question with an answer") {
            editing = EditingQuestion(question: Question(text: "", options: ["", "", "", ""], correct: 0), insertAfter: InsertPoint(after: after))
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ lesson: Lesson) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Section("After the selected slide") { insertItems(after: selection ?? lesson.items.last?.id, lesson: lesson) }
                Section {
                    Button("Slides from a PDF…") { pdfPurpose = .appendSlides }
                    Button("Slide pictures from a PDF (pairs pages with slides in order)…") { pdfPurpose = .addPictures }
                        .disabled(lesson.slideCount == 0)
                }
            } label: { Label("Insert", systemImage: "plus.rectangle.on.rectangle") }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private func detail(_ lesson: Lesson) -> some View {
        if let id = selection, lesson.items.contains(where: { $0.id == id }) {
            ScrollView { detailContent(lesson, id: id).padding(24) }
        } else {
            ContentUnavailableView("Select a slide or question", systemImage: "rectangle.on.rectangle")
        }
    }

    @ViewBuilder
    private func detailContent(_ lesson: Lesson, id: UUID) -> some View {
        if let item = lesson.items.first(where: { $0.id == id }) {
            switch item {
            case .slide(let s): slideDetail(lesson, s)
            case .question(let q): questionDetail(q)
            case .quiz(let blockId, let setId): quizDetail(lesson, blockId: blockId, setId: setId)
            }
        }
    }

    private func slideDetail(_ lesson: Lesson, _ s: LessonSlide) -> some View {
        let ref = SlideRef(s, lessonId: lesson.id)
        let raster = SlideStore.shared.rasterSize(ref)
        return VStack(alignment: .leading, spacing: 14) {
            SlideImage(slide: ref, matte: .black)
                .aspectRatio(SlideStore.shared.aspect(ref) ?? s.aspect ?? 16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
            if let raster, raster.width < 1280 {
                Label("Low-resolution slide (\(Int(raster.width)) px wide): it may look soft on a projector. Import the deck's PDF export for a sharp picture (Insert ▸ Slide pictures from a PDF).",
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Theme.wrong)
            } else if s.file == nil {
                Text("No picture yet: the projector shows this slide's title and text. Add pictures with Insert ▸ Slide pictures from a PDF.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            } else if s.page != nil {
                Text("Drawn from the PDF at the projector's own resolution.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            SectionLabel("Speaker notes")
            TextEditor(text: Binding(get: { s.notes ?? "" }, set: { v in
                var n = s
                n.notes = v.isEmpty ? nil : v
                update { $0.replace(.slide(n)) }
            }))
            .font(.system(size: 14))
            .frame(minHeight: 120)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
            Text("Only you see these, beside the slide while you present.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
    }

    private func questionDetail(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(q.correct == nil ? "Opinion question · the class sees the results, no right answer"
                 : q.isUngradedCheck ? "Quick check · results, then the answer, not counted toward scores"
                 : "Question with an answer · results, then the answer")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            Text(q.text.isEmpty ? "Untitled question" : q.text).font(.system(size: 24, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(q.options.indices, id: \.self) { k in
                    HStack(spacing: 12) {
                        LetterTile(letter: q.letter(k), fill: q.correct == k ? Theme.right : Theme.ink)
                        Text(q.options[k] + (q.correct == k ? "  ✓" : "")).font(.system(size: 15))
                        Spacer()
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
                }
            }
            if q.correct != nil {
                // A check for understanding mid-lesson: the answer is revealed but nobody's score moves.
                Toggle("Counts toward scores", isOn: Binding(get: { q.graded != false }, set: { on in
                    var n = q
                    n.graded = on ? nil : false
                    update { $0.replace(.question(n)) }
                }))
                .toggleStyle(.switch)
                .font(.system(size: 13))
                Text("Off: the right answer is still revealed, but it isn't counted in game scores, team scores or anyone's percentage.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            Button("Edit question…") { editing = EditingQuestion(question: q) }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func quizDetail(_ lesson: Lesson, blockId: UUID, setId: UUID) -> some View {
        let sets = store.library.questionSets(in: lesson.courseId)
        let set = sets.first { $0.id == setId }
        return VStack(alignment: .leading, spacing: 14) {
            Text("Quiz · its questions are asked one after another, with the countdown, shuffle and game options you choose when you present.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            Picker("Quiz", selection: Binding(get: { setId }, set: { new in update { $0.replace(.quiz(id: blockId, setId: new)) } })) {
                if set == nil { Text("Deleted quiz").tag(setId) }
                ForEach(sets) { s in Text("\(s.name) · \(s.questions.count) questions").tag(s.id) }
            }
            if let set {
                ForEach(Array(set.questions.enumerated()), id: \.element.id) { i, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(i + 1). \(q.text)").font(.system(size: 14, weight: .semibold))
                        Text(q.options.indices.map { k in "\(q.letter(k)) \(q.options[k])" + (q.correct == k ? " ✓" : "") }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
                }
            } else {
                Text("This quiz was deleted, so this block is skipped when you present.").foregroundStyle(Theme.wrong)
            }
        }
    }

    // MARK: Changes

    private func update(_ change: (inout Lesson) -> Void) {
        store.update { lib in
            guard var l = lib.lesson(lessonId) else { return }
            change(&l)
            lib.save(l)
        }
    }

    private func addPDF(_ url: URL, purpose: PDFPurpose, lesson: Lesson) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let deck = try PDFDeck(data: data)
            let file = try SlideStore.shared.savePDF(data, lessonId: lesson.id)
            let titles = deck.titles()
            switch purpose {
            case .addPictures:
                update { $0.attachPages(file: file, pageCount: deck.pageCount, aspect: deck.aspect(), titles: titles) }
            case .appendSlides:
                let texts = deck.texts()
                let slides = (0..<deck.pageCount).map { LessonItem.slide(LessonSlide(file: file, page: $0, title: titles[$0], text: texts[$0], aspect: deck.aspect($0))) }
                update { $0.insert(slides, after: selection ?? lesson.items.last?.id) }
            }
            if let l = store.library.lesson(lesson.id) { SlideStore.shared.prune(l) }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "That file isn't a PDF DashCards can read."
        }
    }
}

/// One cell of the filmstrip: a slide thumbnail, a question card, or a quiz block.
struct LessonItemCell: View {
    let lesson: Lesson
    let item: LessonItem
    let number: Int?
    let quiz: QuestionSet?

    var body: some View {
        HStack(spacing: 10) {
            Text(number.map(String.init) ?? "").font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.textFaint)
                .frame(width: 20, alignment: .trailing)
            switch item {
            case .slide(let s):
                SlideImage(slide: SlideRef(s, lessonId: lesson.id), matte: .black)
                    .frame(width: 128, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.line))
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title ?? "Slide \(number ?? 0)").font(.system(size: 13, weight: .medium)).lineLimit(2)
                    if s.notes != nil { Text("Notes").font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
                }
            case .question(let q):
                card(label: q.correct == nil ? "OPINION QUESTION" : q.isUngradedCheck ? "QUICK CHECK" : "QUESTION", title: q.text.isEmpty ? "Untitled question" : q.text,
                     sub: q.options.indices.map { q.letter($0) }.joined(separator: " "), icon: q.correct == nil ? "chart.bar" : "questionmark.square")
            case .quiz:
                card(label: "QUIZ", title: quiz?.name ?? "Deleted quiz",
                     sub: quiz.map { "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")" } ?? "skipped", icon: "list.bullet.rectangle")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private func card(label: String, title: String, sub: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Theme.accentText).frame(width: 128, height: 56)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.accentSoft))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.accentLine))
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(Theme.sectionLabel).tracking(0.44).foregroundStyle(Theme.accentText)
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                Text(sub).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
    }
}

/// Pick one of the course's quizzes to ask as a block.
struct QuizPickerSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    let onPick: (UUID) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.library.questionSets(in: courseId).filter { !$0.questions.isEmpty }) { s in
                    Button {
                        onPick(s.id)
                        dismiss()
                    } label: {
                        LabeledContent(s.name, value: "\(s.questions.count) question\(s.questions.count == 1 ? "" : "s")").contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Insert a quiz")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}

// MARK: - New lesson (import)

/// Make a lesson from a deck: a PowerPoint, Keynote or PDF file, or a Google Slides link.
/// Offers a quiz at the start.
struct NewLessonSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    let onCreated: (UUID) -> Void
    @State private var lessonId = UUID()
    @State private var name = ""
    @State private var deck: ImportedDeck?
    @State private var working: String?
    @State private var error: String?
    @State private var googleLink = ""
    @State private var picking: Picking?
    @State private var startQuiz: UUID?
    @State private var created = false

    enum Picking { case deck, pdf }

    var body: some View {
        let quizzes = store.library.questionSets(in: courseId).filter { !$0.questions.isEmpty }
        NavigationStack {
            Form {
                Section {
                    Button { picking = .deck } label: { Label("Choose a PowerPoint, Keynote or PDF file…", systemImage: "doc.richtext") }
                    HStack {
                        TextField("Google Slides link", text: $googleLink, prompt: Text("https://docs.google.com/presentation/…"))
                            #if os(iOS)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            #endif
                            .onSubmit { importGoogle() }
                        Button("Get slides") { importGoogle() }.disabled(googleLink.trimmingCharacters(in: .whitespaces).isEmpty || working != nil)
                    }
                    if let working { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(working).foregroundStyle(Theme.textMuted) } }
                    if let error { Text(error).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true) }
                    if let deck, !deck.needsPDF { Label(found(deck), systemImage: "checkmark.circle").foregroundStyle(Theme.right) }
                } header: {
                    Text("Slides")
                } footer: {
                    Text("For a Google Slides link, DashCards downloads that one deck from Google and nothing else. It needs to be shared as “Anyone with the link”.")
                }

                if let deck, deck.needsPDF { picturesSection(deck) }

                Section("Name") {
                    TextField("Lesson name", text: $name)
                }
                Section {
                    Picker("Add a quiz at the start?", selection: $startQuiz) {
                        Text("No").tag(UUID?.none)
                        ForEach(quizzes) { q in Text("\(q.name) · \(q.questions.count) questions").tag(UUID?.some(q.id)) }
                    }
                } footer: {
                    Text("You can add more questions between the slides after this: Insert ▸ Quiz, Opinion question or Question with an answer.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New lesson")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make lesson") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || working != nil)
                }
            }
            .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                          allowedContentTypes: picking == .pdf ? [.pdf] : UTType.slideDecks) { result in
                let what = picking
                picking = nil
                guard case .success(let url) = result else { return }
                if what == .pdf { addPDF(url) } else { importFile(url) }
            }
            .onDisappear { if !created { SlideStore.shared.deleteLesson(lessonId) } }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
    }

    private func picturesSection(_ deck: ImportedDeck) -> some View {
        Section {
            Text(deck.kind == .keynote
                 ? "DashCards can count this Keynote file's \(deck.slideCount) slides, but can't draw them or read their notes. Export the deck as a PDF, then choose it here."
                 : "DashCards read \(deck.slideCount) slides" + (deck.notesCount > 0 ? " and their speaker notes" : "") + ", but can't draw PowerPoint slides itself on this device. Export the deck as a PDF, then choose it here: the pages pair with the \(deck.notesCount > 0 ? "notes" : "slides") in order.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("PowerPoint: File ▸ Export ▸ PDF")
                Text("Keynote: File ▸ Export To ▸ PDF (on iPad: Share ▸ Export ▸ PDF)")
                Text("Google Slides: File ▸ Download ▸ PDF")
            }
            .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            Button("Choose the PDF…") { picking = .pdf }
                .buttonStyle(PrimaryButtonStyle(compact: true))
        } header: {
            Text("Add the slide pictures")
        } footer: {
            Text("Or skip it: until you add a PDF, each slide shows its title and text.")
        }
    }

    private func found(_ deck: ImportedDeck) -> String {
        var s = "\(deck.slideCount) slide\(deck.slideCount == 1 ? "" : "s")"
        if deck.notesCount > 0 { s += ", \(deck.notesCount) with speaker notes" }
        if deck.pdf == nil, let w = deck.pictureWidth { s += " · pictures \(w) px wide" }
        return s
    }

    private func importFile(_ url: URL) {
        error = nil
        working = "Reading \(url.lastPathComponent)…"
        Task {
            defer { working = nil }
            do {
                let d = try await DeckImporter.importFile(url, lessonId: lessonId)
                deck = d
                if name.isEmpty { name = d.name }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func importGoogle() {
        error = nil
        working = "Downloading from Google…"
        Task {
            defer { working = nil }
            do {
                let d = try await DeckImporter.importGoogle(googleLink, lessonId: lessonId)
                deck = d
                if name.isEmpty { name = d.name }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// The PDF export for a PowerPoint or Keynote file: its pages become the pictures, paired with the notes by order.
    private func addPDF(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            var withPictures = try DeckImporter.pdf(data, name: deck?.name ?? url.deletingPathExtension().lastPathComponent, lessonId: lessonId,
                                                     kind: deck?.kind ?? .pdf, outline: deck?.outline)
            withPictures.kind = deck?.kind ?? .pdf
            if let d = deck, let outline = d.outline, outline.orderKnown, withPictures.pdf?.pageCount != outline.slides.filter({ !$0.hidden }).count,
               withPictures.pdf?.pageCount != outline.slides.count {
                error = "The PDF has \(withPictures.pdf?.pageCount ?? 0) pages but the deck has \(outline.slides.count) slides, so some notes may sit on the wrong slide. Check them in the lesson."
            } else {
                error = nil
            }
            deck = withPictures
        } catch {
            self.error = "That file isn't a PDF DashCards can read."
        }
    }

    private func create() {
        var items = [LessonItem]()
        if let startQuiz { items.append(.quiz(id: UUID(), setId: startQuiz)) }
        items += (deck?.slides() ?? []).map(LessonItem.slide)
        var lesson = Lesson(id: lessonId, courseId: courseId, name: name.trimmingCharacters(in: .whitespaces), items: items)
        lesson.createdAt = Date()
        store.update { $0.save(lesson) }
        SlideStore.shared.prune(lesson)
        created = true
        onCreated(lessonId)
        dismiss()
    }
}

// MARK: - Present

/// Choose the class and the options, then present the lesson.
struct PresentLessonSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(\.dismiss) private var dismiss
    let lessonId: UUID
    @AppStorage("run.classId") private var classId = ""
    @AppStorage("run.timer") private var timerSec = 0
    @AppStorage("run.mode") private var mode = ScanMode.sweep.rawValue
    @AppStorage("run.showWaiting") private var showWaiting = false
    @AppStorage("run.shuffle") private var shuffleAnswers = false
    @AppStorage("run.teamRule") private var teamRule = ""
    @AppStorage("run.teamSource") private var teamSource = ""
    @AppStorage("run.teamCount") private var teamCount = 2
    /// Game mode is the lesson's own choice, off until the teacher turns it on for this lesson
    /// (it used to share the quizzes' "run.game", so a game quiz earlier made every lesson a game).
    @State private var game: Bool
    @State private var speedBonus: Bool
    @State private var pacing: ScoreboardPacing

    init(lessonId: UUID) {
        self.lessonId = lessonId
        let o = LessonPresentOptions(lessonId: lessonId)
        _game = State(initialValue: o.game)
        _speedBonus = State(initialValue: o.speedBonus)
        _pacing = State(initialValue: o.pacing)
    }

    var body: some View {
        let lib = store.library
        let lesson = lib.lesson(lessonId)
        let classes = lesson.map { lib.classes(in: $0.courseId) } ?? []
        let cls = classes.first { $0.id.uuidString == classId } ?? classes.first
        let questions = lesson.map { LessonPlan(lesson: $0, library: lib).questions.count } ?? 0
        NavigationStack {
            Form {
                Section {
                    Picker("Class", selection: Binding(get: { cls?.id.uuidString ?? "" }, set: { classId = $0 })) {
                        ForEach(classes) { c in Text("\(c.name) (\(lib.roster(c.id).count))").tag(c.id.uuidString) }
                    }
                } footer: {
                    Text(questions == 0 ? "This lesson has no questions yet, so nothing is saved to history."
                         : "Answers to its \(questions) question\(questions == 1 ? "" : "s") are saved to history as one session, so you can compare classes.")
                }
                Section("For the questions") {
                    Picker("Countdown", selection: $timerSec) {
                        Text("Off (I'll lock answers)").tag(0)
                        ForEach([10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) seconds").tag($0) }
                    }
                    Toggle("Shuffle answers (new letters each time)", isOn: $shuffleAnswers)
                    Toggle("Show who hasn't answered on the projector", isOn: $showWaiting)
                    Picker("Camera", selection: $mode) {
                        Text("Hold and sweep").tag(ScanMode.sweep.rawValue)
                        Text("On a stand").tag(ScanMode.stand.rawValue)
                    }
                }
                Section {
                    Toggle("Game mode: scores on the projector", isOn: $game)
                    if game {
                        Picker("Show the scoreboard", selection: $pacing) {
                            ForEach(ScoreboardPacing.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Bonus for answering fast", isOn: Binding(get: { speedBonus && timerSec > 0 }, set: { on in
                            speedBonus = on
                            if on && timerSec == 0 { timerSec = 20 }
                        }))
                        TeamGameOptions(classId: cls?.id)
                    }
                } header: {
                    Text("Game")
                } footer: {
                    Text(game ? gameFooter(lesson)
                              : "Off for this lesson. Turn it on to score the quiz questions; DashCards remembers it for this lesson.")
                }
                Section {
                    Button("Present to \(cls?.name ?? "the class")") { start(lesson, cls) }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .disabled(lesson == nil || cls == nil || (questions > 0 && lib.roster(cls?.id ?? UUID()).isEmpty))
                } footer: {
                    ProjectorDestination()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(lesson.map { "Present \($0.name)" } ?? "Present")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private func start(_ lesson: Lesson?, _ cls: ClassGroup?) {
        guard let lesson, let cls else { return }
        LessonPresentOptions(game: game, speedBonus: speedBonus, pacing: pacing).save(lessonId: lesson.id)
        var base = SessionController.Config(
            classGroup: cls, set: QuestionSet(courseId: lesson.courseId, name: lesson.name), title: store.library.displayName(cls),
            timerSec: timerSec, game: game, speedBonus: game && timerSec > 0 && speedBonus,
            scanMode: ScanMode(rawValue: mode) ?? .sweep,
            teamRule: game ? TeamRule(rawValue: teamRule) : nil,
            teamSource: TeamSource(rawValue: teamSource) ?? store.library.preferredTeamSource(for: cls.id), teamCount: max(2, teamCount),
            showWaiting: showWaiting, shuffleAnswers: shuffleAnswers)
        base.scoreboardPacing = pacing
        dismiss()
        runner.start(lesson: lesson, base: base)
    }

    private func gameFooter(_ lesson: Lesson?) -> String {
        let plan = lesson.map { LessonPlan(lesson: $0, library: store.library) }
        var s = "Scores add up across every scored question in the lesson, quizzes and questions with a right answer. Opinion questions and quick checks don't score."
        if plan?.hasScoredQuestions == false { s = "Nothing in this lesson scores yet: opinion questions and quick checks don't." }
        else if plan?.needsFinalLeaderboard == true { s += " The lesson doesn't end with a quiz, so a Leaderboard comes at the end." }
        return s
    }
}

/// A lesson's game settings, remembered per lesson on this device.
struct LessonPresentOptions {
    var game = false
    var speedBonus = false
    var pacing = ScoreboardPacing.endOfQuiz

    init(game: Bool, speedBonus: Bool, pacing: ScoreboardPacing) {
        self.game = game
        self.speedBonus = speedBonus
        self.pacing = pacing
    }

    init(lessonId: UUID) {
        let d = UserDefaults.standard, k = Self.key(lessonId)
        game = d.bool(forKey: k + ".game")
        speedBonus = d.bool(forKey: k + ".speed")
        pacing = ScoreboardPacing(rawValue: d.string(forKey: k + ".scoreboard") ?? "") ?? .endOfQuiz
    }

    func save(lessonId: UUID) {
        let d = UserDefaults.standard, k = Self.key(lessonId)
        d.set(game, forKey: k + ".game")
        d.set(speedBonus, forKey: k + ".speed")
        d.set(pacing.rawValue, forKey: k + ".scoreboard")
    }

    private static func key(_ id: UUID) -> String { "lesson.\(id.uuidString)" }
}
