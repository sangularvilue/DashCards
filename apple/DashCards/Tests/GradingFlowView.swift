import SwiftUI
import DashCardsCore

/// Where the teacher is in grading: the start screen, the unclear bubbles, or the written questions.
enum GradingScreen: Hashable { case start, bubbles, written }

/// What pressing Grade shows: a short start screen, then three steps.
/// 1. Bubbles the scanner wasn't sure of, one at a time, with the scan.
/// 2. Fill in the blank and short answers, question by question.
/// 3. Essays.
struct GradingFlowView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    @Binding var screen: GradingScreen
    @Binding var itemId: UUID?
    @Binding var studentId: UUID?
    let seeResults: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if screen != .start {
                stepBar
                Divider().overlay(Theme.line)
            }
            switch screen {
            case .start:
                GradingStartView(ctx: ctx, open: open, seeResults: seeResults)
            case .bubbles:
                BubbleCheckView(ctx: ctx, next: afterBubbles)
            case .written:
                GradeByQuestionView(ctx: ctx, questionList: ctx.writtenItems, itemId: $itemId, studentId: $studentId, seeResults: seeResults)
            }
        }
    }

    /// The steps this test has (a test without essays has no essay step).
    private var steps: [GradingStep] { GradingStep.allCases.filter { !ctx.items(for: $0).isEmpty } }

    private var currentStep: GradingStep? {
        switch screen {
        case .start: nil
        case .bubbles: .bubbles
        case .written: ctx.test.items.first { $0.id == itemId }.map(GradingStep.init(for:)) ?? .written
        }
    }

    private func open(_ step: GradingStep) {
        switch step {
        case .bubbles:
            screen = .bubbles
        case .written, .essays:
            let lib = store.library
            let items = ctx.items(for: step)
            let it = items.first { i in ctx.students.contains { ctx.waiting($0.id, on: i, in: lib) } } ?? items.first
            itemId = it?.id
            studentId = it.flatMap { ctx.nextWaiting(after: nil, on: $0, in: lib) ?? ctx.students(on: $0.id).first }?.id
            screen = .written
        }
    }

    /// After the bubbles: the first written step with answers waiting, or the results.
    private var afterBubbles: FinishAction {
        let lib = store.library
        for step in [GradingStep.written, .essays] where !ctx.items(for: step).isEmpty && !ctx.isDone(step, in: lib) {
            return FinishAction(label: step == .written ? "Next: short answers →" : "Next: essays →") { open(step) }
        }
        return FinishAction(label: "See results →", action: seeResults)
    }

    private var stepBar: some View {
        let lib = store.library
        return HStack(spacing: 6) {
            Button { screen = .start } label: {
                Label("All steps", systemImage: "chevron.left").labelStyle(CompactLabelStyle(iconOnly: false))
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.accentText)
            .fixedSize()
            .help("Back to the start: what's done and what's left")
            Divider().frame(height: 16).padding(.horizontal, 4)
            ViewThatFits(in: .horizontal) {
                pills(lib, short: false)
                pills(lib, short: true)
            }
            Spacer(minLength: 0)
            let left = Transcriber.shared.pending(test: ctx.test.id)
            if left > 0 {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    ViewThatFits(in: .horizontal) {
                        Text("Reading handwriting · \(left) left")
                        Text("\(left)")
                    }
                    .lineLimit(1)
                }
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit()
                .help("Written answers are read in the background, in grading order. Grade anything meanwhile.")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.window)
    }

    private func pills(_ lib: Library, short: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                let on = currentStep == step
                let done = ctx.isDone(step, in: lib)
                Button { open(step) } label: {
                    HStack(spacing: 5) {
                        Text(done ? "✓" : "\(i + 1)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                            .foregroundStyle(done ? Theme.right : (on ? Theme.accentText : Theme.textFaint))
                        if !short || on { Text(step.title).font(.system(size: 12, weight: on ? .semibold : .regular)) }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .foregroundStyle(on ? Theme.accentText : Theme.textMuted)
                    .background(Capsule().fill(on ? Theme.accentSoft : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(step.title)
            }
        }
    }
}

// MARK: - Start

/// What's done and what's left, in three steps, with one button to carry on.
struct GradingStartView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let open: (GradingStep) -> Void
    let seeResults: () -> Void

    var body: some View {
        let lib = store.library
        let steps = GradingStep.allCases.filter { !ctx.items(for: $0).isEmpty }
        let next = steps.first { !ctx.isDone($0, in: lib) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(next == nil ? "Everything's graded" : "Grading").font(.system(size: 22, weight: .bold)).tracking(-0.2)
                    Text(scanSummary(lib)).font(.system(size: 13)).foregroundStyle(Theme.textMuted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Panel(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                            if i > 0 { Divider().overlay(Theme.line) }
                            row(i + 1, step, lib, isNext: step == next)
                        }
                    }
                }
                handwritingLine(lib)
                if let next {
                    Button { open(next) } label: { Text("Continue grading →") }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("See results →", action: seeResults)
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .keyboardShortcut(.defaultAction)
                }
                Text("Every mark saves as you go.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            .padding(24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if ctx.test.items.isEmpty { ContentUnavailableView("This test has no questions yet", systemImage: "doc.text") }
        }
    }

    private func scanSummary(_ lib: Library) -> String {
        let n = ctx.students.count
        let scanned = ctx.students.filter { ctx.submission($0.id, in: lib)?.pagesScanned.isEmpty == false }
        let missing = scanned.filter { e in
            (ctx.submission(e.id, in: lib)?.pagesScanned.count ?? 0) < ctx.pageCount(for: e, in: lib)
        }.count
        var parts = ["\(scanned.count) of \(n) students scanned" + (ctx.multiClass ? " in \(ctx.classes.count) classes" : "")]
        if missing > 0 { parts.append("\(missing) missing a page") }
        return parts.joined(separator: " · ")
    }

    /// "Reading handwriting · 120 of 182 answers", with a thin bar; a ✓ once it's all read.
    @ViewBuilder private func handwritingLine(_ lib: Library) -> some View {
        let h = ctx.handwriting(in: lib)
        let left = Transcriber.shared.pending(test: ctx.test.id)
        if h.total > 0 {
            HStack(spacing: 10) {
                if left == 0 && h.read == h.total {
                    Label("Handwriting read · \(h.total) answer\(h.total == 1 ? "" : "s")", systemImage: "checkmark")
                        .foregroundStyle(Theme.right)
                } else if left > 0 {
                    Text("Reading handwriting · \(h.read) of \(h.total) answers").foregroundStyle(Theme.textMuted)
                    ProgressLine(fraction: Double(h.read) / Double(h.total)).frame(maxWidth: 140)
                } else {
                    Text("Handwriting read · \(h.read) of \(h.total) answers (the other scans are on another device)").foregroundStyle(Theme.textMuted)
                }
            }
            .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
            .help("Written answers are read in the background, fill-ins first, so you can check bubbles and grade while it works.")
        }
    }

    private func row(_ number: Int, _ step: GradingStep, _ lib: Library, isNext: Bool) -> some View {
        let done = ctx.isDone(step, in: lib)
        let items = ctx.items(for: step)
        let detail: String
        let status: String
        let fraction: Double
        var started = false
        switch step {
        case .bubbles:
            let read = ctx.bubblesRead(in: lib), unclear = ctx.unclearBubbles(in: lib).count
            detail = "Multiple choice and true or false · \(items.count) question\(items.count == 1 ? "" : "s")"
            status = read == 0 ? "No pages scanned yet" : unclear == 0 ? "\(read) read · none unclear" : "\(read) read · \(unclear) unclear"
            fraction = read == 0 ? 0 : Double(read - unclear) / Double(read)
            started = false
        case .written, .essays:
            let kinds = Array(Set(items.map(\.kind))).sorted { $0.rawValue < $1.rawValue }
            let what = step == .essays ? "Essay" : kinds.count > 1 ? "Fill in the blank and short answer" : (kinds.first?.name ?? "")
            detail = "\(what) · \(items.count) question\(items.count == 1 ? "" : "s")"
            let p = ctx.progress(step, in: lib)
            status = p.total == 0 ? "Nothing scanned yet" : "\(p.done) of \(p.total) answers graded"
            fraction = p.total == 0 ? 0 : Double(p.done) / Double(p.total)
            started = p.done > 0
        }
        return HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle().fill(done ? Theme.right : isNext ? Theme.accent : Theme.canvas)
                Circle().strokeBorder(done || isNext ? .clear : Theme.lineStrong)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 13, weight: .bold)).monospacedDigit()
                        .foregroundStyle(isNext ? .white : Theme.textMuted)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(2)
                HStack(spacing: 10) {
                    Text(status).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(done ? Theme.right : Theme.text).lineLimit(1).fixedSize()
                    ProgressLine(fraction: fraction, done: done).frame(minWidth: 0, maxWidth: 140)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(done ? "Review" : started ? "Continue" : "Start") { open(step) }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Step 1: unclear bubbles

/// Bubbles the scanner wasn't sure of, one at a time: the student's marks as
/// scanned, the question, and a button for each answer (or blank). Choosing
/// saves (scored against the key) and moves on.
struct BubbleCheckView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let next: FinishAction

    private struct Pair: Hashable { let student: UUID; let item: UUID }
    /// Taken when the step opens, so answered ones stay in place for Back.
    @State private var queue: [Pair] = []
    @State private var index = 0
    @State private var loaded = false
    @State private var paper: MarkSheetTarget?
    @FocusState private var focused: Bool

    var body: some View {
        let lib = store.library
        GeometryReader { geo in
            let compact = geo.size.width < 640
            VStack(spacing: 0) {
                header(lib)
                Divider().overlay(Theme.line)
                ScrollView {
                    Group {
                        if index < queue.count, let e = ctx.students.first(where: { $0.id == queue[index].student }),
                           let item = ctx.test.items.first(where: { $0.id == queue[index].item }) {
                            card(e, item, lib, compact: compact)
                        } else {
                            done(lib)
                        }
                    }
                    .padding(compact ? 16 : 24)
                    .frame(maxWidth: 780)
                    .frame(maxWidth: .infinity)
                }
                if !queue.isEmpty {
                    Divider().overlay(Theme.line)
                    footer
                }
            }
        }
        .background(Theme.canvas)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { handle($0) }
        .markSheetPresenter($paper)
        .onAppear {
            if !loaded {
                queue = ctx.unclearBubbles(in: lib).map { Pair(student: $0.student.id, item: $0.item.id) }
                loaded = true
            }
            focused = true
        }
    }

    private func header(_ lib: Library) -> some View {
        HStack(spacing: 12) {
            Text("\(ctx.bubblesRead(in: lib)) bubble answers read · \(queue.count) unclear")
                .font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                Text("Pick what they meant. Points follow the key.")
                Color.clear.frame(width: 0, height: 0)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.window)
    }

    private func card(_ e: Enrollment, _ item: TestItem, _ lib: Library, compact: Bool) -> some View {
        let r = ctx.response(e.id, item.id, in: lib)
        let decided = r?.needsReview == false
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Question \(ctx.number(of: item.id)) · \(item.kind.name)")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(ctx.label(e, on: item.id) + (ctx.classLabel(e).map { " · \($0)" } ?? ""))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted).lineLimit(1)
                ShowPaperButton {
                    paper = MarkSheetTarget(testId: ctx.test.id, enrollmentId: e.id, label: ctx.anonymous ? ctx.label(e, on: item.id) : nil)
                }
            }
            BubbleMarks(ctx: ctx, item: item, student: e)
            if !decided {
                Text(BubbleMarks.reading(r)).font(.system(size: 13)).foregroundStyle(Theme.wrong)
            }
            HStack(alignment: .top, spacing: 12) {
                ExpandablePrompt(text: item.prompt.isEmpty ? "No question text" : item.prompt, size: 15, lines: 2)
                    .id(item.id)
                if let img = item.image { QuestionImageThumb(image: img, side: 64) }
            }
            VStack(spacing: 8) {
                ForEach(item.options.indices, id: \.self) { k in
                    optionRow(tile: AnyView(LetterTile(letter: optionLetter(item, k), size: 30)), text: item.options[k],
                              key: "\(k + 1)", isKey: item.correct == k, chosen: decided && r?.choice == k, compact: compact) {
                        choose(e, item, k)
                    }
                }
                optionRow(tile: AnyView(BlankTile(size: 30)), text: "No answer (blank, or more than one marked)", key: "0", isKey: false,
                          chosen: decided && r?.choice == nil, compact: compact) {
                    choose(e, item, nil)
                }
            }
        }
    }

    private func optionRow(tile: AnyView, text: String, key: String, isKey: Bool, chosen: Bool, compact: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                tile
                Text(rich: text).font(.system(size: 16, weight: chosen ? .semibold : .regular)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isKey {
                    Text("✓ key").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.right).fixedSize()
                }
                if chosen {
                    Text("Chosen").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText).fixedSize()
                }
                if !compact {
                    Text(key).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.textFaint)
                        .frame(width: 20, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line))
                }
            }
            .padding(.horizontal, 12).frame(minHeight: compact ? 54 : 50)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(chosen ? Theme.accentSoft : Theme.window))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(chosen ? Theme.accentLine : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func done(_ lib: Library) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(Theme.right)
            Text(queue.isEmpty ? "No unclear bubbles" : "All \(queue.count) unclear bubble\(queue.count == 1 ? "" : "s") checked")
                .font(.system(size: 18, weight: .semibold))
            Text("\(ctx.bubblesRead(in: lib)) bubble answers are scored against the key.")
                .font(.system(size: 13)).foregroundStyle(Theme.textMuted).monospacedDigit()
            Button(next.label, action: next.action)
                .buttonStyle(PrimaryButtonStyle(large: true))
                .frame(maxWidth: 360)
                .padding(.top, 6)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { move(-1) } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(index == 0)
                .help("The one before (←)")
            Spacer(minLength: 8)
            Text("\(min(index + 1, queue.count)) / \(queue.count)")
                .font(Theme.display(16)).monospacedDigit()
            Spacer(minLength: 8)
            Button { move(1) } label: { Label("Skip", systemImage: "chevron.right").labelStyle(TrailingIconLabelStyle()) }
                .disabled(index >= queue.count)
                .help("Leave this one for now (→)")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.accentText)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Theme.window)
    }

    private func move(_ by: Int) { index = min(max(0, index + by), queue.count) }

    private func choose(_ e: Enrollment, _ item: TestItem, _ k: Int?) {
        store.edit(ctx, e.id, item.id) { $0.choose(k, on: item) }
        move(1)
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        switch press.key {
        case .leftArrow: move(-1); return .handled
        case .rightArrow: move(1); return .handled
        case .return where index >= queue.count: next.action(); return .handled
        default: break
        }
        guard index < queue.count, let d = press.characters.first?.wholeNumberValue,
              let e = ctx.students.first(where: { $0.id == queue[index].student }),
              let item = ctx.test.items.first(where: { $0.id == queue[index].item }) else { return .ignored }
        if d == 0 { choose(e, item, nil) } else if d <= item.options.count { choose(e, item, d - 1) } else { return .ignored }
        return .handled
    }
}

/// The question as the student marked it, cut from the scan; or how to get that picture.
struct BubbleMarks: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let item: TestItem
    let student: Enrollment
    @State private var image: Image?

    /// What the scanner made of it, in words.
    static func reading(_ r: ItemResponse?) -> String {
        guard let r else { return "Not scanned yet. Pick what they chose." }
        if !r.needsReview { return r.choice == nil ? "Read as blank." : "Read from the bubbles." }
        return r.choice == nil ? "Two bubbles look filled. Which did they mean?" : "Only a faint mark. Did they mean it?"
    }

    var body: some View {
        let lib = store.library
        let rel = ctx.response(student.id, item.id, in: lib)?.image
        let url = rel.map(TestScanStore.url(for:)).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        Group {
            if let url {
                ZStack {
                    if let image {
                        image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView().frame(height: 120)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line))
                .task(id: url) { image = await ScanImageCache.load(url, trim: false) }
                .accessibilityLabel("The question as the student marked it")
            } else {
                let page = ctx.page(of: item.id, for: student, in: lib)
                HStack(spacing: 12) {
                    Image(systemName: "doc.viewfinder").font(.system(size: 22)).foregroundStyle(Theme.textFaint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rel != nil ? "The scan is on another device" : page.map { "Rescan page \($0) to see the marks" } ?? "Rescan the page to see the marks")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Pages scanned before this version keep no picture of the bubbles. You can still choose below.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(Theme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
    }
}

/// The tile for "left blank": an outlined square with a dash, beside the letter tiles.
struct BlankTile: View {
    var size: CGFloat = 30
    var body: some View {
        Text("–")
            .font(Theme.display(size * 0.5))
            .foregroundStyle(Theme.textMuted)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Theme.window))
            .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(Theme.lineStrong, lineWidth: 1.5))
    }
}

/// Title first, then the icon ("Skip ›").
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

// MARK: - Students

/// Every student at a glance, across the course: score so far, what's left, flags, and missing pages.
/// With names showing (and several classes), a Class column and a filter by class.
struct GradingStudentsView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    /// Grade this student (their first question still to grade).
    let open: (UUID) -> Void
    /// Show one class (names showing only: a class can give a student away).
    @State private var classFilter: UUID?

    private var showClass: Bool { !ctx.anonymous && ctx.multiClass }

    var body: some View {
        let lib = store.library
        let filter = showClass ? classFilter : nil
        let shown = ctx.students.filter { filter == nil || $0.classId == filter }
        GeometryReader { geo in
            let narrow = geo.size.width < 600
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if showClass { filterBar(shown.count) }
                    Panel(padding: 0) {
                        LazyVStack(spacing: 0) {
                            row(header(narrow: narrow).map { AnyView(Text($0)) }, header: true, narrow: narrow)
                            ForEach(shown) { e in
                                Divider().overlay(Theme.line)
                                Button { open(e.id) } label: { studentRow(e, lib, narrow: narrow).contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .help("Grade this student's answers")
                            }
                            if ctx.students.isEmpty {
                                Text(ctx.isCourse ? "No students in this course yet." : "No students in this class yet.")
                                    .foregroundStyle(Theme.textFaint).padding(16)
                            }
                        }
                    }
                    Text(ctx.anonymous
                         ? "Numbers here stay put; while grading, each question shuffles them again." + (ctx.multiClass ? " Classes show with names." : "")
                         : "Click a student to grade their answers.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                .padding(narrow ? 12 : 20)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func filterBar(_ count: Int) -> some View {
        HStack(spacing: 10) {
            Picker("Class", selection: $classFilter) {
                Text("All classes").tag(UUID?.none)
                ForEach(ctx.classes) { c in Text(c.name).tag(Optional(c.id)) }
            }
            .fixedSize()
            Text("\(count) student\(count == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
            Spacer(minLength: 0)
        }
    }

    private func header(narrow: Bool) -> [String] {
        (showClass && !narrow ? ["Student", "Class"] : ["Student"]) + ["Score", "Left", "Flags", "Pages"]
    }

    private func studentRow(_ e: Enrollment, _ lib: Library, narrow: Bool) -> some View {
        let test = ctx.test
        let s = ctx.submission(e.id, in: lib)
        let score = s?.score(on: test)
        let left = TestResults.leftToGrade(test, s)
        let flags = TestResults.flagCount(s)
        let pages = pagesText(e, s, lib)
        let who = AnyView(HStack(spacing: 8) {
            if !ctx.anonymous { CardChip(number: e.card) }
            VStack(alignment: .leading, spacing: 0) {
                Text(ctx.label(e)).fontWeight(.medium).lineLimit(1)
                if narrow, let c = ctx.classLabel(e) { Text(c).font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1) }
            }
        })
        let cls: [AnyView] = showClass && !narrow ? [AnyView(Text(ctx.className(e.classId)).foregroundStyle(Theme.textMuted))] : []
        return row([who] + cls + [
            AnyView(Text(score.map { "\(formatPoints($0.points)) / \(formatPoints(test.totalPoints))" } ?? "–").fontWeight(.medium)),
            AnyView(Text(s == nil ? "–" : left == 0 ? "✓ Done" : "\(left)").foregroundStyle(left == 0 ? Theme.right : Theme.text)),
            AnyView(Text(flags == 0 ? "" : "⚑ \(flags)").foregroundStyle(Theme.wrong)),
            AnyView(Text(pages.text).foregroundStyle(pages.warn ? Theme.wrong : Theme.textFaint)),
        ], header: false, narrow: narrow)
    }

    private func pagesText(_ e: Enrollment, _ s: TestSubmission?, _ lib: Library) -> (text: String, warn: Bool) {
        guard let s, !s.pagesScanned.isEmpty else { return ("Not scanned", true) }
        let all = Set(1...max(1, ctx.pageCount(for: e, in: lib)))
        let missing = all.subtracting(s.pagesScanned).sorted()
        if missing.isEmpty { return ("All pages", false) }
        if missing.count == 1 { return ("Missing page \(missing[0])", true) }
        return ("Missing \(missing.count) pages", true)
    }

    private func row(_ cells: [AnyView], header: Bool, narrow: Bool) -> some View {
        let widths: [CGFloat?] = narrow ? [nil, 84, 56, 44] : (showClass ? [nil, 120, 100, 70, 56, 130] : [nil, 100, 70, 56, 130])
        return HStack(spacing: 8) {
            ForEach(widths.indices, id: \.self) { i in
                cells[i]
                    .font(header ? .system(size: 11, weight: .medium) : .system(size: 13))
                    .foregroundStyle(header ? Theme.textFaint : Theme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: widths[i] == nil ? .infinity : widths[i], alignment: .leading)
                    .frame(width: widths[i], alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, header ? 8 : 9)
    }
}
