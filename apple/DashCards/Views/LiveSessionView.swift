import SwiftUI
import DashCardsCore

/// The teacher's screen during a session (design bible §7, "Live session"):
/// the question and the one next-step button on the left, the Answered card,
/// the camera and the class on the right.
struct LiveSessionView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @Environment(SessionRunner.self) private var runner
    @Bindable var controller: SessionController
    let onEnd: () -> Void
    /// Inside a lesson's presenter view: the lesson has the header and the keyboard.
    var embedded = false
    @State private var picking: Enrollment?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 900
            VStack(spacing: 0) {
                if !embedded {
                    if wide { header(wide: wide) } else { compactHeader }
                    Divider().overlay(Theme.line)
                }
                ScrollView {
                    if wide {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 16) { questionCard; advanceButton; callOnCard; if !embedded { projectorPreview } }
                                .frame(width: min(500, geo.size.width * 0.38))
                            VStack(spacing: 16) {
                                HStack(alignment: .top, spacing: 16) { answeredCard; cameraCard }
                                classGrid
                            }
                        }
                        .padding(20)
                    } else {
                        // A phone or a narrow window: the Answered card first, and (outside a lesson) the
                        // next-step button pinned at the bottom, under the thumb.
                        VStack(spacing: 16) {
                            if !embedded { ProjectorStatus().frame(maxWidth: .infinity, alignment: .leading) }
                            answeredCard; questionCard
                            if embedded { advanceButton }
                            callOnCard; cameraCard; classGrid
                        }
                            .padding(16)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !wide && !embedded {
                        VStack(spacing: 0) {
                            Divider().overlay(Theme.line)
                            Button(controller.advanceLabel) { controller.advance() }
                                .buttonStyle(PrimaryButtonStyle(large: true))
                                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
                        }
                        .background(Theme.window.ignoresSafeArea())
                    }
                }
            }
            .background(Theme.canvas)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .background {
            if !embedded {
            // Hardware keys and presentation clickers: → , Space, Page Down = next step.
            Group {
                Button("") { controller.advance() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { controller.advance() }.keyboardShortcut(.space, modifiers: [])
                Button("") { controller.advance() }.keyboardShortcut(.pageDown, modifiers: [])
                Button("") { onEnd() }.keyboardShortcut(".", modifiers: .command)
            }
            .opacity(0)
            }
            // C: call on someone (again: another).
            Button("") { if controller.callOn == nil { controller.callOnSomeone() } else { controller.callOnAnother() } }
                .keyboardShortcut("c", modifiers: [])
                .disabled(!controller.canCallOn)
                .opacity(0)
        }
        // A sheet rather than a confirmation dialog: the dialog tinted every answer in the accent
        // colour (hard to read on its dark glass) and can't show bold or italic.
        .sheet(item: $picking) { e in
            if let q = controller.question {
                ManualAnswerSheet(name: e.name, question: q, order: controller.displayOrder,
                                  letter: { controller.letter($0) }, current: controller.answers()[e.id]?.answer,
                                  choose: { controller.setManual(e.id, $0); picking = nil },
                                  cancel: { picking = nil })
            }
        }
    }

    // MARK: Header

    private func header(wide: Bool) -> some View {
        HStack(spacing: 14) {
            DashCardsMark(size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(controller.config.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
            }
            Spacer(minLength: 12)
            // The question pills scroll sideways rather than squeeze (one line each, never wrapped).
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    questionPills.padding(.vertical, 2)
                }
                .frame(minWidth: 120)
                .onAppear { proxy.scrollTo(controller.index, anchor: .center) }
                .onChange(of: controller.index) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
            }
            .layoutPriority(-1)
            Spacer(minLength: 12)
            if wide { ProjectorStatus(compact: true).fixedSize() }
            PhoneCameraMenu()
            Button("End session", action: onEnd).buttonStyle(SecondaryButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.window)
    }

    /// The header on a phone: the mark, the class and quiz, End; then the question pills (they scroll) and the phone menu.
    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                DashCardsMark(size: 26, inverted: colorScheme == .dark)
                VStack(alignment: .leading, spacing: 1) {
                    Text(controller.config.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(Theme.textFaint).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("End", action: onEnd)
                    .buttonStyle(PhoneSecondaryButtonStyle(fill: false))
                    .accessibilityLabel("End session")
            }
            HStack(spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        questionPills.padding(.vertical, 2)
                    }
                    .onAppear { proxy.scrollTo(controller.index, anchor: .center) }
                    .onChange(of: controller.index) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
                PhoneCameraMenu().fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.window)
    }

    private var subtitle: String {
        var parts = [String]()
        if let g = controller.session.teamGame { parts.append("team game · \(g.rule.name.lowercased())") } else if controller.config.game { parts.append("game on") }
        if controller.config.timerSec > 0 { parts.append("\(controller.config.timerSec) s countdown") }
        parts.append(controller.config.scanMode == .sweep ? "hold and sweep" : "on a stand")
        return parts.joined(separator: " · ")
    }

    private var questionPills: some View {
        let asked = Dictionary(controller.session.asked.map { ($0.question.id, $0) }, uniquingKeysWith: { $1 })
        return HStack(spacing: 6) {
            ForEach(0..<controller.total, id: \.self) { i in
                let isCurrent = i == controller.index && controller.phase != .ready
                let done = asked[controller.config.set.questions[i].id]
                Group {
                    if isCurrent {
                        Text("\(i + 1) · \(phaseLabel)").fontWeight(.semibold).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.accent))
                    } else if let done {
                        Text("\(i + 1)\(rightSummary(done))").foregroundStyle(Theme.right)
                            .help("Question \(i + 1): how many got it right")
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.right.opacity(0.12)))
                    } else {
                        Text("\(i + 1)").foregroundStyle(Theme.textMuted)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.sidebar))
                    }
                }
                .font(.system(size: 12).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .id(i)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Question \(controller.index + 1) of \(controller.total), \(phaseLabel)")
    }

    private func rightSummary(_ a: AskedQuestion) -> String {
        guard let key = a.question.correct else { return "" }
        return " · \(a.responses.filter { $0.answer == key }.count)/\(a.rosterIds.count)"
    }

    private var phaseLabel: String {
        switch controller.phase {
        case .attendance: "attendance"
        case .ready: "ready"
        case .picture: "showing the picture"
        case .open: "answering"
        case .results: "results"
        case .reveal: "answer shown"
        case .scoreboard: "scores"
        case .done: "done"
        }
    }

    // MARK: Question

    private var questionCard: some View {
        let q = controller.question
        let counts = controller.counts()
        let total = max(1, counts.reduce(0, +))
        let showResults = [.results, .reveal, .scoreboard].contains(controller.phase)
        let revealed = controller.phase == .reveal || controller.phase == .scoreboard
        return Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                if controller.phase == .ready {
                    Text("Ready").foregroundStyle(Theme.textFaint)
                    Text("The projector says “Get your cards ready”. Start when the class is ready.")
                        .font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                } else if let q {
                    Text("Question \(controller.index + 1) of \(controller.total)" + (q.tags.isEmpty ? "" : " · " + q.tags.joined(separator: ", ")))
                        .foregroundStyle(Theme.textFaint)
                    if controller.phase == .picture {
                        Label("The class sees the picture on its own. Show the question when they've had a look.", systemImage: "photo")
                            .font(.system(size: 13)).foregroundStyle(Theme.accentText)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        Text(rich: q.text, weight: .bold).font(.system(size: 24)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        // The picture the class sees, small: a reminder, not a second projector.
                        if let img = q.image { QuestionImageThumb(image: img, side: 72) }
                    }
                    VStack(spacing: 8) {
                        ForEach(controller.displayOrder, id: \.self) { i in
                            let o = q.options[i]
                            let isKey = q.correct == i
                            HStack(spacing: 12) {
                                LetterTile(letter: controller.letter(i), fill: revealed && isKey ? Theme.right : Theme.ink)
                                Text(rich: o).font(.system(size: 14))
                                Spacer()
                                if isKey && !revealed { Text("key").font(.system(size: 12)).foregroundStyle(Theme.textFaint) }
                                if showResults { Text("\(counts[i])").font(.system(size: 15, weight: .bold).monospacedDigit()) }
                            }
                            .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 8)
                            .background(alignment: .leading) {
                                GeometryReader { g in
                                    Rectangle().fill(revealed && isKey ? Theme.right.opacity(0.16) : Theme.accentSoft)
                                        .frame(width: showResults ? g.size.width * CGFloat(counts[i]) / CGFloat(total) : 0)
                                }
                            }
                            .background(Theme.canvas)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                        }
                    }
                    if controller.phase == .open {
                        Text("Counts stay hidden until you lock, here and on the projector.").foregroundStyle(Theme.textMuted)
                    }
                    if q.isUngradedCheck {
                        Label("Quick check: the answer is revealed, but it doesn't count toward scores.", systemImage: "checkmark.bubble")
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                }
            }
        }
    }

    private var advanceButton: some View {
        VStack(spacing: 6) {
            Button(controller.advanceLabel) { controller.advance() }
                .buttonStyle(PrimaryButtonStyle(large: true))
            Text("Space, →, a presentation clicker, or the phone's volume button")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var callOnCard: some View {
        if controller.canCallOn { CallOnCard(controller: controller) }
    }

    private var projectorPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Projector")
            ProjectorView()
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
                .allowsHitTesting(false)
                .accessibilityLabel("Projector preview")
                .projectorPreviewChoices()
            ProjectorStatus()
        }
    }

    // MARK: Answered card

    private var answeredCard: some View {
        let answers = controller.answers()
        let roster = controller.here
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Answered").foregroundStyle(Theme.inkLine).font(.system(size: 13, weight: .medium))
                Spacer()
                if controller.lockedByTimer && controller.phase == .results {
                    Text("Time's up · locked").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.wrong))
                }
                if controller.phase == .open, let ends = controller.endsAt {
                    TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                        let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                        Text(String(format: "%d:%02d", left / 60, left % 60)).font(Theme.display(18)).monospacedDigit().foregroundStyle(.white)
                    }
                }
            }
            (Text("\(answers.count)").foregroundStyle(.white) + Text("/\(roster.count)").foregroundStyle(Theme.inkMuted))
                .font(Theme.display(84)).tracking(-4).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityLabel("\(answers.count) of \(roster.count) answered")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 12), spacing: 4) {
                ForEach(roster) { e in
                    let done = answers[e.id] != nil
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(done ? Color.white : Theme.ink)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(done ? Color.white : Color(hex: 0x6B6964), lineWidth: 1.5))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .padding(.top, 8)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 22).padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.ink))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    // MARK: Camera

    @ViewBuilder private var cameraCard: some View {
        let answers = controller.answers()
        let waiting = controller.here.filter { answers[$0.id] == nil }
        VStack(alignment: .leading, spacing: 10) {
            if runner.cameraSource == .phone && remoteHost.state != .off {
                phoneStatus
            } else {
                localCamera
            }
            if controller.phase == .open {
                // Seen but not counted points at steadiness or timing; not seen points at the camera, distance or light.
                Text("Read so far: \(controller.seenCount) card\(controller.seenCount == 1 ? "" : "s") seen · \(answers.count) counted")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textFaint)
            }
            if controller.phase == .open && !waiting.isEmpty {
                Text("Still to answer").font(.system(size: 13, weight: .semibold)).padding(.top, 2)
                FlowLayout(spacing: 6) {
                    ForEach(waiting) { e in
                        HStack(spacing: 6) {
                            CardChip(number: e.card)
                            Text(controller.displayName(e)).font(.system(size: 13))
                        }
                        .padding(.leading, 3).padding(.trailing, 10).padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(Theme.lineStrong))
                    }
                }
            }
            if !controller.strangers.isEmpty {
                Text("Not on this class: card \(controller.strangers.sorted().map(String.init).joined(separator: ", "))")
                    .font(.system(size: 12)).foregroundStyle(Theme.wrong)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
    }

    private var phoneStatus: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let fresh = remoteHost.lastFrameAt.map { ctx.date.timeIntervalSince($0) < 2 } ?? false
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "iphone").foregroundStyle(Theme.accent)
                    if case .connected(let name) = remoteHost.state {
                        Text("\(name) is the camera").font(.system(size: 13, weight: .semibold))
                    } else {
                        Text("The phone disconnected").font(.system(size: 13, weight: .semibold))
                    }
                }
                Group {
                    if remoteHost.isConnected {
                        Text(fresh ? "\(remoteHost.cardsInView) cards in view · \(remoteHost.fps) fps. No video comes to this device." : "Waiting for the phone's camera…")
                    } else {
                        Text("Open DashCards on the phone. It reconnects by itself.")
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                Button("Use this device's camera") { runner.useThisDeviceCamera() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// This Mac's or iPad's own camera: its picture, or why it isn't running (with a way to retry).
    @ViewBuilder private var localCamera: some View {
        CameraPreview(scanner: scanner)
            .frame(height: 150)
            .overlay {
                if !scanner.isRunning {
                    Text(scanner.isStarting ? "Starting the camera…" : "Camera off")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        if let error = scanner.errorMessage {
            Text(error).font(.system(size: 12)).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true)
        } else if scanner.isRunning {
            Text("This device's camera · \(scanner.detections.count) cards in view · \(Int(scanner.fps.rounded())) fps")
                .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
        }
        if !scanner.isRunning && !scanner.isStarting {
            Button(scanner.errorMessage == nil ? "Start this device's camera" : "Try again") { runner.useThisDeviceCamera() }
                .buttonStyle(SecondaryButtonStyle())
        }
        if remoteHost.isConnected {
            // The teacher chose this camera; a phone that comes back doesn't take over.
            HStack(spacing: 8) {
                Image(systemName: "iphone").foregroundStyle(Theme.accent)
                Text("The phone is back").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Button("Use the phone") { runner.usePhoneCamera() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    // MARK: Class grid

    private var classGrid: some View {
        let answers = controller.answers()
        let q = controller.question
        let revealed = controller.phase == .reveal || controller.phase == .scoreboard
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Class").font(.system(size: 16, weight: .bold))
                Text(Device.isPhone ? "Letters appear after you lock. Tap a student to enter an answer by hand."
                                    : "Letters appear after you lock. Click a student to enter an answer by hand.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(controller.roster) { e in
                    let a = answers[e.id]
                    let state = TileState(answer: a, phase: controller.phase, key: q?.correct, revealed: revealed)
                    Button { if controller.phase != .ready && controller.phase != .picture { picking = e } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            HStack {
                                Text("#\(e.card)" + (controller.team(of: e.id).map { " · \($0.name)" } ?? "")).foregroundStyle(Theme.textMuted).lineLimit(1)
                                Spacer()
                                Text(mark(a, state: state, q: q)).fontWeight(.bold).foregroundStyle(state.markColor)
                            }
                            .font(.system(size: 12).monospacedDigit())
                        }
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(state.fill))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .strokeBorder(state.border, style: StrokeStyle(lineWidth: 1, dash: state.dashed ? [4, 3] : [])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(e.name), \(state.spoken)")
                }
            }
        }
    }

    private func mark(_ a: SessionController.LiveAnswer?, state: TileState, q: Question?) -> String {
        guard let a else { return controller.phase == .open ? "…" : "–" }
        if controller.phase == .open { return "✓" }
        let letter = (q == nil ? "?" : controller.letter(a.answer)) + (a.manual ? "*" : "")
        if state.revealed, let key = q?.correct { return letter + (a.answer == key ? " ✓" : " ✗") }
        return letter
    }
}

/// How a student tile looks in each phase (design bible §6, "Student tile").
private struct TileState {
    var fill: Color
    var border: Color
    var dashed: Bool
    var markColor: Color
    var spoken: String
    var revealed: Bool

    init(answer: SessionController.LiveAnswer?, phase: SessionController.Phase, key: Int?, revealed: Bool) {
        self.revealed = revealed
        guard let answer else {
            fill = Theme.window; border = Theme.lineStrong; dashed = phase == .open; markColor = Theme.textFaint
            spoken = "no answer yet"
            return
        }
        dashed = false
        if revealed, let key {
            let ok = answer.answer == key
            fill = (ok ? Theme.right : Theme.wrong).opacity(0.14)
            border = (ok ? Theme.right : Theme.wrong).opacity(0.5)
            markColor = ok ? Theme.right : Theme.wrong
            spoken = ok ? "right" : "wrong"
        } else {
            fill = Theme.accentSoft; border = Theme.accentLine; markColor = Theme.accentText
            spoken = "answered"
        }
    }
}


/// Entering a student's answer by hand: the question's answers as big, readable rows.
private struct ManualAnswerSheet: View {
    let name: String
    let question: Question
    let order: [Int]
    let letter: (Int) -> String
    let current: Int?
    let choose: (Int?) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Answer for \(name)").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button("Cancel", action: cancel).foregroundStyle(Theme.accentText)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(order, id: \.self) { i in
                        Button { choose(i) } label: {
                            HStack(spacing: 12) {
                                LetterTile(letter: letter(i), size: 34)
                                Text(rich: question.options[i]).font(.system(size: 17)).foregroundStyle(Theme.text)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                if current == i { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accentText) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(current == i ? Theme.accentSoft : Theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(current == i ? Theme.accentLine : Theme.line))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if current != nil {
                Button(role: .destructive) { choose(nil) } label: {
                    Text("Clear answer").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .foregroundStyle(Theme.wrong)
            }
        }
        .padding(20)
        .frame(minWidth: 320)
        .background(Theme.window)
        .presentationDetents([.medium, .large])
    }
}
