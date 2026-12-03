import SwiftUI
import DashCardsCore

/// Under a question, while Shuffle answers is on: which of its answers stay put, or that it isn't
/// shuffled at all (`AnswerShuffle`). Nothing when it shuffles freely.
struct ShuffleNote: View {
    @AppStorage("run.shuffle") private var shuffleAnswers = false
    let options: [String]
    var size: CGFloat = 12

    var body: some View {
        if shuffleAnswers, let note = AnswerShuffle.note(options: options.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            Label(note, systemImage: "shuffle")
                .font(.system(size: size)).foregroundStyle(Theme.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Under a Shuffle answers toggle, while it's on: how many questions keep some answers in place or aren't shuffled.
struct ShuffleSummary: View {
    let questions: [Question]
    let on: Bool
    var size: CGFloat = 12

    var body: some View {
        if on, let text = AnswerShuffle.summary(questions: questions.map(\.options)) {
            Label(text, systemImage: "shuffle")
                .font(.system(size: size)).foregroundStyle(Theme.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
