import SwiftUI
import DashCardsCore

/// The teacher's screen while presenting a lesson (presenter view): the current
/// slide or question large, the next one small, speaker notes, elapsed time and
/// every step to jump to. Questions run in the same live session screen as a quiz.
struct LessonPresenterView: View {
    @Bindable var lesson: LessonController
    let onEnd: () -> Void
    @Environment(SessionRunner.self) private var runner
    @State private var showSteps = false
    @State private var confirmFresh = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 900
            VStack(spacing: 0) {
                header(wide: wide)
                Divider().overlay(Theme.line)
                if wide {
                    HStack(spacing: 0) {
                        stepList.frame(width: 250)
                        Divider().overlay(Theme.line)
                        current(wide: true)
                        Divider().overlay(Theme.line)
                        sideColumn.frame(width: min(320, geo.size.width * 0.24))
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            current(wide: false)
                            nextCard
                            notesCard
                        }
                        .padding(lesson.isAsking ? 0 : 16)
                    }
                }
            }
            .background(Theme.canvas)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .background {
            // → , Space, Page Down: on. ← , Page Up: back. Presentation clickers send these keys.
            Group {
                Button("") { lesson.advance() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { lesson.advance() }.keyboardShortcut(.space, modifiers: [])
                Button("") { lesson.advance() }.keyboardShortcut(.pageDown, modifiers: [])
                Button("") { lesson.back() }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { lesson.back() }.keyboardShortcut(.pageUp, modifiers: [])
                Button("") { onEnd() }.keyboardShortcut(".", modifiers: .command)
            }
            .opacity(0)
        }
        .sheet(isPresented: $showSteps) {
            NavigationStack {
                List { stepRows(dismissing: true) }
                    .navigationTitle(lesson.lesson.name)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSteps = false } } }
            }
        }
    }

    // MARK: Header

    @ViewBuilder
    private func header(wide: Bool) -> some View {
        if wide {
            HStack(spacing: 14) {
                titleBlock
                Spacer(minLength: 12)
                if lesson.resumed { resumedControl }
                ProjectorStatus(compact: true).fixedSize()
                PhoneCameraMenu()
                navButtons(list: false)
                Button("End presentation", action: onEnd).buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Theme.window)
        } else {
            // A phone: two rows, so nothing gets squeezed.
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    titleBlock
                    Spacer(minLength: 8)
                    Button("End presentation", action: onEnd).buttonStyle(SecondaryButtonStyle()).fixedSize()
                }
                HStack { ProjectorStatus(compact: true); Spacer(); navButtons(list: true) }
                HStack { PhoneCameraMenu(); Spacer(); if lesson.resumed { resumedControl } }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Theme.window)
        }
    }

    /// A resumed run: say so, with a way to throw the earlier answers away and start again.
    private var resumedControl: some View {
        HStack(spacing: 4) {
            Text("Resumed ·").foregroundStyle(Theme.textFaint)
            Button("Start fresh…") { confirmFresh = true }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accentText)
        }
        .font(.system(size: 12))
        .fixedSize()
        .help("This class's earlier answers to the presentation are kept. Start fresh clears them.")
        .confirmationDialog("Start fresh with \(lesson.session.config.classGroup.name)?", isPresented: $confirmFresh, titleVisibility: .visible) {
            Button("Start fresh", role: .destructive) { runner.startFresh() }
        } message: {
            let n = lesson.session.session.asked.count
            Text("This deletes the class's answers to this presentation\(n > 0 ? " (\(n) question\(n == 1 ? "" : "s"))" : "") from history, so they don't count twice, and starts again from the first slide. It can't be undone.")
        }
    }

    private var titleBlock: some View {
        HStack(spacing: 12) {
            DashCardsMark(size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(lesson.lesson.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("\(lesson.session.config.classGroup.name) · \(elapsed(ctx.date))")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textFaint).lineLimit(1)
                }
            }
        }
    }

    private func navButtons(list: Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(lesson.position + 1) of \(lesson.steps.count)").font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.textMuted).fixedSize().padding(.trailing, 6)
            Button { lesson.back() } label: { Image(systemName: "chevron.left").frame(width: 18) }
                .disabled(lesson.position == 0)
                .accessibilityLabel("Back")
            Button { lesson.advance() } label: { Image(systemName: "chevron.right").frame(width: 18) }
                .accessibilityLabel(lesson.advanceLabel)
            if list {
                Button { showSteps = true } label: { Image(systemName: "list.bullet").frame(width: 18) }
                    .accessibilityLabel("All slides and questions")
            }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func elapsed(_ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(lesson.startedAt)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Current step

    @ViewBuilder
    private func current(wide: Bool) -> some View {
        if lesson.isAsking {
            // A live question: the same screen as a quiz session (answers, camera, class).
            LiveSessionView(controller: lesson.session, onEnd: onEnd, embedded: true)
        } else {
            VStack(spacing: 16) {
                Group {
                    if lesson.isOnSlide {
                        SlideImage(slide: lesson.slideRef(lesson.step), matte: .black)
                    } else {
                        // Back on a question asked earlier: what the projector shows (its results).
                        ProjectorView()
                    }
                }
                .aspectRatio(aspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
                .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
                .allowsHitTesting(false)
                .projectorPreviewChoices()
                if lesson.step?.kind == .leaderboard {
                    Text(lesson.session.config.game ? "Final standings across every scored question in the presentation." : "")
                        .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                }
                if !lesson.isOnSlide, let qi = lesson.questionIndex(lesson.step), let a = lesson.asked(qi) {
                    Text("Asked earlier: \(a.responses.count) of \(a.rosterIds.count) answered. It stays as it was; nothing re-opens.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                }
                VStack(spacing: 6) {
                    Button(lesson.advanceLabel) { lesson.advance() }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .frame(maxWidth: 420)
                    Text("→ or Space on, ← back. A clicker, or the phone's volume buttons.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
                }
            }
            .padding(wide ? 24 : 0)
            .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
        }
    }

    private var aspect: CGFloat {
        if let s = lesson.slideRef(lesson.step), let a = SlideStore.shared.aspect(s) { return a }
        return 16 / 9
    }

    // MARK: Side column

    private var sideColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                nextCard
                notesCard
                if lesson.isAsking {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("Projector")
                        ProjectorView()
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
                            .allowsHitTesting(false)
                            .accessibilityLabel("Projector preview")
                            .projectorPreviewChoices()
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.canvas)
    }

    private var nextCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Next")
            if let next = lesson.nextStep {
                switch next.kind {
                case .slide:
                    SlideImage(slide: lesson.slideRef(next), matte: .black)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(lesson.shortName(next)).font(.system(size: 12)).foregroundStyle(Theme.textMuted).lineLimit(1)
                case .question(let qi):
                    let q = lesson.plan.questions[qi]
                    VStack(alignment: .leading, spacing: 6) {
                        Text(next.quizName.map { "\($0) · \(next.positionInQuiz ?? 1) of \(next.quizCount ?? 1)" } ?? (q.correct == nil ? "Opinion question" : "Question"))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint)
                        HStack(alignment: .top, spacing: 8) {
                            Text(rich: q.text, weight: .semibold).font(.system(size: 14)).lineLimit(3)
                            Spacer(minLength: 0)
                            if let img = q.image { QuestionImageThumb(image: img, side: 36) }
                        }
                        ForEach(q.options.indices, id: \.self) { k in
                            HStack(spacing: 6) {
                                LetterTile(letter: q.letter(k), size: 18)
                                Text(rich: q.options[k]).font(.system(size: 12)).lineLimit(1)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
                case .leaderboard:
                    Label("Leaderboard · the final standings", systemImage: "trophy")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
                }
            } else {
                Text("End of the presentation").font(.system(size: 13)).foregroundStyle(Theme.textMuted)
            }
        }
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Speaker notes")
            if let notes = lesson.notes, !notes.isEmpty {
                Text(notes).font(.system(size: 16)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                Text("No notes for this slide.").font(.system(size: 13)).foregroundStyle(Theme.textFaint)
            }
        }
    }

    // MARK: Steps

    private var stepList: some View {
        ScrollViewReader { proxy in
            List { stepRows(dismissing: false) }
                .listStyle(.sidebar)
                .onChange(of: lesson.position) { _, p in
                    withAnimation { proxy.scrollTo(lesson.steps[safe: p]?.id, anchor: .center) }
                }
        }
    }

    @ViewBuilder
    private func stepRows(dismissing: Bool) -> some View {
        ForEach(Array(lesson.steps.enumerated()), id: \.element.id) { i, s in
            Button {
                lesson.go(i)
                if dismissing { showSteps = false }
            } label: {
                HStack(spacing: 8) {
                    stepIcon(s)
                    Text(lesson.shortName(s)).lineLimit(2).font(.system(size: 13, weight: i == lesson.position ? .semibold : .regular))
                    Spacer(minLength: 4)
                    if let qi = lesson.questionIndex(s), let a = lesson.asked(qi) {
                        Text(summary(a)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.right)
                    }
                }
                .padding(.vertical, 3).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(i == lesson.position ? Theme.accentSoft : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(s.id)
            .accessibilityAddTraits(i == lesson.position ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func stepIcon(_ s: LessonStep) -> some View {
        switch s.kind {
        case .slide: Image(systemName: "rectangle").foregroundStyle(Theme.textFaint)
        case .leaderboard: Image(systemName: "trophy").foregroundStyle(Theme.accentText)
        case .question(let qi):
            Image(systemName: lesson.plan.questions[qi].correct == nil ? "chart.bar" : "questionmark.square").foregroundStyle(Theme.accentText)
        }
    }

    private func summary(_ a: AskedQuestion) -> String {
        if let key = a.question.correct { return "✓ \(a.responses.filter { $0.answer == key }.count)/\(a.rosterIds.count)" }
        return "✓ \(a.responses.count)/\(a.rosterIds.count)"
    }
}
