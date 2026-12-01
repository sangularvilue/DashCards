import SwiftUI

/// What the class sees (design bible §7, "Projector"). Always light. Never
/// shows who has or hasn't answered; counts appear only after the lock.
struct ProjectorView: View {
    @State private var feed = ProjectorFeed.shared
    private let ink = Theme.ink
    private let muted = Color(hex: 0x4F5A5B)

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let st = feed.state
            ZStack {
                Color.white.ignoresSafeArea()
                VStack(alignment: .leading, spacing: h * 0.045) {
                    topBar(st, h: h)
                    content(st, h: h)
                    Spacer(minLength: 0)
                    footer(st, h: h)
                }
                .padding(.horizontal, h * 0.1)
                .padding(.top, h * 0.08)
                .padding(.bottom, h * 0.07)
            }
            .foregroundStyle(ink)
        }
        .environment(\.colorScheme, .light)
    }

    private func topBar(_ st: ProjectorState, h: CGFloat) -> some View {
        HStack(spacing: h * 0.018) {
            DashCardsMark(size: h * 0.042)
            Group {
                if st.total > 0, [.open, .results, .reveal].contains(st.phase) {
                    Text("Question \(min(st.index + 1, st.total)) of \(st.total)")
                } else {
                    Text(st.title)
                }
            }
            .font(.system(size: h * 0.027, weight: .medium))
            .foregroundStyle(muted)
            Spacer()
            if st.phase == .open, let ends = st.endsAt {
                TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
                    let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                    Text(String(format: "%d:%02d", left / 60, left % 60))
                        .font(Theme.display(h * 0.054)).monospacedDigit()
                        .foregroundStyle(left <= 5 ? Theme.wrong : ink)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ st: ProjectorState, h: CGFloat) -> some View {
        switch st.phase {
        case .idle:
            centered("DashCards", sub: "Waiting for the teacher to start…", h: h)
        case .ready:
            centered("Get your cards ready", sub: "Turn your card so your answer's letter is on top, then hold it up facing the front.", h: h)
        case .done where st.leaderboard.isEmpty:
            centered("All done", sub: nil, h: h)
        case .scoreboard, .done:
            VStack(alignment: .leading, spacing: h * 0.02) {
                Text(st.phase == .done ? "Final scores" : "Top scores").font(Theme.display(h * 0.07))
                ForEach(Array(st.leaderboard.enumerated()), id: \.offset) { i, r in
                    HStack(spacing: h * 0.025) {
                        LetterTile(letter: "\(i + 1)", size: h * 0.07)
                        Text(r.name).font(.system(size: h * 0.045, weight: .semibold))
                        Spacer()
                        Text(r.score.formatted()).font(Theme.display(h * 0.05)).monospacedDigit()
                    }
                }
                if st.leaderboard.isEmpty { Text("No points yet.").font(.system(size: h * 0.035)) }
            }
            .frame(maxWidth: h * 1.5, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: h * 0.05) {
                Text(st.question ?? "")
                    .font(Theme.display(h * 0.094)).tracking(-h * 0.0025)
                    .lineLimit(4).minimumScaleFactor(0.5)
                    .fixedSize(horizontal: false, vertical: true)
                options(st, h: h)
            }
        }
    }

    private func options(_ st: ProjectorState, h: CGFloat) -> some View {
        let total = max(1, st.counts.reduce(0, +))
        let showCounts = st.phase == .results || st.phase == .reveal
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: h * 0.05), GridItem(.flexible())], alignment: .leading, spacing: h * 0.028) {
            ForEach(Array(st.options.enumerated()), id: \.offset) { i, o in
                let right = st.phase == .reveal && st.correct == i
                let dim = st.phase == .reveal && st.correct != nil && st.correct != i
                VStack(alignment: .leading, spacing: h * 0.012) {
                    HStack(spacing: h * 0.027) {
                        LetterTile(letter: st.letters[safe: i] ?? "?", size: h * 0.089, fill: right ? Theme.right : ink)
                        Text(o).font(.system(size: h * 0.05, weight: .medium)).lineLimit(2).minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                        if showCounts { Text("\(st.counts[safe: i] ?? 0)").font(Theme.display(h * 0.05)).monospacedDigit() }
                    }
                    if showCounts {
                        GeometryReader { g in
                            Capsule().fill(Color(hex: 0xE6E8E8))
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

    @ViewBuilder
    private func footer(_ st: ProjectorState, h: CGFloat) -> some View {
        if st.phase == .open {
            HStack(spacing: h * 0.03) {
                GeometryReader { g in
                    Capsule().fill(Color(hex: 0xE6E8E8))
                        .overlay(alignment: .leading) {
                            Capsule().fill(ink).frame(width: g.size.width * CGFloat(st.answered) / CGFloat(max(1, st.expected)))
                                .animation(.easeOut(duration: 0.3), value: st.answered)
                        }
                }
                .frame(height: h * 0.017)
                Text("\(st.answered) of \(st.expected) answered").font(.system(size: h * 0.037, weight: .semibold)).monospacedDigit()
            }
        } else if st.phase == .results || st.phase == .reveal {
            Text("\(st.answered) answered").font(.system(size: h * 0.037, weight: .semibold)).monospacedDigit()
        }
    }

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
