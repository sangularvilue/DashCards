import SwiftUI
import DashCardsCore

/// The teacher's screen during a session: camera, question, results and who has answered.
struct LiveSessionView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @Bindable var controller: SessionController
    let onEnd: () -> Void
    @State private var picking: Enrollment?

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 700
            Group {
                if wide {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 12) { camera; questionCard }.frame(maxWidth: .infinity)
                        roster.frame(width: min(420, geo.size.width * 0.4))
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 12) { camera.frame(height: 240); questionCard; roster }
                    }
                }
            }
            .padding()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("End session", role: .destructive, action: onEnd)
            }
        }
        .background {
            // Hardware keys and Bluetooth presentation clickers: → , Space, Page Down = next step.
            Group {
                Button("") { controller.advance() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { controller.advance() }.keyboardShortcut(.space, modifiers: [])
                Button("") { controller.advance() }.keyboardShortcut(.pageDown, modifiers: [])
            }
            .opacity(0)
        }
        .confirmationDialog(picking.map { "Answer for \($0.name)" } ?? "", isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), titleVisibility: .visible) {
            if let e = picking, let q = controller.question {
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                    Button("\(["A", "B", "C", "D"][i]). \(o)") { controller.setManual(e.id, i) }
                }
                Button("Clear answer", role: .destructive) { controller.setManual(e.id, nil) }
            }
        }
    }

    @ViewBuilder private var camera: some View {
        if !scanner.isRunning && remoteHost.state != .off {
            RemoteCameraStatus(host: remoteHost)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    Button("Use this device's camera") { Task { await scanner.start() } }
                        .font(.caption).buttonStyle(.bordered).padding(8)
                }
                .frame(minHeight: 200)
        } else {
            localCamera
        }
    }

    private var localCamera: some View {
        CameraPreview(scanner: scanner)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topLeading) {
                Text(scanner.errorMessage ?? "\(scanner.detections.count) cards in view · \(Int(scanner.fps.rounded())) fps")
                    .font(.caption.weight(.semibold)).padding(6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6)).padding(8)
            }
            .frame(minHeight: 200)
    }

    private var questionCard: some View {
        let q = controller.question
        let counts = controller.counts()
        let total = max(1, counts.reduce(0, +))
        let showResults = [.results, .reveal, .scoreboard].contains(controller.phase)
        let revealed = controller.phase == .reveal || controller.phase == .scoreboard
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Question \(controller.index + 1) of \(controller.total)").foregroundStyle(.secondary)
                Spacer()
                if controller.phase == .open, let ends = controller.endsAt {
                    TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                        Text("\(max(0, Int(ceil(ends.timeIntervalSince(ctx.date)))))s").monospacedDigit().bold()
                    }
                }
                Text(phaseLabel).font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(.quaternary))
            }
            if controller.phase == .ready {
                Text("The projector says “Get your cards ready”. Start when the class is ready.").foregroundStyle(.secondary)
            } else if let q {
                Text(q.text).font(.title3.weight(.semibold))
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                    HStack {
                        Text(["A", "B", "C", "D"][i]).bold().frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 6).fill(revealed && q.correct == i ? Color.green : Color.secondary.opacity(0.2)))
                            .foregroundStyle(revealed && q.correct == i ? .white : .primary)
                        Text(o)
                        if q.correct == i { Text("(answer)").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        if showResults { Text("\(counts[i])").bold().monospacedDigit() }
                    }
                    .padding(6)
                    .background(alignment: .leading) {
                        GeometryReader { g in
                            Rectangle().fill(Color.accentColor.opacity(0.15))
                                .frame(width: showResults ? g.size.width * CGFloat(counts[i]) / CGFloat(total) : 0)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            Button { controller.advance() } label: {
                Text(controller.advanceLabel).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            ProjectorHint().font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
    }

    private var phaseLabel: String {
        switch controller.phase {
        case .ready: "Ready"
        case .open: "Answering"
        case .results: "Results"
        case .reveal: "Answer shown"
        case .scoreboard: "Scores"
        case .done: "Done"
        }
    }

    private var roster: some View {
        let answers = controller.answers()
        let q = controller.question
        let revealed = controller.phase == .reveal || controller.phase == .scoreboard
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(answers.count) of \(controller.roster.count) answered").font(.headline)
                Spacer()
                if !controller.strangers.isEmpty {
                    Text("Not on this class: card \(controller.strangers.sorted().map(String.init).joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                ForEach(controller.roster) { e in
                    let a = answers[e.id]
                    let fill: Color = {
                        guard let a else { return .clear }
                        if revealed, let key = q?.correct { return a.answer == key ? .green.opacity(0.2) : .red.opacity(0.18) }
                        return Color.accentColor.opacity(0.15)
                    }()
                    Button { if controller.phase != .ready { picking = e } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).font(.callout.weight(.semibold)).lineLimit(1)
                            HStack {
                                Text("#\(e.card)").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(a == nil ? (controller.phase == .open ? "…" : "–")
                                     : controller.phase == .open ? "✓" : ["A", "B", "C", "D"][a!.answer] + (a!.manual ? "*" : ""))
                                    .font(.caption.weight(.bold))
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(a == nil ? Color.secondary.opacity(0.4) : Color.accentColor.opacity(0.6),
                                                                               style: StrokeStyle(lineWidth: 1, dash: a == nil && controller.phase == .open ? [4] : [])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("While answering, tiles show only who has answered. Letters appear after you lock. Tap a student to enter an answer by hand (*).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
