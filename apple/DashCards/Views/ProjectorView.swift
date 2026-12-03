import SwiftUI
import DashCardsCore

/// What the class sees (design bible §7, "Projector"), in the session's theme (Classic is white,
/// ink and teal; see ProjectorTheme). Never shows who has or hasn't answered unless the teacher
/// turns that on; counts appear only after the lock. Game mode keeps the same language and adds
/// a draining countdown, points, movement on the scoreboard and a podium at the end.
struct ProjectorView: View {
    @State private var feed = ProjectorFeed.shared
    /// Students who just answered: shown green for a moment before they leave the list.
    @State private var leaving = [WaitingStudent]()

    var body: some View {
        let st = feed.state
        // The session's or presentation's look; the teacher's default between sessions.
        let theme = ProjectorTheme(id: st.themeId ?? AppSettings.shared.quizThemeId)
        GeometryReader { geo in
            let h = geo.size.height
            ZStack {
                if st.phase == .slide {
                    // Lessons: the slide, full bleed, never cropped, on the theme's letterbox colour.
                    SlideProjection(slide: st.slide, next: st.nextSlide, matte: theme.letterbox)
                } else {
                ProjectorBackground(theme: theme).equatable().ignoresSafeArea()
                VStack(alignment: .leading, spacing: h * 0.04) {
                    topBar(st, theme, h: h)
                    if st.game && st.phase == .open, let ends = st.endsAt, st.timerSec > 0 {
                        drainingTimer(ends: ends, total: st.timerSec, theme, h: h)
                    }
                    // The question area takes all the room between the top line and the footer.
                    content(st, theme, h: h, w: geo.size.width - h * 0.2).frame(maxHeight: .infinity, alignment: .top)
                    // The footer always shows in full; the question above it sizes itself to what's left.
                    footer(st, theme, h: h).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                }
                .padding(.horizontal, h * 0.1)
                .padding(.top, h * 0.08)
                .padding(.bottom, h * 0.07)
                }
            }
            .foregroundStyle(theme.text)
        }
        .overlay { ProjectorOverlay() } // the phone's laser pointer and blank screen
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .environment(\.projectorTheme, theme)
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
    private func waitingList(_ waiting: [WaitingStudent], _ theme: ProjectorTheme, h: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach([1, 0.82, 0.68, 0.56, 0.46, 0.38] as [CGFloat], id: \.self) { s in
                waitingChips(waiting, theme, h: h, scale: s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func waitingChips(_ waiting: [WaitingStudent], _ theme: ProjectorTheme, h base: CGFloat, scale: CGFloat) -> some View {
        let h = base * scale
        let shown = (waiting + leaving).sorted { $0.card < $1.card }
        let gone = Set(leaving.map(\.card))
        return VStack(alignment: .leading, spacing: h * 0.012) {
            Text(waiting.isEmpty ? "Everyone has answered" : "Still to answer (\(waiting.count))")
                .font(theme.body(base * 0.026, weight: .semibold)).foregroundStyle(theme.muted)
            FlowLayout(spacing: h * 0.012) {
                ForEach(shown) { s in
                    let done = gone.contains(s.card)
                    let ink = done ? theme.onRight : theme.onChip
                    HStack(spacing: h * 0.01) {
                        Text("\(s.card)").font(theme.display(h * 0.03)).monospacedDigit()
                            .foregroundStyle(done ? theme.right : ink)
                            .frame(minWidth: h * 0.048, minHeight: h * 0.048)
                            .background(RoundedRectangle(cornerRadius: theme.radius(h * 0.008), style: .continuous).fill(done ? ink : ink.opacity(0.16)))
                        Text(s.name).font(theme.body(h * 0.034, weight: .semibold)).foregroundStyle(ink)
                    }
                    .padding(.leading, h * 0.009).padding(.trailing, h * 0.02).padding(.vertical, h * 0.009)
                    .background(RoundedRectangle(cornerRadius: theme.radius(h * 0.014), style: .continuous).fill(done ? theme.right : theme.chip))
                    .overlay {
                        if let o = theme.outline {
                            RoundedRectangle(cornerRadius: theme.radius(h * 0.014), style: .continuous).strokeBorder(o, lineWidth: theme.outlineWidth(h) * 0.6)
                        }
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: shown.map(\.card))
        }
    }

    // MARK: Top bar

    private func topBar(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        HStack(spacing: h * 0.018) {
            DashCardsMark(size: h * 0.042, inverted: theme.isDark)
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
            .font(theme.body(h * 0.027, weight: .medium))
            .foregroundStyle(theme.muted)
            .lineLimit(1)
            if st.game && st.phase != .idle { tag(st.teamRule == nil ? "GAME" : "TEAM GAME", fill: theme.tile, ink: theme.onTile, theme, h: h) }
            if st.timeUp { tag("TIME'S UP", fill: theme.wrong, ink: theme.onWrong, theme, h: h) }
            Spacer()
            if st.phase == .open, !st.game, let ends = st.endsAt {
                TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
                    let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                    Text(clock(left)).font(theme.display(h * 0.054)).monospacedDigit()
                        .foregroundStyle(left <= 5 ? theme.wrong : theme.text)
                }
            }
        }
    }

    private func tag(_ text: String, fill: Color, ink: Color, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        Text(text).font(theme.display(h * 0.022 * theme.scale)).tracking(h * 0.002).foregroundStyle(ink)
            .padding(.horizontal, h * 0.014).padding(.vertical, h * 0.006)
            .background(Capsule().fill(fill))
    }

    /// Game mode: the countdown as a bar that drains, with the seconds beside it.
    private func drainingTimer(ends: Date, total: Int, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let leftExact = max(0, ends.timeIntervalSince(ctx.date))
            let left = Int(ceil(leftExact))
            let urgent = left <= 5
            HStack(spacing: h * 0.03) {
                ThemedBar(fraction: leftExact / Double(max(1, total)), fill: urgent ? theme.wrong : theme.bar, track: theme.track, height: h * 0.028)
                Text("\(left)").font(theme.display(h * 0.075)).monospacedDigit()
                    .foregroundStyle(urgent ? theme.wrong : theme.text)
                    .frame(minWidth: h * 0.1, alignment: .trailing)
            }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat, w: CGFloat) -> some View {
        switch st.phase {
        case .idle:
            centered("DashCards", sub: "Waiting for the teacher to start…", theme, h: h)
        case .ready:
            centered("Get your cards ready",
                     sub: "Turn your card so your answer's letter is on top, then hold it up facing the front."
                        + (st.game ? (st.speedBonus ? " Right answers score points, and faster answers score more." : " Right answers score points.") : ""),
                     theme, h: h)
        case .done where st.leaderboard.isEmpty:
            centered("All done", sub: nil, theme, h: h)
        case .done:
            podium(st.leaderboard, rounds: st.teamRule == .rounds, theme, h: h)
        case .scoreboard:
            scoreboard(st.leaderboard, teams: st.teamRule != nil, rounds: st.teamRule == .rounds, theme, h: h)
        default:
            // A long "still to answer" list makes room by shrinking the question and options a little.
            let waiting = st.phase == .open ? st.waiting : nil
            let n = waiting?.count ?? 0
            let k: CGFloat = n > 24 ? 0.66 : n > 12 ? 0.78 : n > 6 ? 0.9 : 1
            if let waiting {
                VStack(alignment: .leading, spacing: h * 0.05 * k) {
                    ProjectorQuestionBlock(st: st, h: h, w: w, k: k, roomy: false)
                    waitingList(waiting, theme, h: h)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // As big as the screen allows: the largest size whose question and answers fit
                // completely above the footer (measured in the theme's own fonts, so nothing is
                // ever cut off however wide its letters are).
                FirstThatFits {
                    ForEach([2.0, 1.75, 1.5, 1.3, 1.15, 1.0, 0.88, 0.76, 0.66, 0.56, 0.48, 0.4] as [CGFloat], id: \.self) { s in
                        ProjectorQuestionBlock(st: st, h: h, w: w, k: s)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: Game scoreboard

    private func scoreText(_ score: Int, rounds: Bool) -> String {
        rounds ? (score == 1 ? "1 round" : "\(score) rounds") : score.formatted()
    }

    private func scoreboard(_ rows: [LeaderRow], teams: Bool, rounds: Bool, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        let top = max(1, rows.first?.score ?? 1)
        return VStack(alignment: .leading, spacing: h * 0.022) {
            Text(rows.isEmpty ? "No points yet" : teams ? "Team standings" : "Leaderboard").font(theme.display(h * 0.075)).tracking(theme.tracking(h * 0.075) * 0.4)
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(spacing: h * 0.025) {
                    ThemedLetterTile(letter: "\(i + 1)", size: h * 0.075, fill: i == 0 ? theme.accent : theme.tile, letterColor: i == 0 ? theme.onAccent : theme.onTile)
                    VStack(alignment: .leading, spacing: h * 0.008) {
                        HStack(spacing: h * 0.015) {
                            Text(r.name).font(theme.body(h * 0.042, weight: .semibold)).lineLimit(1)
                            movement(r, theme, h: h)
                            if r.gained > 0 {
                                Text(rounds ? "won the round" : "+\(r.gained)").font(theme.display(h * 0.03)).monospacedDigit().foregroundStyle(theme.accent)
                            }
                        }
                        ThemedBar(fraction: Double(r.score) / Double(top), fill: i == 0 ? theme.accent : theme.bar, track: theme.track, height: h * 0.012)
                            .animation(.spring(duration: 0.8), value: r.score)
                    }
                    Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.05)).monospacedDigit()
                        .frame(minWidth: h * 0.2, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: h * 1.55, alignment: .leading)
    }

    @ViewBuilder
    private func movement(_ r: LeaderRow, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        let size = h * 0.024 * theme.scale
        if r.isNew {
            Text("NEW").font(theme.display(size)).foregroundStyle(theme.onAccent)
                .padding(.horizontal, size * 0.5).padding(.vertical, size * 0.15).background(Capsule().fill(theme.accent))
        } else if r.move > 0 {
            Text("▲ \(r.move)").font(theme.display(size)).foregroundStyle(theme.right)
        } else if r.move < 0 {
            Text("▼ \(-r.move)").font(theme.display(size)).foregroundStyle(theme.wrong)
        }
    }

    /// Final scores in game mode: the top three on a podium, the rest under it.
    private func podium(_ rows: [LeaderRow], rounds: Bool, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        let order = [1, 0, 2].filter { $0 < rows.count } // 2nd, 1st, 3rd
        let heights: [CGFloat] = [0.34, 0.25, 0.18]
        return VStack(alignment: .leading, spacing: h * 0.03) {
            Text("Final scores").font(theme.display(h * 0.075)).tracking(theme.tracking(h * 0.075) * 0.4)
            HStack(alignment: .bottom, spacing: h * 0.03) {
                ForEach(order, id: \.self) { i in
                    let r = rows[i]
                    let block = RoundedRectangle(cornerRadius: theme.radius(h * 0.03), style: .continuous)
                    VStack(spacing: h * 0.014) {
                        Text(r.name).font(theme.body(h * (i == 0 ? 0.048 : 0.038), weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.034)).monospacedDigit().foregroundStyle(theme.muted)
                        ZStack(alignment: .top) {
                            block.fill(i == 0 ? theme.accent : theme.tile)
                            if let o = theme.outline { block.strokeBorder(o, lineWidth: theme.outlineWidth(h)) }
                            Text("\(i + 1)").font(theme.display(h * (i == 0 ? 0.11 : 0.085)))
                                .foregroundStyle(i == 0 ? theme.onAccent : theme.onTile).padding(.top, h * 0.025)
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
                            ThemedLetterTile(letter: "\(i + 1)", size: h * 0.05)
                            Text(r.name).font(theme.body(h * 0.032, weight: .semibold))
                            Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.03)).monospacedDigit().foregroundStyle(theme.muted)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Footer

    @ViewBuilder
    private func footer(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        if let name = st.callOn, st.phase == .results || st.phase == .reveal {
            HStack(alignment: .center, spacing: h * 0.03) {
                footerLine(st, theme, h: h)
                Spacer(minLength: h * 0.03)
                // The teacher chose to show who's explaining: a name, never their answer.
                let card = RoundedRectangle(cornerRadius: theme.radius(h * 0.02), style: .continuous)
                HStack(spacing: h * 0.02) {
                    Image(systemName: "person.wave.2").font(.system(size: h * 0.04, weight: .semibold)).foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("EXPLAIN YOUR THINKING").font(theme.body(h * 0.022, weight: .semibold)).tracking(h * 0.001).foregroundStyle(theme.muted)
                        Text(name).font(theme.body(h * 0.055, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
                .padding(.horizontal, h * 0.03).padding(.vertical, h * 0.015)
                .background(card.fill(theme.panel))
                .overlay(card.strokeBorder(theme.panelLine, lineWidth: max(1, max(h * 0.003, theme.outlineWidth(h)))))
            }
        } else {
            footerLine(st, theme, h: h)
        }
    }

    @ViewBuilder
    private func footerLine(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        if st.phase == .open && st.game {
            // The countdown bar is already at the top; keep this one plain so they don't look alike.
            Text("\(st.answered) of \(st.expected) answered").font(theme.display(h * 0.045)).monospacedDigit()
        } else if st.phase == .open {
            HStack(spacing: h * 0.03) {
                ThemedBar(fraction: Double(st.answered) / Double(max(1, st.expected)), fill: theme.bar, track: theme.track, height: h * 0.017)
                    .animation(.easeOut(duration: 0.3), value: st.answered)
                Text("\(st.answered) of \(st.expected) answered").font(theme.body(h * 0.037, weight: .semibold)).monospacedDigit()
            }
        } else if st.phase == .reveal, st.game, let key = st.correct {
            let right = st.counts[safe: key] ?? 0
            HStack(spacing: h * 0.02) {
                ThemedLetterTile(letter: st.letters[safe: key] ?? "?", size: h * 0.06, fill: theme.right, letterColor: theme.onRight)
                Text(right == 1 ? "1 person got it right" : "\(right) people got it right")
                    .font(theme.display(h * 0.045))
            }
        } else if st.phase == .results || st.phase == .reveal {
            Text(st.timeUp ? "Time's up · \(st.answered) answered" : "\(st.answered) answered")
                .font(theme.body(h * 0.037, weight: .semibold)).monospacedDigit()
        }
    }

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private func centered(_ title: String, sub: String?, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: h * 0.025) {
            Text(title).font(theme.display(h * 0.1)).tracking(theme.tracking(h * 0.1))
            if let sub { Text(sub).font(theme.body(h * 0.04)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: h * 1.5, alignment: .leading)
        .padding(.top, h * 0.08)
    }
}

/// The question and its answers at size `k`, with its picture if it has one (see QuestionPictureLayout),
/// in the theme from the environment. `roomy`: the picture may take most of the height (false while the
/// "still to answer" list shares the screen).
struct ProjectorQuestionBlock: View {
    let st: ProjectorState
    let h: CGFloat
    let w: CGFloat
    let k: CGFloat
    var roomy = true
    @Environment(\.projectorTheme) private var theme

    var body: some View {
        let size = h * (st.game && st.phase == .open ? 0.085 : 0.094) * k
        let text = theme.richDisplay(st.question ?? "", size: size)
            .font(theme.display(size)).tracking(theme.tracking(size))
            .fixedSize(horizontal: false, vertical: true)
        let picture = h * 0.012
        if let img = st.image {
            let layout = QuestionPictureLayout(image: img, options: st.options, h: h, w: w, k: k, roomy: roomy)
            switch layout.place {
            case .beside:
                HStack(alignment: .top, spacing: layout.gap) {
                    VStack(alignment: .leading, spacing: h * 0.05 * k) {
                        text
                        ProjectorAnswers(st: st, h: h, k: k, columns: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    QuestionImageView(image: img, cornerRadius: theme.radius(picture)).frame(width: layout.size.width, height: layout.size.height)
                }
            case .besideAnswers:
                VStack(alignment: .leading, spacing: h * 0.05 * k) {
                    text
                    HStack(alignment: .top, spacing: layout.gap) {
                        QuestionImageView(image: img, cornerRadius: theme.radius(picture)).frame(width: layout.size.width, height: layout.size.height)
                        ProjectorAnswers(st: st, h: h, k: k, columns: 1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .above:
                VStack(alignment: .leading, spacing: h * 0.04 * k) {
                    text
                    QuestionImageView(image: img, cornerRadius: theme.radius(picture)).frame(width: layout.size.width, height: layout.size.height)
                    ProjectorAnswers(st: st, h: h, k: k)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: h * 0.05 * k) {
                text
                ProjectorAnswers(st: st, h: h, k: k)
            }
        }
    }
}

/// The answers: letter tiles and text (or coloured cards, in Bold), with counts and bars after the
/// lock and the right one marked with a ✓ after Reveal (never colour alone).
struct ProjectorAnswers: View {
    let st: ProjectorState
    let h: CGFloat
    var k: CGFloat = 1
    var columns = 2
    @Environment(\.projectorTheme) private var theme

    var body: some View {
        let grid = columns == 1 ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: h * 0.05), GridItem(.flexible())]
        let cards = theme.answerCards
        LazyVGrid(columns: grid, alignment: .leading, spacing: h * (cards ? 0.022 : 0.028) * k) {
            ForEach(Array(st.options.enumerated()), id: \.offset) { i, o in
                answer(i, o)
            }
        }
    }

    private func answer(_ i: Int, _ o: String) -> some View {
        let total = max(1, st.counts.reduce(0, +))
        let showCounts = st.phase == .results || st.phase == .reveal
        let right = st.phase == .reveal && st.correct == i
        let dim = st.phase == .reveal && st.correct != nil && st.correct != i
        let card = theme.answerFill(i)
        let ink = card == nil ? theme.text : theme.onAnswer
        let tile = h * 0.089 * k * (card == nil ? 1 : 0.8)
        let shape = RoundedRectangle(cornerRadius: theme.radius(h * 0.016 * max(k, 0.6)), style: .continuous)
        return VStack(alignment: .leading, spacing: h * 0.012) {
            HStack(spacing: h * 0.027) {
                if let card {
                    // A white tile with the card's colour in it, so the letter reads on any card.
                    ThemedLetterTile(letter: st.letters[safe: i] ?? "?", size: tile, fill: theme.onAnswer, letterColor: card)
                        .overlay(alignment: .topTrailing) { if right { tick(tile, fill: theme.onAnswer, mark: card) } }
                } else {
                    ThemedLetterTile(letter: st.letters[safe: i] ?? "?", size: tile,
                                     fill: right ? theme.right : theme.tile, letterColor: right ? theme.onRight : theme.onTile)
                        .overlay(alignment: .topTrailing) { if right { tick(tile, fill: theme.onRight, mark: theme.right) } }
                }
                theme.richBody(o, size: h * 0.05 * k, weight: card == nil ? .medium : .semibold).foregroundStyle(ink)
                    .lineLimit(2).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if showCounts { Text("\(st.counts[safe: i] ?? 0)").font(theme.display(h * 0.05)).monospacedDigit().foregroundStyle(ink) }
            }
            if showCounts {
                ThemedBar(fraction: Double(st.counts[safe: i] ?? 0) / Double(total),
                          fill: card == nil ? (right ? theme.right : theme.bar) : theme.onAnswer,
                          track: card == nil ? theme.track : Color.black.opacity(0.22), height: h * 0.012)
                    .animation(.easeOut(duration: 0.6), value: st.counts)
            }
        }
        .padding(card != nil || theme.outline != nil ? h * 0.016 * max(k, 0.6) : 0)
        .background { if let card { shape.fill(card) } }
        .overlay {
            if let o = theme.outline {
                shape.strokeBorder(o, lineWidth: theme.outlineWidth(h) * (right ? 2 : 1))
            } else if card != nil, right {
                shape.strokeBorder(theme.text, lineWidth: max(2, h * 0.006))
            }
        }
        .opacity(dim ? (card == nil ? 0.35 : 0.45) : 1)
    }

    /// The ✓ on the right answer's tile.
    private func tick(_ tile: CGFloat, fill: Color, mark: Color) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: tile * 0.26, weight: .black))
            .foregroundStyle(mark)
            .frame(width: tile * 0.42, height: tile * 0.42)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(mark, lineWidth: max(1, tile * 0.04)))
            .offset(x: tile * 0.16, y: -tile * 0.16)
            .accessibilityLabel("Right answer")
    }
}

/// A rounded bar on its track, `fraction` full.
struct ThemedBar: View {
    let fraction: Double
    let fill: Color
    let track: Color
    let height: CGFloat
    @Environment(\.projectorTheme) private var theme

    var body: some View {
        GeometryReader { g in
            Capsule().fill(track)
                .overlay(alignment: .leading) {
                    Capsule().fill(fill).frame(width: g.size.width * CGFloat(min(1, max(0, fraction))))
                }
                .overlay { if let o = theme.outline { Capsule().strokeBorder(o, lineWidth: max(1, height * 0.12)) } }
        }
        .frame(height: height)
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
            size = image.fitted(in: CGSize(width: w * 0.44, height: h * (roomy ? min(0.62, 0.52 * k) : 0.5 * k)))
        } else if longest <= 28 {
            place = .besideAnswers
            size = image.fitted(in: CGSize(width: w * 0.56, height: h * (roomy ? min(0.56, 0.46 * k) : 0.44 * k)))
        } else {
            place = .above
            size = image.fitted(in: CGSize(width: w, height: h * (roomy ? min(0.38, 0.3 * k) : 0.26 * k)))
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
