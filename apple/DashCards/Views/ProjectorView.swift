import SwiftUI
import DashCardsCore

/// What the class sees (design bible §7, "Projector"). Always light. Never
/// shows who has or hasn't answered; counts appear only after the lock.
/// Game mode keeps the same language and adds a draining countdown, points,
/// movement on the scoreboard and a podium at the end.
struct ProjectorView: View {
    @State private var feed = ProjectorFeed.shared
    /// Students who just answered: shown green for a moment before they leave the list.
    @State private var leaving = [WaitingStudent]()
    private let ink = Theme.ink
    private let muted = Color(hex: 0x4F5A5B)
    private let track = Color(hex: 0xE6E8E8)

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let st = feed.state
            ZStack {
                if st.phase == .slide {
                    // Lessons: the slide, full bleed on black, never cropped.
                    SlideProjection(slide: st.slide, next: st.nextSlide)
                } else {
                Color.white.ignoresSafeArea()
                VStack(alignment: .leading, spacing: h * 0.04) {
                    topBar(st, h: h)
                    if st.game && st.phase == .open, let ends = st.endsAt, st.timerSec > 0 {
                        drainingTimer(ends: ends, total: st.timerSec, h: h)
                    }
                    // The question area takes all the room between the top line and the footer.
                    content(st, h: h, w: geo.size.width - h * 0.2).frame(maxHeight: .infinity, alignment: .top)
                    // The footer always shows in full; the question above it sizes itself to what's left.
                    footer(st, h: h).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                }
                .padding(.horizontal, h * 0.1)
                .padding(.top, h * 0.08)
                .padding(.bottom, h * 0.07)
                }
            }
            .foregroundStyle(ink)
        }
        .overlay { ProjectorOverlay() } // the phone's laser pointer and blank screen
        .environment(\.colorScheme, .light)
        .onChange(of: feed.state.waiting) { old, new in
            guard let old, let new else { leaving = []; return }
            let still = Set(new.map(\.card))
            let gone = old.filter { !still.contains($0.card) }
            guard !gone.isEmpty else { return }
            leaving += gone
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                withAnimation(.easeIn(duration: 0.3)) { leaving.removeAll { g in gone.contains { $0.card == g.card } } }
            }
        }
    }

    /// "Still to answer": a chip per student, like their card. Answered ones flash green and drop out.
    /// Fits the list into whatever room is left: the biggest chip size at which everyone shows.
    private func waitingList(_ waiting: [WaitingStudent], h: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            waitingChips(waiting, h: h, scale: 1)
            waitingChips(waiting, h: h, scale: 0.82)
            waitingChips(waiting, h: h, scale: 0.68)
            waitingChips(waiting, h: h, scale: 0.56)
            waitingChips(waiting, h: h, scale: 0.46)
            waitingChips(waiting, h: h, scale: 0.38)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func waitingChips(_ waiting: [WaitingStudent], h base: CGFloat, scale: CGFloat) -> some View {
        let h = base * scale
        let shown = (waiting + leaving).sorted { $0.card < $1.card }
        let gone = Set(leaving.map(\.card))
        return VStack(alignment: .leading, spacing: h * 0.012) {
            Text(waiting.isEmpty ? "Everyone has answered" : "Still to answer (\(waiting.count))")
                .font(.system(size: base * 0.026, weight: .semibold)).foregroundStyle(muted)
            FlowLayout(spacing: h * 0.012) {
                ForEach(shown) { s in
                    let done = gone.contains(s.card)
                    HStack(spacing: h * 0.01) {
                        Text("\(s.card)").font(Theme.display(h * 0.03)).monospacedDigit()
                            .foregroundStyle(done ? Theme.right : .white)
                            .frame(minWidth: h * 0.048, minHeight: h * 0.048)
                            .background(RoundedRectangle(cornerRadius: h * 0.008, style: .continuous).fill(done ? Color.white : Color.white.opacity(0.16)))
                        Text(s.name).font(.system(size: h * 0.034, weight: .semibold)).foregroundStyle(.white)
                    }
                    .padding(.leading, h * 0.009).padding(.trailing, h * 0.02).padding(.vertical, h * 0.009)
                    .background(RoundedRectangle(cornerRadius: h * 0.014, style: .continuous).fill(done ? Theme.right : ink))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: shown.map(\.card))
        }
    }

    // MARK: Top bar

    private func topBar(_ st: ProjectorState, h: CGFloat) -> some View {
        HStack(spacing: h * 0.018) {
            DashCardsMark(size: h * 0.042)
            Group {
                if let label = st.label, [.open, .results, .reveal, .scoreboard].contains(st.phase) {
                    Text(label)
                } else if st.total > 0, [.open, .results, .reveal].contains(st.phase) {
                    Text("Question \(min(st.index + 1, st.total)) of \(st.total)")
                } else if st.phase == .scoreboard {
                    Text("After question \(min(st.index + 1, st.total)) of \(st.total)")
                } else {
                    Text(st.title)
                }
            }
            .font(.system(size: h * 0.027, weight: .medium))
            .foregroundStyle(muted)
            if st.game && st.phase != .idle { tag(st.teamRule == nil ? "GAME" : "TEAM GAME", fill: ink, h: h) }
            if st.timeUp { tag("TIME'S UP", fill: Theme.wrong, h: h) }
            Spacer()
            if st.phase == .open, !st.game, let ends = st.endsAt {
                TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
                    let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                    Text(clock(left)).font(Theme.display(h * 0.054)).monospacedDigit()
                        .foregroundStyle(left <= 5 ? Theme.wrong : ink)
                }
            }
        }
    }

    private func tag(_ text: String, fill: Color, h: CGFloat) -> some View {
        Text(text).font(Theme.display(h * 0.022)).tracking(h * 0.002).foregroundStyle(.white)
            .padding(.horizontal, h * 0.014).padding(.vertical, h * 0.006)
            .background(Capsule().fill(fill))
    }

    /// Game mode: the countdown as a bar that drains, with the seconds beside it.
    private func drainingTimer(ends: Date, total: Int, h: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let leftExact = max(0, ends.timeIntervalSince(ctx.date))
            let left = Int(ceil(leftExact))
            let urgent = left <= 5
            HStack(spacing: h * 0.03) {
                GeometryReader { g in
                    Capsule().fill(track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(urgent ? Theme.wrong : ink)
                                .frame(width: g.size.width * CGFloat(leftExact / Double(max(1, total))))
                        }
                }
                .frame(height: h * 0.028)
                Text("\(left)").font(Theme.display(h * 0.075)).monospacedDigit()
                    .foregroundStyle(urgent ? Theme.wrong : ink)
                    .frame(minWidth: h * 0.1, alignment: .trailing)
            }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ st: ProjectorState, h: CGFloat, w: CGFloat) -> some View {
        switch st.phase {
        case .idle:
            centered("DashCards", sub: "Waiting for the teacher to start…", h: h)
        case .ready:
            centered("Get your cards ready",
                     sub: "Turn your card so your answer's letter is on top, then hold it up facing the front."
                        + (st.game ? (st.speedBonus ? " Right answers score points, and faster answers score more." : " Right answers score points.") : ""),
                     h: h)
        case .done where st.leaderboard.isEmpty:
            centered("All done", sub: nil, h: h)
        case .done:
            podium(st.leaderboard, rounds: st.teamRule == .rounds, h: h)
        case .scoreboard:
            scoreboard(st.leaderboard, teams: st.teamRule != nil, rounds: st.teamRule == .rounds, h: h)
        default:
            // A long "still to answer" list makes room by shrinking the question and options a little.
            let waiting = st.phase == .open ? st.waiting : nil
            let n = waiting?.count ?? 0
            let k: CGFloat = n > 24 ? 0.66 : n > 12 ? 0.78 : n > 6 ? 0.9 : 1
            if let waiting {
                VStack(alignment: .leading, spacing: h * 0.05 * k) {
                    questionBlock(st, h: h, w: w, k: k, roomy: false)
                    waitingList(waiting, h: h)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // As big as the screen allows: the largest size whose question and answers fit
                // completely above the footer (measured, so nothing is ever cut off).
                FirstThatFits {
                    ForEach([2.0, 1.75, 1.5, 1.3, 1.15, 1.0, 0.88, 0.76, 0.66, 0.56] as [CGFloat], id: \.self) { s in
                        questionBlock(st, h: h, w: w, k: s)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// The question and its answers at size `k`, with its picture if it has one (see QuestionPictureLayout).
    /// `roomy`: the picture may take most of the height (false while the "still to answer" list shares the screen).
    @ViewBuilder
    private func questionBlock(_ st: ProjectorState, h: CGFloat, w: CGFloat, k: CGFloat, roomy: Bool = true) -> some View {
        let text = Text(st.question ?? "")
            .font(Theme.display(h * (st.game && st.phase == .open ? 0.085 : 0.094) * k)).tracking(-h * 0.0025 * k)
            .fixedSize(horizontal: false, vertical: true)
        if let img = st.image {
            let layout = QuestionPictureLayout(image: img, options: st.options, h: h, w: w, k: k, roomy: roomy)
            switch layout.place {
            case .beside:
                HStack(alignment: .top, spacing: layout.gap) {
                    VStack(alignment: .leading, spacing: h * 0.05 * k) {
                        text
                        options(st, h: h, k: k, columns: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    QuestionImageView(image: img, cornerRadius: h * 0.012).frame(width: layout.size.width, height: layout.size.height)
                }
            case .besideAnswers:
                VStack(alignment: .leading, spacing: h * 0.05 * k) {
                    text
                    HStack(alignment: .top, spacing: layout.gap) {
                        QuestionImageView(image: img, cornerRadius: h * 0.012).frame(width: layout.size.width, height: layout.size.height)
                        options(st, h: h, k: k, columns: 1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .above:
                VStack(alignment: .leading, spacing: h * 0.04 * k) {
                    text
                    QuestionImageView(image: img, cornerRadius: h * 0.012).frame(width: layout.size.width, height: layout.size.height)
                    options(st, h: h, k: k)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: h * 0.05 * k) {
                text
                options(st, h: h, k: k)
            }
        }
    }

    private func options(_ st: ProjectorState, h: CGFloat, k: CGFloat = 1, columns: Int = 2) -> some View {
        let total = max(1, st.counts.reduce(0, +))
        let showCounts = st.phase == .results || st.phase == .reveal
        let grid = columns == 1 ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: h * 0.05), GridItem(.flexible())]
        return LazyVGrid(columns: grid, alignment: .leading, spacing: h * 0.028 * k) {
            ForEach(Array(st.options.enumerated()), id: \.offset) { i, o in
                let right = st.phase == .reveal && st.correct == i
                let dim = st.phase == .reveal && st.correct != nil && st.correct != i
                VStack(alignment: .leading, spacing: h * 0.012) {
                    HStack(spacing: h * 0.027) {
                        LetterTile(letter: st.letters[safe: i] ?? "?", size: h * 0.089 * k, fill: right ? Theme.right : ink)
                        Text(o).font(.system(size: h * 0.05 * k, weight: .medium)).lineLimit(2).minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                        if showCounts { Text("\(st.counts[safe: i] ?? 0)").font(Theme.display(h * 0.05)).monospacedDigit() }
                    }
                    if showCounts {
                        GeometryReader { g in
                            Capsule().fill(track)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(right ? Theme.right : ink)
                                        .frame(width: g.size.width * CGFloat(st.counts[safe: i] ?? 0) / CGFloat(total))
                                        .animation(.easeOut(duration: 0.6), value: st.counts)
                                }
                        }
                        .frame(height: h * 0.012)
                    }
                }
                .opacity(dim ? 0.35 : 1)
            }
        }
    }

    // MARK: Game scoreboard

    private func scoreText(_ score: Int, rounds: Bool) -> String {
        rounds ? (score == 1 ? "1 round" : "\(score) rounds") : score.formatted()
    }

    private func scoreboard(_ rows: [LeaderRow], teams: Bool, rounds: Bool, h: CGFloat) -> some View {
        let top = max(1, rows.first?.score ?? 1)
        return VStack(alignment: .leading, spacing: h * 0.022) {
            Text(rows.isEmpty ? "No points yet" : teams ? "Team standings" : "Leaderboard").font(Theme.display(h * 0.075)).tracking(-h * 0.002)
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(spacing: h * 0.025) {
                    LetterTile(letter: "\(i + 1)", size: h * 0.075, fill: i == 0 ? Theme.accent : ink)
                    VStack(alignment: .leading, spacing: h * 0.008) {
                        HStack(spacing: h * 0.015) {
                            Text(r.name).font(.system(size: h * 0.042, weight: .semibold)).lineLimit(1)
                            movement(r, h: h)
                            if r.gained > 0 {
                                Text(rounds ? "won the round" : "+\(r.gained)").font(Theme.display(h * 0.03)).monospacedDigit().foregroundStyle(Theme.accentText)
                            }
                        }
                        GeometryReader { g in
                            Capsule().fill(track)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(i == 0 ? Theme.accent : ink)
                                        .frame(width: g.size.width * CGFloat(r.score) / CGFloat(top))
                                        .animation(.spring(duration: 0.8), value: r.score)
                                }
                        }
                        .frame(height: h * 0.012)
                    }
                    Text(scoreText(r.score, rounds: rounds)).font(Theme.display(h * 0.05)).monospacedDigit()
                        .frame(minWidth: h * 0.2, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: h * 1.55, alignment: .leading)
    }

    @ViewBuilder
    private func movement(_ r: LeaderRow, h: CGFloat) -> some View {
        let size = h * 0.024
        if r.isNew {
            Text("NEW").font(Theme.display(size)).foregroundStyle(.white)
                .padding(.horizontal, size * 0.5).padding(.vertical, size * 0.15).background(Capsule().fill(Theme.accent))
        } else if r.move > 0 {
            Text("▲ \(r.move)").font(Theme.display(size)).foregroundStyle(Theme.right)
        } else if r.move < 0 {
            Text("▼ \(-r.move)").font(Theme.display(size)).foregroundStyle(Theme.wrong)
        }
    }

    /// Final scores in game mode: the top three on a podium, the rest under it.
    private func podium(_ rows: [LeaderRow], rounds: Bool, h: CGFloat) -> some View {
        let order = [1, 0, 2].filter { $0 < rows.count } // 2nd, 1st, 3rd
        let heights: [CGFloat] = [0.34, 0.25, 0.18]
        return VStack(alignment: .leading, spacing: h * 0.03) {
            Text("Final scores").font(Theme.display(h * 0.075)).tracking(-h * 0.002)
            HStack(alignment: .bottom, spacing: h * 0.03) {
                ForEach(order, id: \.self) { i in
                    let r = rows[i]
                    VStack(spacing: h * 0.014) {
                        Text(r.name).font(.system(size: h * (i == 0 ? 0.048 : 0.038), weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(scoreText(r.score, rounds: rounds)).font(Theme.display(h * 0.034)).monospacedDigit().foregroundStyle(muted)
                        ZStack(alignment: .top) {
                            RoundedRectangle(cornerRadius: h * 0.03, style: .continuous).fill(i == 0 ? Theme.accent : ink)
                            Text("\(i + 1)").font(Theme.display(h * (i == 0 ? 0.11 : 0.085))).foregroundStyle(.white).padding(.top, h * 0.025)
                        }
                        .frame(height: h * heights[i])
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: h * 1.3)
            if rows.count > 3 {
                HStack(spacing: h * 0.05) {
                    ForEach(Array(rows.enumerated().dropFirst(3)), id: \.offset) { i, r in
                        HStack(spacing: h * 0.015) {
                            LetterTile(letter: "\(i + 1)", size: h * 0.05)
                            Text(r.name).font(.system(size: h * 0.032, weight: .semibold))
                            Text(scoreText(r.score, rounds: rounds)).font(Theme.display(h * 0.03)).monospacedDigit().foregroundStyle(muted)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Footer

    @ViewBuilder
    private func footer(_ st: ProjectorState, h: CGFloat) -> some View {
        if let name = st.callOn, st.phase == .results || st.phase == .reveal {
            HStack(alignment: .center, spacing: h * 0.03) {
                footerLine(st, h: h)
                Spacer(minLength: h * 0.03)
                // The teacher chose to show who's explaining: a name, never their answer.
                HStack(spacing: h * 0.02) {
                    Image(systemName: "person.wave.2").font(.system(size: h * 0.04, weight: .semibold)).foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("EXPLAIN YOUR THINKING").font(.system(size: h * 0.022, weight: .semibold)).tracking(h * 0.001).foregroundStyle(muted)
                        Text(name).font(.system(size: h * 0.055, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
                .padding(.horizontal, h * 0.03).padding(.vertical, h * 0.015)
                .background(RoundedRectangle(cornerRadius: h * 0.02, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: h * 0.02, style: .continuous).strokeBorder(Theme.accentLine, lineWidth: max(1, h * 0.003)))
            }
        } else {
            footerLine(st, h: h)
        }
    }

    @ViewBuilder
    private func footerLine(_ st: ProjectorState, h: CGFloat) -> some View {
        if st.phase == .open && st.game {
            // The countdown bar is already at the top; keep this one plain so they don't look alike.
            Text("\(st.answered) of \(st.expected) answered").font(Theme.display(h * 0.045)).monospacedDigit()
        } else if st.phase == .open {
            HStack(spacing: h * 0.03) {
                GeometryReader { g in
                    Capsule().fill(track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(ink).frame(width: g.size.width * CGFloat(st.answered) / CGFloat(max(1, st.expected)))
                                .animation(.easeOut(duration: 0.3), value: st.answered)
                        }
                }
                .frame(height: h * 0.017)
                Text("\(st.answered) of \(st.expected) answered").font(.system(size: h * 0.037, weight: .semibold)).monospacedDigit()
            }
        } else if st.phase == .reveal, st.game, let key = st.correct {
            let right = st.counts[safe: key] ?? 0
            HStack(spacing: h * 0.02) {
                LetterTile(letter: st.letters[safe: key] ?? "?", size: h * 0.06, fill: Theme.right)
                Text(right == 1 ? "1 person got it right" : "\(right) people got it right")
                    .font(Theme.display(h * 0.045))
            }
        } else if st.phase == .results || st.phase == .reveal {
            Text(st.timeUp ? "Time's up · \(st.answered) answered" : "\(st.answered) answered")
                .font(.system(size: h * 0.037, weight: .semibold)).monospacedDigit()
        }
    }

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private func centered(_ title: String, sub: String?, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: h * 0.025) {
            Text(title).font(Theme.display(h * 0.1)).tracking(-h * 0.003)
            if let sub { Text(sub).font(.system(size: h * 0.04)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: h * 1.5, alignment: .leading)
        .padding(.top, h * 0.08)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Where a question's picture goes on the projector (and the stage, which copies it), so the question, the
/// picture and the answers all read from the back of the room:
/// - upright or square: beside the question and its answers (the screen is wide, so it can be tall there)
/// - wide, with short answers: under the question, the answers in a column beside it
/// - wide, with long answers: between the question and the answers
/// Sized from the screen height `h`, the content width `w` and the text size `k`, so the projector's
/// measured fit shrinks it with the text when results need the room.
struct QuestionPictureLayout {
    enum Place { case beside, besideAnswers, above }
    let place: Place
    let size: CGSize
    let gap: CGFloat

    init(image: QuestionImage, options: [String], h: CGFloat, w: CGFloat, k: CGFloat, roomy: Bool = true) {
        gap = h * 0.05
        let longest = options.map(\.count).max() ?? 0
        if image.aspect < 1.25 {
            place = .beside
            size = image.fitted(in: CGSize(width: w * 0.44, height: h * (roomy ? min(0.62, 0.52 * k) : 0.3)))
        } else if longest <= 28 {
            place = .besideAnswers
            size = image.fitted(in: CGSize(width: w * 0.56, height: h * (roomy ? min(0.56, 0.46 * k) : 0.26)))
        } else {
            place = .above
            size = image.fitted(in: CGSize(width: w, height: h * (roomy ? min(0.38, 0.3 * k) : 0.2)))
        }
    }
}

/// Shows the first child that fits the available height when laid out at the available width
/// (ViewThatFits measures text unwrapped, so it guesses wrong for long questions). The others
/// are parked off screen.
struct FirstThatFits: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let pick = subviews.firstIndex { $0.sizeThatFits(width).height <= bounds.height + 0.5 } ?? max(0, subviews.count - 1)
        for (i, s) in subviews.enumerated() {
            if i == pick {
                s.place(at: bounds.origin, proposal: width)
            } else {
                s.place(at: CGPoint(x: bounds.minX - 100_000, y: bounds.minY), proposal: width)
            }
        }
    }
}
