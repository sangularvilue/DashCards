import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import DashCardsCore

// MARK: - A course's lessons

/// The lessons of a course (sidebar "Lessons" on Mac and iPad): a card per lesson with its
/// first slide, what's in it, when it was last presented, and Present / Edit.
struct CourseLessonList: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    @State private var path = [UUID]()
    @State private var showNew = false
    @State private var presenting: UUID?
    @State private var deleting: Lesson?
    @State private var sharing: ShareChoice?

    var body: some View {
        let lib = store.library
        let lessons = lib.lessons(in: courseId)
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Presentations").font(Theme.display(28))
                            Text("\(lib.course(courseId)?.name ?? "") · \(lessons.count) presentation\(lessons.count == 1 ? "" : "s")")
                                .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                        }
                        Spacer()
                        OpenSharedFileButton(title: "Open a shared file…", courseId: courseId, secondary: true).fixedSize()
                            .help("Add a presentation (or quizzes and tests) from a .dashcards file another teacher sent you")
                        Button { showNew = true } label: { Label("New presentation", systemImage: "plus") }
                            .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
                    }
                    if lessons.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280, maximum: 420), spacing: 20)], spacing: 20) {
                            ForEach(lessons) { l in
                                LessonCard(lesson: l, lastPresented: lastPresented(l, in: lib),
                                           open: { path = [l.id] }, present: { presenting = l.id }, share: { sharing = .presentation(l.id) },
                                           delete: { deleting = l })
                            }
                            Button { showNew = true } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: "plus").font(.system(size: 24, weight: .semibold))
                                    Text("New presentation").font(.system(size: 14, weight: .semibold))
                                    Text("A Google Slides link or a PDF")
                                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
                                }
                                .foregroundStyle(Theme.accentText)
                                .frame(maxWidth: .infinity, minHeight: 230)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(24)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationDestination(for: UUID.self) { LessonEditorView(lessonId: $0) }
            .sheet(isPresented: $showNew) { NewLessonSheet(courseId: courseId) { path = [$0] } }
            .sheet(item: $presenting) { PresentLessonSheet(lessonId: $0) }
            .shareSheet($sharing, library: lib)
            // A presentation just added from a shared file.
            .onChange(of: AppNavigator.shared.lessonToOpen, initial: true) { _, t in
                guard let t, t.courseId == courseId else { return }
                path = [t.lessonId]
                AppNavigator.shared.lessonToOpen = nil
            }
            .confirmationDialog("Delete \(deleting?.name ?? "this presentation")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete presentation", role: .destructive) {
                    if let id = deleting?.id {
                        store.update { $0.deleteLesson(id) }
                        SlideStore.shared.deleteLesson(id)
                    }
                    deleting = nil
                }
            } message: { Text("Its slides and questions go. Answers already given stay in History.") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.on.rectangle.angled").font(.system(size: 40)).foregroundStyle(Theme.accentText)
            Text("No presentations yet").font(Theme.display(22))
            Text("Import a deck, then drop a quiz at the start and a few questions along the way. You present it all from DashCards.")
                .font(.system(size: 14)).foregroundStyle(Theme.textMuted).multilineTextAlignment(.center).frame(maxWidth: 440)
            Button("Import a deck…") { showNew = true }.buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
            Text("Another teacher sent you a .dashcards file? Open a shared file… adds their presentation here.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.window))
    }

    private func lastPresented(_ l: Lesson, in lib: Library) -> String? {
        guard let s = lib.sessions(ofLesson: l.id).max(by: { $0.lastActiveAt < $1.lastActiveAt }) else { return nil }
        let cls = lib.classGroup(s.classId)?.name ?? "a class"
        return "Presented to \(cls) · \(s.lastActiveAt.formatted(.relative(presentation: .named)))"
    }
}

/// One lesson in the list.
struct LessonCard: View {
    let lesson: Lesson
    let lastPresented: String?
    let open: () -> Void
    let present: () -> Void
    let share: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        let questions = lesson.items.filter { $0.question != nil }.count
        let quizzes = lesson.items.filter { if case .quiz = $0 { true } else { false } }.count
        let firstSlide = lesson.items.lazy.compactMap { item -> LessonSlide? in if case .slide(let s) = item { s } else { nil } }.first
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if let firstSlide {
                            SlideImage(slide: SlideRef(firstSlide, lessonId: lesson.id))
                        } else {
                            Theme.accentSoft.overlay(Image(systemName: "rectangle.on.rectangle").font(.system(size: 30)).foregroundStyle(Theme.accentText))
                        }
                    }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    HStack(spacing: 6) {
                        if quizzes > 0 { chip("\(quizzes) QUIZ\(quizzes == 1 ? "" : "ZES")", teal: true) }
                        if questions > 0 { chip("\(questions) QUESTION\(questions == 1 ? "" : "S")", teal: false) }
                    }
                    .padding(10)
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 6) {
                Text(lesson.name).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                Text("\(lesson.slideCount) slide\(lesson.slideCount == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                Text(lastPresented ?? "Not presented yet").font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
                HStack(spacing: 8) {
                    Button(action: present) { Label("Present", systemImage: "play.fill").lineLimit(1) }
                        .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
                    Button("Edit", action: open).buttonStyle(SecondaryButtonStyle()).fixedSize()
                    Spacer()
                    Menu {
                        Button("Edit", action: open)
                        Button("Present…", action: present)
                        Button("Share…", action: share)
                        Divider()
                        Button("Delete…", role: .destructive, action: delete)
                    } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #endif
                    .menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("\(lesson.name) options")
                }
                .padding(.top, 4)
            }
            .padding(14)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hovering ? Theme.accent.opacity(0.6) : Theme.line))
        .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 10 : 4, y: 2)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Edit", action: open)
            Button("Present…", action: present)
            Button("Share…", action: share)
            Divider()
            Button("Delete…", role: .destructive, action: delete)
        }
    }

    private func chip(_ text: String, teal: Bool) -> some View {
        Text(text).font(.system(size: 10, weight: .bold)).tracking(0.6)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(Capsule().fill(teal ? Theme.accent : Theme.ink))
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

/// A lesson, laid out like the projector it's made for: the selected item big on a stage
/// (exactly as the class will see it, questions edited in place), its settings in an inspector
/// on the right, and the whole lesson along a timeline at the bottom (drag to reorder, + to insert).
struct LessonEditorView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(\.undoManager) private var undoManager
    let lessonId: UUID
    /// What's selected when it opens (the first slide or question otherwise).
    var initialSelection: UUID? = nil
    @State private var selection: UUID?
    @State private var pickingQuizAt: InsertPoint?
    @State private var pickingQuestionAt: InsertPoint?
    @State private var picking: FilePurpose?
    @State private var presenting = false
    @State private var sharing: ShareChoice?
    @State private var error: String?
    @State private var editingQuiz: UUID?
    /// Below the width where the inspector fits beside the stage: shown on request.
    @State private var showInspector = false
    @FocusState private var focus: LessonEditorFocus?

    struct InsertPoint: Identifiable { var index: Int; var id: Int { index } }
    enum FilePurpose: Equatable { case appendSlides(at: Int), addPictures, replace(UUID) }
    enum NewQuestion { case opinion, answer, quickCheck }

    private var edits: LessonEdits { LessonEdits(store: store, lessonId: lessonId, undoManager: undoManager) }

    var body: some View {
        if let lesson = store.library.lesson(lessonId) {
            GeometryReader { geo in
                if geo.size.width < 600 {
                    stacked(lesson, compact: true)
                } else if geo.size.width < 980 && geo.size.height > geo.size.width {
                    stacked(lesson, compact: false) // iPad portrait: the settings go under the stage
                } else {
                    regular(lesson, inspectorBeside: geo.size.width >= 980)
                }
            }
            .background(Theme.window)
            .background { shortcuts(lesson) }
            #if os(macOS)
            // ⌘V with a question selected in the timeline: a picture on the clipboard goes on the question.
            .onPasteCommand(of: QuestionImageImport.pasteTypes) { providers in pastePicture(providers) }
            #endif
            .navigationTitle(lesson.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheet(item: $pickingQuizAt) { at in
                QuizPickerSheet(courseId: lesson.courseId) { setId in
                    let item = LessonItem.quiz(id: UUID(), setId: setId)
                    edits.insert([item], at: at.index, name: "Insert Quiz")
                    selection = item.id
                }
            }
            .sheet(item: $pickingQuestionAt) { at in
                QuizQuestionPickerSheet(courseId: lesson.courseId) { question in
                    let q = question.lessonCopy
                    edits.insert([.question(q)], at: at.index, name: "Insert Question")
                    selection = q.id
                }
            }
            .sheet(item: $editingQuiz) { setId in
                NavigationStack {
                    QuestionSetEditor(setId: setId)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingQuiz = nil } } }
                }
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 600)
                #endif
            }
            .sheet(isPresented: $presenting) { PresentLessonSheet(lessonId: lessonId) }
            .shareSheet($sharing, library: store.library)
            .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                          allowedContentTypes: { if case .replace = picking { [.pdf, .image] } else { [.pdf] } }()) { result in
                let purpose = picking
                picking = nil
                guard case .success(let url) = result, let purpose else { return }
                addFile(url, purpose: purpose, lesson: lesson)
            }
            .alert("Couldn't add the slides", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .onAppear {
                if selection == nil { selection = initialSelection ?? lesson.items.first?.id }
                focus = .timeline
            }
            .onChange(of: selection) { old, _ in edits.tidy(old) }
            .onChange(of: lesson.items.map(\.id)) { _, ids in
                // Undo or another device removed what was selected.
                if let s = selection, !ids.contains(s) { selection = ids.first }
            }
        } else {
            ContentUnavailableView("This presentation was deleted", systemImage: "rectangle.on.rectangle")
        }
    }

    // MARK: Layouts

    /// Mac and iPad: top bar, stage with the inspector beside it, timeline along the bottom.
    private func regular(_ lesson: Lesson, inspectorBeside: Bool) -> some View {
        VStack(spacing: 0) {
            topBar(lesson, inspectorToggle: !inspectorBeside)
            Divider().overlay(Theme.line)
            HStack(spacing: 0) {
                stageColumn(lesson).padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                if inspectorBeside || showInspector {
                    Divider().overlay(Theme.line)
                    ScrollView { inspector(lesson).padding(16) }
                        .frame(width: 280)
                        .background(Theme.window)
                        .transition(.move(edge: .trailing))
                }
            }
            Divider().overlay(Theme.line)
            timeline(lesson, compact: false).frame(height: 150)
        }
    }

    /// iPhone and iPad portrait: the stage, then its settings, scrolling; the timeline stays at the bottom.
    private func stacked(_ lesson: Lesson, compact: Bool) -> some View {
        VStack(spacing: 0) {
            topBar(lesson, inspectorToggle: false, compact: compact)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    LessonStageScreen { h in stage(lesson, h: h) }
                        .aspectRatio(16 / 9, contentMode: .fit)
                    stageCaption(lesson)
                    quickButtons(lesson)
                    Divider().overlay(Theme.line).padding(.vertical, 4)
                    inspector(lesson)
                        .padding(compact ? 0 : 16)
                        .background { if !compact { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window) } }
                }
                .padding(compact ? 16 : 20)
            }
            .background(Theme.canvas)
            Divider().overlay(Theme.line)
            timeline(lesson, compact: compact).frame(height: compact ? 112 : 150)
        }
    }

    // MARK: Top bar

    private func topBar(_ lesson: Lesson, inspectorToggle: Bool, compact: Bool = false) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Presentation name", text: Binding(get: { lesson.name }, set: { v in edits.update { $0.name = v } }))
                    .textFieldStyle(.plain)
                    .font(.system(size: compact ? 17 : 20, weight: .bold))
                    .lineLimit(1)
                Text(summary(lesson)).font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            Menu {
                insertMenu(at: insertionIndex(lesson), lesson: lesson)
                Divider()
                Button("Slide pictures from a PDF (pairs pages with slides in order)…") { picking = .addPictures }
                    .disabled(lesson.slideCount == 0)
            } label: {
                if compact {
                    Label("Insert", systemImage: "plus").labelStyle(.iconOnly)
                } else {
                    Label("Insert", systemImage: "plus").labelStyle(.titleAndIcon)
                }
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Insert after the selected item")
            if inspectorToggle {
                Button { withAnimation(.easeOut(duration: 0.2)) { showInspector.toggle() } } label: {
                    Label("Details", systemImage: "sidebar.right")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(showInspector ? Theme.accentText : Theme.textMuted)
                .help(showInspector ? "Hide details" : "Show details")
            }
            if !compact {
                ProjectorThemeMenu(themeId: Binding(get: { lesson.themeId }, set: { v in edits.update { $0.themeId = v } }),
                                   defaultId: store.library.settings.presentationThemeId)
                    .menuStyle(.button)
                    .fixedSize()
                    .help("The projector theme for this presentation's questions")
            }
            Button { sharing = .presentation(lesson.id) } label: { Label("Share presentation…", systemImage: "square.and.arrow.up") }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textMuted)
                .help("Share this presentation with another teacher as a DashCards file")
                .disabled(lesson.items.isEmpty)
            Button { presenting = true } label: {
                Label(compact ? "Present" : "Present…", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .fixedSize()
            .disabled(lesson.items.isEmpty || runner.inSession)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, compact ? 16 : 20)
        .padding(.vertical, compact ? 10 : 12)
        .background(Theme.window)
    }

    private func summary(_ lesson: Lesson) -> String {
        let lib = store.library
        let questions = LessonPlan(lesson: lesson, library: lib).questions.count
        let course = lib.course(lesson.courseId)?.name
        let counts = "\(lesson.slideCount) slide\(lesson.slideCount == 1 ? "" : "s") · \(questions) question\(questions == 1 ? "" : "s")"
        return course.map { "\($0) · \(counts)" } ?? counts
    }

    /// Where Insert puts things: after the selected item, or at the end.
    private func insertionIndex(_ lesson: Lesson) -> Int {
        selection.flatMap { s in lesson.items.firstIndex { $0.id == s } }.map { $0 + 1 } ?? lesson.items.count
    }

    @ViewBuilder
    private func insertMenu(at index: Int, lesson: Lesson) -> some View {
        Button("Quiz…") { pickingQuizAt = InsertPoint(index: index) }
            .disabled(store.library.questionSets(in: lesson.courseId).allSatisfy { $0.questions.isEmpty })
        Button("Question from a quiz…") { pickingQuestionAt = InsertPoint(index: index) }
            .disabled(store.library.questionSets(in: lesson.courseId).allSatisfy { $0.questions.isEmpty })
        Button("Opinion question") { newQuestion(.opinion, at: index) }
        Button("Question with an answer") { newQuestion(.answer, at: index) }
        Button("Quick check (answer shown, doesn't count)") { newQuestion(.quickCheck, at: index) }
        Divider()
        Button("Slides from a PDF…") { picking = .appendSlides(at: index) }
    }

    // MARK: Stage

    private func selected(_ lesson: Lesson) -> LessonItem? {
        selection.flatMap { s in lesson.items.first { $0.id == s } }
    }

    private func stageColumn(_ lesson: Lesson) -> some View {
        VStack(spacing: 12) {
            LessonStageScreen { h in stage(lesson, h: h) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            stageCaption(lesson)
            quickButtons(lesson)
        }
        .contentShape(Rectangle())
        .onTapGesture { focus = .timeline } // click off the text: stop editing
    }

    /// The stage in the presentation's projector theme, so it's what the class will see.
    private func stage(_ lesson: Lesson, h: CGFloat) -> some View {
        let theme = ProjectorTheme(id: store.library.themeId(forLesson: lesson))
        return stageContent(lesson, h: h, theme: theme).environment(\.projectorTheme, theme)
    }

    @ViewBuilder
    private func stageContent(_ lesson: Lesson, h: CGFloat, theme: ProjectorTheme) -> some View {
        switch selected(lesson) {
        case .slide(let s)?:
            SlideImage(slide: SlideRef(s, lessonId: lesson.id), matte: theme.letterbox)
        case .question(let q)?:
            StageQuestionEditor(question: q, h: h, edits: edits, focus: $focus)
        case .quiz(_, let setId)?:
            StageQuiz(set: store.library.questionSets.first { $0.id == setId }, h: h) { editingQuiz = setId }
        case nil:
            ZStack {
                Color.black
                Text(lesson.items.isEmpty ? "Add slides from a PDF, a quiz or a question with Insert." : "Select something in the timeline.")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    @ViewBuilder
    private func stageCaption(_ lesson: Lesson) -> some View {
        Group {
            switch selected(lesson) {
            case .slide(let s)?:
                let ref = SlideRef(s, lessonId: lesson.id)
                if let raster = SlideStore.shared.rasterSize(ref), raster.width < 1280 {
                    Label("Low-resolution slide (\(Int(raster.width)) px wide): it may look soft on a projector. Import the deck's PDF export for a sharp picture (Insert ▸ Slide pictures from a PDF).",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.wrong)
                } else if s.file == nil {
                    Text("No picture yet: the projector shows this slide's title and text. Add pictures with Insert ▸ Slide pictures from a PDF.")
                } else if SlideStore.shared.isMissing(ref) {
                    Text("This slide's picture is on another device. Send it from there to see it here.")
                } else {
                    Text(s.page != nil ? "Drawn sharp at the projector's resolution" : "Shown as the class will see it")
                }
            case .question?:
                Text("Click the question or answers to edit them in place")
            case .quiz?:
                Text("Its questions are asked one after another, as the class sees any quiz")
            case nil:
                EmptyView()
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textFaint)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func quickButtons(_ lesson: Lesson) -> some View {
        if let item = selected(lesson), let i = lesson.items.firstIndex(where: { $0.id == item.id }) {
            let what = switch item {
            case .slide: "slide"
            case .question: "question"
            case .quiz: "quiz"
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { quickButtonPair(what, at: i + 1, lesson: lesson) }
                VStack(spacing: 8) { quickButtonPair(what, at: i + 1, lesson: lesson) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func quickButtonPair(_ what: String, at index: Int, lesson: Lesson) -> some View {
        Button { newQuestion(.answer, at: index) } label: { Label("Question after this \(what)", systemImage: "plus") }
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
        Button { pickingQuizAt = InsertPoint(index: index) } label: { Label("Quiz after this \(what)", systemImage: "plus") }
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .disabled(store.library.questionSets(in: lesson.courseId).allSatisfy { $0.questions.isEmpty })
    }

    /// A pasted picture onto the selected question.
    private func pastePicture(_ providers: [NSItemProvider]) {
        guard let id = selection, edits.lesson?.items.first(where: { $0.id == id })?.question != nil else { return }
        let edits = edits
        Task { @MainActor in
            guard let img = try? await QuestionImageImport.store(providers),
                  var q = edits.lesson?.items.first(where: { $0.id == id })?.question else { return }
            let name = q.image == nil ? "Add Picture" : "Replace Picture"
            q.image = img
            edits.setQuestion(q, undo: name)
        }
    }

    // MARK: Inspector and timeline

    private func inspector(_ lesson: Lesson) -> some View {
        LessonInspector(lesson: lesson, item: selected(lesson), edits: edits,
                        onDelete: delete, onDuplicate: duplicate,
                        onReplacePicture: { picking = .replace($0) },
                        onEditQuiz: { editingQuiz = $0 },
                        onSelect: { selection = $0 })
    }

    private func timeline(_ lesson: Lesson, compact: Bool) -> some View {
        let quizzes = Dictionary(store.library.questionSets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return LessonTimeline(lesson: lesson, quizzes: quizzes, selection: $selection, edits: edits, focus: $focus, compact: compact,
                              insertMenu: { insertMenu(at: $0, lesson: lesson) },
                              onDelete: delete, onDuplicate: duplicate)
    }

    /// ⌘D duplicates the selected question (even while typing in it).
    private func shortcuts(_ lesson: Lesson) -> some View {
        Button("Duplicate") { if let s = selection { duplicate(s) } }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(selected(lesson)?.question == nil)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    // MARK: Changes

    private func newQuestion(_ kind: NewQuestion, at index: Int) {
        var q = Question(text: "", options: ["", "", "", ""], correct: kind == .opinion ? nil : 0)
        if kind == .quickCheck { q.graded = false }
        // Settings ▸ Questions: new questions can start as quick checks.
        if kind == .answer { q.graded = store.library.settings.newQuestionGraded }
        edits.insert([.question(q)], at: index, name: kind == .opinion ? "Insert Opinion Question" : kind == .quickCheck ? "Insert Quick Check" : "Insert Question")
        selection = q.id
        DispatchQueue.main.async { focus = .question }
    }

    private func delete(_ id: UUID) {
        let next = edits.delete(id)
        if selection == id || selection == nil { selection = next }
        focus = .timeline
    }

    private func duplicate(_ id: UUID) {
        if let copy = edits.duplicate(id) { selection = copy }
    }

    private func addFile(_ url: URL, purpose: FilePurpose, lesson: Lesson) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if case .replace(let slideId) = purpose {
                try replacePicture(slideId, data: data, lesson: lesson)
                return
            }
            let deck = try PDFDeck(data: data)
            let file = try SlideStore.shared.savePDF(data, lessonId: lesson.id)
            let titles = deck.titles()
            switch purpose {
            case .addPictures:
                edits.change("Add Slide Pictures") { $0.attachPages(file: file, pageCount: deck.pageCount, aspect: deck.aspect(), titles: titles) }
            case .appendSlides(let at):
                let texts = deck.texts()
                let slides = (0..<deck.pageCount).map { LessonItem.slide(LessonSlide(file: file, page: $0, title: titles[$0], text: texts[$0], aspect: deck.aspect($0))) }
                edits.insert(slides, at: at, name: "Insert Slides")
                selection = slides.first?.id
            case .replace:
                break
            }
            if let l = store.library.lesson(lesson.id) { SlideStore.shared.prune(l) }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "That file isn't a PDF DashCards can read."
        }
    }

    /// A new picture for one slide: the first page of a PDF, or an image (kept as PNG).
    /// The old file stays until the next import, so ⌘Z can put it back.
    private func replacePicture(_ slideId: UUID, data: Data, lesson: Lesson) throws {
        guard var s = lesson.items.first(where: { $0.id == slideId })?.slide else { return }
        if let deck = try? PDFDeck(data: data) {
            s.file = try SlideStore.shared.savePDF(data, lessonId: lesson.id)
            s.page = 0
            s.aspect = deck.aspect(0)
        } else {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let png = pngData(img) else {
                throw SlidePictureError()
            }
            s.file = try SlideStore.shared.savePNG(png, lessonId: lesson.id, slideId: UUID())
            s.page = nil
            s.aspect = Double(img.width) / Double(max(1, img.height))
        }
        edits.setSlide(s, undo: "Replace Slide Picture")
    }

    private struct SlidePictureError: LocalizedError {
        var errorDescription: String? { "That file isn't a picture or PDF DashCards can read." }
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

/// Pick one question from one of the course's quizzes, to put in the presentation on its own
/// (a copy, like "Break into questions" makes; the quiz itself is unchanged).
struct QuizQuestionPickerSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    let onPick: (Question) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.library.questionSets(in: courseId).filter { !$0.questions.isEmpty }) { s in
                    NavigationLink {
                        questions(s)
                    } label: {
                        LabeledContent(s.name, value: "\(s.questions.count) question\(s.questions.count == 1 ? "" : "s")").contentShape(Rectangle())
                    }
                }
            }
            .navigationTitle("Insert a question")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 420)
        #endif
    }

    private func questions(_ set: QuestionSet) -> some View {
        List {
            ForEach(Array(set.questions.enumerated()), id: \.element.id) { i, q in
                Button {
                    onPick(q)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 10) {
                            Text(rich: "\(i + 1). " + (q.text.isEmpty ? "Untitled question" : q.text), weight: .semibold)
                            Spacer(minLength: 0)
                            if let img = q.image { QuestionImageThumb(image: img, side: 32) }
                        }
                        HStack(spacing: 6) {
                            ForEach(q.options.indices, id: \.self) { k in
                                LetterTile(letter: q.letter(k), size: 16, fill: q.correct == k ? Theme.right : Theme.ink)
                            }
                            Text(answerPreview(q)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(set.name)
    }

    private func answerPreview(_ q: Question) -> String {
        guard let c = q.correct, q.options.indices.contains(c) else { return "opinion" }
        let answer = RichText.plain(q.options[c])
        return q.isUngradedCheck ? "\(answer) · doesn't count" : answer
    }
}

// MARK: - New lesson (import)

/// Make a presentation from a Google Slides link or a PDF.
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
    @State private var picking = false
    @State private var startQuiz: UUID?
    @State private var created = false


    var body: some View {
        let quizzes = store.library.questionSets(in: courseId).filter { !$0.questions.isEmpty }
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Google Slides link", text: $googleLink, prompt: Text("https://docs.google.com/presentation/…"))
                            #if os(iOS)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            #endif
                            .onSubmit { importGoogle() }
                        Button("Get slides") { importGoogle() }.disabled(googleLink.trimmingCharacters(in: .whitespaces).isEmpty || working != nil)
                    }
                    Button { picking = true } label: { Label("Choose a PDF…", systemImage: "doc.richtext") }
                    if let working { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(working).foregroundStyle(Theme.textMuted) } }
                    if let error { Text(error).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true) }
                    if let deck { Label(found(deck), systemImage: "checkmark.circle").foregroundStyle(Theme.right) }
                } header: {
                    Text("Slides")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DashCards works with Google Slides links and PDFs. For a Google Slides link it downloads that one deck from Google and nothing else; the deck needs to be shared as “Anyone with the link”.")
                        Text("Using PowerPoint or Keynote? Export a PDF first, then choose it here. PowerPoint: File ▸ Export ▸ PDF. Keynote: File ▸ Export To ▸ PDF (on iPad: Share ▸ Export ▸ PDF).")
                    }
                }


                Section("Name") {
                    TextField("Presentation name", text: $name)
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
            .navigationTitle("New presentation")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make presentation") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || working != nil)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                importFile(url)
            }
            .onDisappear { if !created { SlideStore.shared.deleteLesson(lessonId) } }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
    }

    private func found(_ deck: ImportedDeck) -> String {
        var s = "\(deck.slideCount) slide\(deck.slideCount == 1 ? "" : "s")"
        if deck.notesCount > 0 { s += ", \(deck.notesCount) with speaker notes" }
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
    @AppStorage("run.attendance") private var takeAttendance = true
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
    @State private var confirmFresh = false

    init(lessonId: UUID) {
        self.lessonId = lessonId
        let o = LessonPresentOptions(lessonId: lessonId, defaults: AppSettings.shared.teaching)
        _game = State(initialValue: o.game)
        _speedBonus = State(initialValue: o.speedBonus)
        _pacing = State(initialValue: o.pacing)
    }

    var body: some View {
        let lib = store.library
        let lesson = lib.lesson(lessonId)
        let classes = lesson.map { lib.classes(in: $0.courseId) } ?? []
        let cls = classes.first { $0.id.uuidString == classId } ?? classes.first
        let planned = lesson.map { LessonPlan(lesson: $0, library: lib).questions } ?? []
        let questions = planned.count
        NavigationStack {
            Form {
                Section {
                    Picker("Class", selection: Binding(get: { cls?.id.uuidString ?? "" }, set: { classId = $0 })) {
                        ForEach(classes) { c in Text("\(c.name) (\(lib.roster(c.id).count))").tag(c.id.uuidString) }
                    }
                } footer: {
                    Text(questions == 0 ? "This presentation has no questions yet, so nothing is saved to history."
                         : "Answers to its \(questions) question\(questions == 1 ? "" : "s") are saved to history as one session, so you can compare classes.")
                }
                if let lesson {
                    Section {
                        ProjectorThemePicker(themeId: Binding(get: { lesson.themeId }, set: { v in setTheme(v, lesson: lesson) }),
                                             defaultId: lib.settings.presentationThemeId, swatchWidth: 104)
                            .padding(.vertical, 4)
                    } header: {
                        Text("Projector theme")
                    } footer: {
                        Text("How the questions look on the projector. It's kept with the presentation, on all your devices.")
                    }
                }
                Section("For the questions") {
                    Picker("Countdown", selection: $timerSec) {
                        Text("Off (I'll lock answers)").tag(0)
                        ForEach([10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) seconds").tag($0) }
                    }
                    Toggle("Shuffle answers (new letters each time)", isOn: $shuffleAnswers)
                    ShuffleSummary(questions: planned, on: shuffleAnswers)
                    Toggle("Take attendance first", isOn: $takeAttendance)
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
                              : "Off for this presentation. Turn it on to score the quiz questions; DashCards remembers it for this presentation.")
                }
                let cantStart = lesson == nil || cls == nil || (questions > 0 && lib.roster(cls?.id ?? UUID()).isEmpty)
                // Presented to this class before: carry on (the default), or start again from nothing.
                if let lesson, let cls, let earlier = lib.lastRun(ofLesson: lesson.id, classId: cls.id) {
                    let r = resumeInfo(lesson, earlier)
                    Section {
                        Button { start(lesson, cls, resume: true) } label: {
                            VStack(spacing: 3) {
                                Text("Resume")
                                Text("\(r.summary) · \(r.lastActive.formatted(.relative(presentation: .named)))")
                                    .font(.system(size: 12, weight: .regular)).opacity(0.9).lineLimit(2).multilineTextAlignment(.center)
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .keyboardShortcut(.defaultAction)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .disabled(cantStart)
                        Button { confirmFresh = true } label: {
                            Text("Start fresh (clears previous answers)…").foregroundStyle(Theme.wrong).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .disabled(cantStart)
                        .confirmationDialog("Start fresh with \(cls.name)?", isPresented: $confirmFresh, titleVisibility: .visible) {
                            Button("Start fresh", role: .destructive) {
                                store.update { $0.deleteRuns(ofLesson: lesson.id, classId: cls.id) }
                                start(lesson, cls, resume: false)
                            }
                        } message: {
                            Text(freshWarning(lesson, cls, r))
                        }
                    } header: {
                        Text("\(cls.name) has seen this presentation")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(r.finished
                                 ? "Resume goes back to the first slide with their answers kept: questions already asked show their results, and game scores carry on."
                                 : "Resume opens at \(r.whereLabel.lowercased()) with their answers kept: questions already asked show their results, the rest open as usual, and game scores carry on.")
                            ProjectorDestination()
                        }
                    }
                } else {
                    Section {
                        Button("Present to \(cls?.name ?? "the class")") { start(lesson, cls, resume: false) }
                            .buttonStyle(PrimaryButtonStyle(large: true))
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .disabled(cantStart)
                    } footer: {
                        ProjectorDestination()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(lesson.map { "Present \($0.name)" } ?? "Present")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }

    private func setTheme(_ id: String?, lesson: Lesson) {
        store.update { lib in
            guard var l = lib.lesson(lesson.id) else { return }
            l.themeId = id
            lib.save(l)
        }
    }

    /// Where the class's earlier run got to (with game mode's final leaderboard, as presented).
    private func resumeInfo(_ lesson: Lesson, _ earlier: Session) -> LessonResume {
        var plan = LessonPlan(lesson: lesson, library: store.library)
        if game && store.library.settings.finalLeaderboard { plan.addFinalLeaderboardIfNeeded() }
        return plan.resume(earlier)
    }

    private func freshWarning(_ lesson: Lesson, _ cls: ClassGroup, _ r: LessonResume) -> String {
        let runs = store.library.runs(ofLesson: lesson.id, classId: cls.id).count
        let what = r.answered == 0 ? "where they got to" : "their answers to \(r.answered) question\(r.answered == 1 ? "" : "s")"
        return "This deletes \(what) from history\(runs > 1 ? " (\(runs) earlier runs)" : ""), so they don't count twice in the class's results, and starts again from the first slide. It can't be undone."
    }

    private func start(_ lesson: Lesson?, _ cls: ClassGroup?, resume: Bool) {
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
        base.themeId = store.library.themeId(forLesson: lesson)
        dismiss()
        runner.start(lesson: lesson, base: base, resume: resume)
    }

    private func gameFooter(_ lesson: Lesson?) -> String {
        let plan = lesson.map { LessonPlan(lesson: $0, library: store.library) }
        var s = "Scores add up across every scored question in the presentation, quizzes and questions with a right answer. Opinion questions and quick checks don't score."
        if plan?.hasScoredQuestions == false { s = "Nothing in this presentation scores yet: opinion questions and quick checks don't." }
        else if plan?.needsFinalLeaderboard == true && store.library.settings.finalLeaderboard { s += " The presentation doesn't end with a quiz, so a Leaderboard comes at the end." }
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

    /// This presentation's remembered choices; the scoreboard pacing starts from Settings until one is chosen.
    init(lessonId: UUID, defaults: TeachingSettings = TeachingSettings()) {
        let d = UserDefaults.standard, k = Self.key(lessonId)
        game = d.bool(forKey: k + ".game")
        speedBonus = d.bool(forKey: k + ".speed")
        pacing = ScoreboardPacing(rawValue: d.string(forKey: k + ".scoreboard") ?? "") ?? defaults.scoreboardPacing
    }

    func save(lessonId: UUID) {
        let d = UserDefaults.standard, k = Self.key(lessonId)
        d.set(game, forKey: k + ".game")
        d.set(speedBonus, forKey: k + ".speed")
        d.set(pacing.rawValue, forKey: k + ".scoreboard")
    }

    private static func key(_ id: UUID) -> String { "lesson.\(id.uuidString)" }
}
