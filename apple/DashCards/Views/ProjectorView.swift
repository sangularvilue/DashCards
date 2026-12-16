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
            // The area inside the margins.
            let area = CGSize(width: geo.size.width - h * 0.2, height: h * 0.85)
            let place = PicturePlace(st, area: area)
            ZStack {
                if st.phase == .slide {
                    // Lessons: the slide, full bleed, never cropped, on the theme's letterbox colour.
                    SlideProjection(slide: st.slide, next: st.nextSlide, matte: theme.letterbox)
                } else {
                ProjectorBackground(theme: theme).equatable().ignoresSafeArea()
                slideBody(st, theme, place: place, h: h, area: area)
                .padding(.horizontal, h * 0.1)
                .padding(.top, h * 0.08)
                .padding(.bottom, h * 0.07)
                }
            }
            .foregroundStyle(theme.text)
            // A wide picture shown alone glides into its place when the question opens.
            .animation(.spring(duration: 0.85, bounce: 0.12), value: place.key)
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

    /// Where the question's picture is on the slide: alone and as big as it goes (before a question with a wide
    /// picture opens), down the left of the slide with everything else beside it, or in a band under the top line.
    struct PicturePlace {
        enum Kind: Equatable { case none, alone, side, band }
        let kind: Kind
        let image: QuestionImage?
        /// Where the picture sits, inside the margins.
        let rect: CGRect
        /// The picture's size alone on the screen: it's drawn once at this size and scaled to `rect`, so it never
        /// redraws (and flickers) while it moves.
        let full: CGSize
        var size: CGSize { rect.size }
        var key: Kind { kind }

        /// The top line's height when a picture's place depends on it (alone, or a band under it), and the space after it.
        static func topLine(_ h: CGFloat) -> CGFloat { h * 0.065 }
        static func topGap(_ h: CGFloat) -> CGFloat { h * 0.04 }

        init(_ st: ProjectorState, area: CGSize) {
            let h = area.height / 0.85
            guard let img = st.image, [.picture, .open, .results, .reveal].contains(st.phase) else {
                kind = .none; image = nil; rect = .zero; full = .zero; return
            }
            image = img
            let below = Self.topLine(h) + Self.topGap(h)
            full = img.fitted(in: CGSize(width: area.width, height: area.height - below))
            if st.phase == .picture {
                kind = .alone
                // Centred under the top line, as big as it goes.
                let s = img.fitted(in: CGSize(width: area.width, height: area.height - below))
                rect = CGRect(x: (area.width - s.width) / 2, y: below + (area.height - below - s.height) / 2, width: s.width, height: s.height)
            } else if QuestionPictureLayout.place(img) == .band {
                kind = .band
                let s = img.fitted(in: CGSize(width: area.width, height: QuestionPictureLayout.bandHeight(img, area: area)))
                rect = CGRect(origin: CGPoint(x: 0, y: below), size: s)
            } else {
                kind = .side
                let s = img.fitted(in: CGSize(width: QuestionPictureLayout.sideWidth(img, area: area), height: area.height))
                rect = CGRect(origin: CGPoint(x: 0, y: (area.height - s.height) / 2), size: s)
            }
        }
    }

    /// The layouts leave an empty slot where the picture goes; one picture, drawn over them at the place worked
    /// out for it, moves and resizes when that place changes: from alone on the screen into its place beside the question.
    private func slideBody(_ st: ProjectorState, _ theme: ProjectorTheme, place: PicturePlace, h: CGFloat, area: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            layouts(st, theme, place: place, h: h, area: area)
                .frame(width: area.width, height: area.height, alignment: .topLeading)
            if let img = place.image {
                let k = place.rect.width / max(1, place.full.width)
                QuestionImageView(image: img, cornerRadius: theme.radius(h * 0.012) / max(k, 0.1))
                    .frame(width: place.full.width, height: place.full.height)
                    .scaleEffect(k)
                    .position(x: place.rect.midX, y: place.rect.midY)
                    .transition(.opacity)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    @ViewBuilder
    private func layouts(_ st: ProjectorState, _ theme: ProjectorTheme, place: PicturePlace, h: CGFloat, area: CGSize) -> some View {
        let gap = h * 0.05
        switch place.kind {
        case .none:
            mainColumn(st, theme, h: h, w: area.width)
        case .alone:
            VStack(alignment: .leading, spacing: PicturePlace.topGap(h)) {
                topBar(st, theme, h: h).frame(height: PicturePlace.topLine(h))
                Spacer(minLength: 0)
            }
            .transition(.identity)
        case .side:
            // The picture down the left of the slide; the top line, question, answers and footer beside it.
            HStack(alignment: .center, spacing: gap) {
                slot(place)
                mainColumn(st, theme, h: h, w: area.width - place.size.width - gap, beside: true)
                    .frame(maxHeight: .infinity)
            }
            // The question comes in once the picture has mostly made room (the slot is empty; the picture is drawn over it).
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: h * 0.08)).animation(.easeOut(duration: 0.45).delay(0.35)),
                                    removal: .identity))
        case .band:
            mainColumn(st, theme, h: h, w: area.width, band: slot(place))
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.45).delay(0.35)), removal: .identity))
        }
    }

    /// Where the picture goes in a layout: empty room its size (the picture is drawn over it).
    private func slot(_ place: PicturePlace) -> some View {
        Color.clear.frame(width: place.size.width, height: place.size.height)
    }

    /// The top line, the countdown, the question and its answers, and the footer. `beside`: next to a picture
    /// down the left (the answers in one column). `band`: a picture under the top line.
    private func mainColumn(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat, w: CGFloat, beside: Bool = false,
                            band: (some View)? = Optional<EmptyView>.none) -> some View {
        var plain = st
        if beside || band != nil { plain.image = nil } // the picture is placed by the slide
        return VStack(alignment: .leading, spacing: h * 0.04) {
            // Under a band the top line has a set height, so the picture's place is known.
            topBar(st, theme, h: h).frame(height: band == nil ? nil : PicturePlace.topLine(h))
            if let band { band.frame(maxWidth: .infinity, alignment: .leading) }
            if st.game && st.phase == .open, let ends = st.endsAt, st.timerSec > 0 {
                drainingTimer(ends: ends, total: st.timerSec, theme, h: h)
            }
            // The question area takes all the room between the top line and the footer.
            content(plain, theme, h: h, w: w, answerColumns: beside ? 1 : 2, compact: beside || band != nil).frame(maxHeight: .infinity, alignment: .top)
            // The footer always shows in full; the question above it sizes itself to what's left.
            footer(st, theme, h: h).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
    }

    /// "Still to answer": a chip per student, like their card. Answered ones flash green and drop out.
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

    /// Taking attendance: the slide starts empty, and each student's name joins it as their card reads.
    private func attendance(_ present: [WaitingStudent], _ theme: ProjectorTheme, h base: CGFloat) -> some View {
        let n = present.count
        let h = base * (n > 30 ? 0.62 : n > 20 ? 0.72 : n > 12 ? 0.85 : 1)
        return VStack(alignment: .leading, spacing: base * 0.035) {
            VStack(alignment: .leading, spacing: base * 0.015) {
                Text("Who's here?").font(theme.display(base * 0.085)).tracking(theme.tracking(base * 0.085))
                Text("Hold up your card, any way up, until your name appears.")
                    .font(theme.body(base * 0.036)).foregroundStyle(theme.muted)
            }
            FlowLayout(spacing: h * 0.014) {
                ForEach(present) { s in
                    HStack(spacing: h * 0.012) {
                        Text("\(s.card)").font(theme.display(h * 0.032)).monospacedDigit()
                            .foregroundStyle(theme.onRight)
                            .frame(minWidth: h * 0.054, minHeight: h * 0.054)
                            .background(RoundedRectangle(cornerRadius: theme.radius(h * 0.009), style: .continuous).fill(theme.onRight.opacity(0.18)))
                        Text(s.name).font(theme.body(h * 0.04, weight: .semibold)).foregroundStyle(theme.onRight)
                    }
                    .padding(.leading, h * 0.01).padding(.trailing, h * 0.024).padding(.vertical, h * 0.01)
                    .background(RoundedRectangle(cornerRadius: theme.radius(h * 0.016), style: .continuous).fill(theme.right))
                    .overlay {
                        if let o = theme.outline {
                            RoundedRectangle(cornerRadius: theme.radius(h * 0.016), style: .continuous).strokeBorder(o, lineWidth: theme.outlineWidth(h) * 0.6)
                        }
                    }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.45, bounce: 0.3), value: present.map(\.card))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Top bar

    private func topBar(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        HStack(spacing: h * 0.018) {
            DashCardsMark(size: h * 0.042, inverted: theme.isDark)
            Group {
                if let label = st.label, [.picture, .open, .results, .reveal, .scoreboard].contains(st.phase) {
                    Text(label)
                } else if st.total > 0, [.picture, .open, .results, .reveal].contains(st.phase) {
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
    /// `compact`: sharing the slide with a picture (the "still to answer" chips are smaller).
    private func content(_ st: ProjectorState, _ theme: ProjectorTheme, h: CGFloat, w: CGFloat, answerColumns: Int = 2, compact: Bool = false) -> some View {
        switch st.phase {
        case .idle:
            centered("DashCards", sub: "Waiting for the teacher to start…", theme, h: h)
        case .attendance:
            attendance(st.present ?? [], theme, h: h)
        case .ready:
            centered("Get your cards ready",
                     sub: "Turn your card so your answer's letter is on top, then hold it up facing the front."
                        + (st.game ? (st.speedBonus ? " Right answers score points, and faster answers score more." : " Right answers score points.") : ""),
                     theme, h: h)
        case .done where st.leaderboard.isEmpty:
            centered("All done", sub: nil, theme, h: h)
        case .done:
            podium(st.leaderboard, moreTied: st.moreTied, rounds: st.teamRule == .rounds, theme, h: h)
        case .scoreboard:
            scoreboard(st.leaderboard, moreTied: st.moreTied, teams: st.teamRule != nil, rounds: st.teamRule == .rounds, theme, h: h)
        default:
            // A long "still to answer" list makes room by shrinking the question and options a little.
            let waiting = st.phase == .open ? st.waiting : nil
            let n = waiting?.count ?? 0
            let k: CGFloat = n > 24 ? 0.66 : n > 12 ? 0.78 : n > 6 ? 0.9 : 1
            if let waiting {
                // The question, its answers and the list all show: the question steps down a size if they
                // don't fit (beside a picture the column is narrow).
                let chips: CGFloat = (n > 24 ? 0.56 : n > 12 ? 0.68 : n > 6 ? 0.82 : 1) * (compact ? 0.7 : 1)
                FirstThatFits {
                    ForEach([1, 0.88, 0.76, 0.66, 0.56, 0.48, 0.4, 0.34, 0.28] as [CGFloat], id: \.self) { s in
                        VStack(alignment: .leading, spacing: h * 0.05 * k * s) {
                            ProjectorQuestionBlock(st: st, h: h, w: w, k: k * s, answerColumns: answerColumns)
                            waitingChips(waiting, theme, h: h, scale: chips)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // As big as the screen allows: the largest size whose question and answers fit
                // completely above the footer (measured in the theme's own fonts, so nothing is
                // ever cut off however wide its letters are).
                FirstThatFits {
                    ForEach([2.0, 1.75, 1.5, 1.3, 1.15, 1.0, 0.88, 0.76, 0.66, 0.56, 0.48, 0.4] as [CGFloat], id: \.self) { s in
                        ProjectorQuestionBlock(st: st, h: h, w: w, k: s, answerColumns: answerColumns)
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

    private func scoreboard(_ rows: [LeaderRow], moreTied: Int, teams: Bool, rounds: Bool, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        let top = max(1, rows.first?.score ?? 1)
        return VStack(alignment: .leading, spacing: h * 0.022) {
            Text(rows.isEmpty ? "No points yet" : teams ? "Team standings" : "Leaderboard").font(theme.display(h * 0.075)).tracking(theme.tracking(h * 0.075) * 0.4)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: h * 0.025) {
                    ThemedLetterTile(letter: "\(r.place)", size: h * 0.075, fill: r.place == 1 ? theme.accent : theme.tile, letterColor: r.place == 1 ? theme.onAccent : theme.onTile)
                    VStack(alignment: .leading, spacing: h * 0.008) {
                        HStack(spacing: h * 0.015) {
                            Text(r.name).font(theme.body(h * 0.042, weight: .semibold)).lineLimit(1)
                            movement(r, theme, h: h)
                            if r.gained > 0 {
                                Text(rounds ? "won the round" : "+\(r.gained)").font(theme.display(h * 0.03)).monospacedDigit().foregroundStyle(theme.accent)
                            }
                        }
                        ThemedBar(fraction: Double(r.score) / Double(top), fill: r.place == 1 ? theme.accent : theme.bar, track: theme.track, height: h * 0.012)
                            .animation(.spring(duration: 0.8), value: r.score)
                    }
                    Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.05)).monospacedDigit()
                        .frame(minWidth: h * 0.2, alignment: .trailing)
                }
            }
            moreTiedLine(rows, moreTied, theme, h: h)
        }
        .frame(maxWidth: h * 1.55, alignment: .leading)
    }

    /// "and 4 more tied for 1st", when a tie runs past the end of the leaderboard.
    @ViewBuilder
    private func moreTiedLine(_ rows: [LeaderRow], _ n: Int, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        if n > 0, let place = rows.last?.place {
            let ordinal = ["1st", "2nd", "3rd"][safe: place - 1] ?? "\(place)th"
            Text("and \(n) more tied for \(ordinal)").font(theme.body(h * 0.032, weight: .semibold)).foregroundStyle(theme.muted)
        }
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

    /// Final scores in game mode: first, second and third on a podium, the rest under it.
    /// Tied teams or students stand at the same height with the same number, so a tie can put more than three up.
    private func podium(_ rows: [LeaderRow], moreTied: Int, rounds: Bool, _ theme: ProjectorTheme, h: CGFloat) -> some View {
        let up = rows.filter { $0.place <= 3 }.count
        // The leader in the middle, the rest outward: 2nd, 1st, 3rd.
        let order = (0..<up).filter { $0 % 2 == 1 }.reversed() + (0..<up).filter { $0 % 2 == 0 }
        let heights: [CGFloat] = [0.34, 0.25, 0.18]
        return VStack(alignment: .leading, spacing: h * 0.03) {
            Text("Final scores").font(theme.display(h * 0.075)).tracking(theme.tracking(h * 0.075) * 0.4)
            HStack(alignment: .bottom, spacing: h * 0.03) {
                ForEach(order, id: \.self) { i in
                    let r = rows[i], first = r.place == 1
                    let block = RoundedRectangle(cornerRadius: theme.radius(h * 0.03), style: .continuous)
                    VStack(spacing: h * 0.014) {
                        Text(r.name).font(theme.body(h * (first ? 0.048 : 0.038), weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.034)).monospacedDigit().foregroundStyle(theme.muted)
                        ZStack(alignment: .top) {
                            block.fill(first ? theme.accent : theme.tile)
                            if let o = theme.outline { block.strokeBorder(o, lineWidth: theme.outlineWidth(h)) }
                            Text("\(r.place)").font(theme.display(h * (first ? 0.11 : 0.085)))
                                .foregroundStyle(first ? theme.onAccent : theme.onTile).padding(.top, h * 0.025)
                        }
                        .frame(height: h * heights[r.place - 1])
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: h * (up > 3 ? 1.55 : 1.3))
            if rows.count > up {
                HStack(spacing: h * 0.05) {
                    ForEach(Array(rows.enumerated().dropFirst(up)), id: \.offset) { _, r in
                        HStack(spacing: h * 0.015) {
                            ThemedLetterTile(letter: "\(r.place)", size: h * 0.05)
                            Text(r.name).font(theme.body(h * 0.032, weight: .semibold))
                            Text(scoreText(r.score, rounds: rounds)).font(theme.display(h * 0.03)).monospacedDigit().foregroundStyle(theme.muted)
                        }
                    }
                }
            }
            moreTiedLine(rows, moreTied, theme, h: h)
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
        if st.phase == .attendance {
            HStack(spacing: h * 0.03) {
                ThemedBar(fraction: Double(st.answered) / Double(max(1, st.expected)), fill: theme.bar, track: theme.track, height: h * 0.017)
                    .animation(.easeOut(duration: 0.3), value: st.answered)
                Text("\(st.answered) of \(st.expected) here").font(theme.body(h * 0.037, weight: .semibold)).monospacedDigit()
            }
        } else if st.phase == .open && st.game {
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

/// The question and its answers at size `k`, in the theme from the environment. A question's picture is
/// placed by the slide around it (ProjectorView.PicturePlace), never in here.
struct ProjectorQuestionBlock: View {
    let st: ProjectorState
    let h: CGFloat
    let w: CGFloat
    let k: CGFloat
    /// Answers in two columns, or one beside a picture on the slide.
    var answerColumns = 2
    @Environment(\.projectorTheme) private var theme

    var body: some View {
        let size = h * (st.game && st.phase == .open ? 0.085 : 0.094) * k
        VStack(alignment: .leading, spacing: h * 0.05 * k) {
            theme.richDisplay(st.question ?? "", size: size)
                .font(theme.display(size)).tracking(theme.tracking(size))
                .fixedSize(horizontal: false, vertical: true)
            ProjectorAnswers(st: st, h: h, k: k, columns: answerColumns)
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

/// Where a question's picture goes on the projector (and the stage, which copies it), designed so the picture,
/// the question and the answers all read from the back of the room:
/// - upright, square or landscape: down the left of the slide, with the top line, question, answers and footer
///   in a column beside it (an upright picture runs the full height; a landscape one takes about half the width)
/// - panoramic (more than twice as wide as tall): in a band under the top line, the question and answers below
/// A wide picture (landscape or panoramic) can also show alone first, as big as the screen allows.
enum QuestionPictureLayout {
    enum Place { case side, band }

    static func place(_ image: QuestionImage) -> Place { image.aspect >= 2.1 ? .band : .side }

    /// Shown alone before its question opens (when the teacher wants that): landscape and panoramic pictures.
    static func showsFirst(_ image: QuestionImage) -> Bool { image.aspect >= 1.25 }

    /// The widest the picture's column may be, inside the margins (`area`).
    static func sideWidth(_ image: QuestionImage, area: CGSize) -> CGFloat {
        min(area.height * image.aspect, area.width * (image.aspect < 1.25 ? 0.42 : 0.52))
    }

    /// The tallest a panoramic picture's band may be.
    static func bandHeight(_ image: QuestionImage, area: CGSize) -> CGFloat {
        min(area.width / image.aspect, area.height * 0.32)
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
