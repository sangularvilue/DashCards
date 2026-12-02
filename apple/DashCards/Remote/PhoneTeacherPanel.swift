import SwiftUI
import DashCardsCore

/// The phone's compact teacher view, under its camera view, while it's the camera and
/// clicker for a Mac or iPad: where the question is, the counts after the lock, the
/// answer once revealed, and someone to call on. The Mac or iPad sends all of it
/// (HostStatus.teacher); the phone only asks for another name.
struct PhoneTeacherPanel: View {
    let view: TeacherView
    let answered: Int
    let expected: Int
    let onCallOn: () -> Void

    private static let letterNames = ["A", "B", "C", "D"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(view.number > 0 ? "Question \(view.number) of \(view.total)" : "Question")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(phaseText).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accentSoft))
            }
            if view.counts.isEmpty {
                Text("\(answered) of \(expected) answered · counts stay hidden until you lock.")
                    .font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.textMuted)
            } else {
                counts
            }
            if view.canCallOn || !view.callOn.isEmpty || !view.callOnNote.isEmpty {
                Divider().overlay(Theme.line)
                callOn
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
    }

    private var phaseText: String {
        switch view.phase {
        case .ready: "Ready"
        case .open: "Answering"
        case .locked: "Locked"
        case .revealed: "Answer shown"
        case .scores: "Scores"
        case .slide: "Slide"
        }
    }

    private var counts: some View {
        let most = max(1, view.counts.max() ?? 1)
        return VStack(spacing: 5) {
            ForEach(view.letters.indices, id: \.self) { i in
                let isKey = view.key == i
                HStack(spacing: 8) {
                    LetterTile(letter: Self.letterNames[safe: view.letters[i]] ?? "?", size: 24, fill: isKey ? Theme.right : Theme.ink)
                    GeometryReader { g in
                        Capsule().fill(Theme.sidebar)
                            .overlay(alignment: .leading) {
                                Capsule().fill(isKey ? Theme.right : Theme.accent)
                                    .frame(width: g.size.width * CGFloat(view.counts[safe: i] ?? 0) / CGFloat(most))
                            }
                    }
                    .frame(height: 8)
                    Text("\(view.counts[safe: i] ?? 0)" + (isKey ? " ✓" : ""))
                        .font(.system(size: 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(isKey ? Theme.right : Theme.text)
                        .frame(minWidth: 34, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var callOn: some View {
        if !view.callOn.isEmpty {
            HStack(spacing: 10) {
                if let a = view.callOnAnswer, view.letters.indices.contains(a) {
                    LetterTile(letter: Self.letterNames[safe: view.letters[a]] ?? "?", size: 34,
                               fill: view.key == nil ? Theme.ink : (view.key == a ? Theme.right : Theme.wrong))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Call on").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint)
                    Text(view.callOn).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    if !view.callOnNote.isEmpty { Text(view.callOnNote).font(.system(size: 12)).foregroundStyle(Theme.textMuted) }
                }
                Spacer(minLength: 0)
                if view.canCallOn { Button("Another", action: onCallOn).buttonStyle(SecondaryButtonStyle()) }
            }
        } else {
            HStack(spacing: 10) {
                if !view.callOnNote.isEmpty {
                    Text(view.callOnNote).font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                }
                Spacer(minLength: 0)
                if view.canCallOn { Button("Call on someone", action: onCallOn).buttonStyle(SecondaryButtonStyle()) }
            }
        }
    }
}

/// The phone's clicker: Back (in a lesson) beside the one big button for the host's next step.
struct PhoneClickerButtons: View {
    let title: String
    let canGoBack: Bool
    let onAdvance: () -> Void
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if canGoBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 54, height: 50)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(Theme.window))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(Theme.lineStrong))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            Button(title, action: onAdvance).buttonStyle(PrimaryButtonStyle(large: true))
        }
    }
}
