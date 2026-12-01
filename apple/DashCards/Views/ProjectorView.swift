import SwiftUI

/// What the class sees. Never shows who has or hasn't answered.
struct ProjectorView: View {
    @State private var feed = ProjectorFeed.shared
    private let teal = Color(red: 0.055, green: 0.42, blue: 0.40)
    private let green = Color(red: 0.11, green: 0.48, blue: 0.27)

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let st = feed.state
            ZStack {
                Color(red: 0.985, green: 0.98, blue: 0.97).ignoresSafeArea()
                VStack(alignment: .leading, spacing: h * 0.03) {
                    HStack {
                        Text(st.title)
                        Spacer()
                        if st.total > 0, st.phase != .idle { Text("Question \(min(st.index + 1, st.total)) of \(st.total)") }
                    }
                    .font(.system(size: h * 0.024))
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    content(st, h: h)
                    Spacer(minLength: 0)
                    footer(st, h: h)
                }
                .padding(.horizontal, geo.size.width * 0.04)
                .padding(.vertical, h * 0.03)
            }
            .foregroundStyle(Color(white: 0.09))
        }
        .environment(\.colorScheme, .light)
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
            VStack(spacing: h * 0.018) {
                Text(st.phase == .done ? "Final scores" : "Top scores").font(.system(size: h * 0.06, weight: .heavy))
                ForEach(Array(st.leaderboard.enumerated()), id: \.offset) { i, r in
                    HStack {
                        Text("\(i + 1)").frame(width: h * 0.06, alignment: .leading)
                        Text(r.name)
                        Spacer()
                        Text(r.score.formatted()).foregroundStyle(teal)
                    }
                    .font(.system(size: h * 0.044, weight: .bold))
                    .padding(.horizontal, h * 0.025).padding(.vertical, h * 0.014)
                    .background(RoundedRectangle(cornerRadius: h * 0.016).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: h * 0.016).stroke(Color(white: 0.85), lineWidth: 2))
                }
                if st.leaderboard.isEmpty { Text("No points yet.").font(.system(size: h * 0.03)) }
            }
            .frame(maxWidth: h * 1.6)
            .frame(maxWidth: .infinity)
        default:
            VStack(alignment: .leading, spacing: h * 0.03) {
                Text(st.question ?? "").font(.system(size: h * 0.052, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                let total = max(1, st.counts.reduce(0, +))
                let showCounts = st.phase == .results || st.phase == .reveal
                LazyVGrid(columns: [GridItem(.flexible(), spacing: h * 0.025), GridItem(.flexible())], spacing: h * 0.02) {
                    ForEach(Array(st.options.enumerated()), id: \.offset) { i, o in
                        let right = st.phase == .reveal && st.correct == i
                        let dim = st.phase == .reveal && st.correct != nil && st.correct != i
                        HStack(spacing: h * 0.02) {
                            Text(st.letters[safe: i] ?? "?")
                                .font(.system(size: h * 0.04, weight: .heavy)).foregroundStyle(.white)
                                .frame(width: h * 0.07, height: h * 0.07)
                                .background(RoundedRectangle(cornerRadius: h * 0.012).fill(right ? green : teal))
                            Text(o).font(.system(size: h * 0.036, weight: .semibold)).lineLimit(2)
                            Spacer()
                            if showCounts { Text("\(st.counts[safe: i] ?? 0)").font(.system(size: h * 0.04, weight: .heavy)) }
                        }
                        .padding(h * 0.016)
                        .background(alignment: .leading) {
                            GeometryReader { g in
                                Rectangle().fill(right ? green.opacity(0.18) : teal.opacity(0.14))
                                    .frame(width: showCounts ? g.size.width * CGFloat(st.counts[safe: i] ?? 0) / CGFloat(total) : 0)
                                    .animation(.easeOut(duration: 0.6), value: st.counts)
                            }
                        }
                        .background(.white)
                        .clipShape(RoundedRectangle(cornerRadius: h * 0.016))
                        .overlay(RoundedRectangle(cornerRadius: h * 0.016).stroke(right ? green : Color(white: 0.85), lineWidth: 2))
                        .opacity(dim ? 0.45 : 1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func footer(_ st: ProjectorState, h: CGFloat) -> some View {
        HStack {
            if st.phase == .open {
                Text("\(st.answered) of \(st.expected) answered").bold()
                Spacer()
                if let ends = st.endsAt {
                    TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
                        let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                        Text("\(left)").font(.system(size: h * 0.08, weight: .heavy).monospacedDigit())
                            .foregroundStyle(left <= 5 ? Color(red: 0.66, green: 0.2, blue: 0.12) : teal)
                    }
                } else {
                    Text("Hold up your card")
                }
            } else if st.phase == .results || st.phase == .reveal {
                Text("\(st.answered) answered").bold()
                Spacer()
            }
        }
        .font(.system(size: h * 0.032))
    }

    private func centered(_ title: String, sub: String?, h: CGFloat) -> some View {
        VStack(spacing: h * 0.02) {
            Text(title).font(.system(size: h * 0.08, weight: .heavy))
            if let sub { Text(sub).font(.system(size: h * 0.032)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
