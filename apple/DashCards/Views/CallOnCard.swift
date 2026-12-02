import SwiftUI
import DashCardsCore

/// "Call on someone": after the lock, suggests a student to explain their answer.
/// Teacher's screen only; the projector gets the name only when the teacher shows it.
struct CallOnCard: View {
    @Bindable var controller: SessionController

    var body: some View {
        let hasKey = controller.question?.correct != nil
        let revealed = controller.phase == .reveal
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Call on someone").font(.system(size: 16, weight: .bold)).lineLimit(1).layoutPriority(1)
                Spacer()
                Picker("Who", selection: Binding(get: { controller.effectiveCallOnIntent }, set: { controller.callOnIntent = $0 })) {
                    ForEach(CallOnIntent.allCases.filter { $0.applies(hasKey: hasKey) }, id: \.self) { Text($0.shortTitle).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel("Who to call on")
            }
            if let c = controller.callOn {
                HStack(spacing: 16) {
                    let key = controller.question?.correct
                    LetterTile(letter: controller.letter(c.answer), size: 56,
                               fill: revealed && key != nil ? (c.answer == key ? Theme.right : Theme.wrong) : Theme.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                        Text(detail(c, key: key, revealed: revealed)).font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                        Text(calledOnPhrase(controller.timesCalledOn(c.enrollmentId)))
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.accentSoft))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.accentLine))
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    Button("Another") { controller.callOnAnother() }.buttonStyle(SecondaryButtonStyle())
                    Button(controller.callOnOnProjector ? "Hide from projector" : "Show name on projector") { controller.callOnOnProjector.toggle() }
                        .buttonStyle(SecondaryButtonStyle())
                    Spacer()
                    Button("Done") { controller.clearCallOn() }.buttonStyle(.plain).foregroundStyle(Theme.accentText)
                }
            } else {
                if let nobody = controller.callOnNobody {
                    Text(nobody).font(.system(size: 14)).foregroundStyle(Theme.textMuted)
                }
                HStack(spacing: 10) {
                    Button(controller.callOnNobody == nil ? "Suggest a name" : "Try again") { controller.callOnSomeone() }
                        .buttonStyle(SecondaryButtonStyle())
                    Text("Random, but fair: someone called on less often this year is more likely to come up. Only you see it.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
    }

    private func detail(_ c: SessionController.CallOn, key: Int?, revealed: Bool) -> String {
        var parts = [c.intent.shortTitle]
        if let e = controller.roster.first(where: { $0.id == c.enrollmentId }) { parts.append("card \(e.card)") }
        if revealed, let key { parts.append(c.answer == key ? "right ✓" : "wrong ✗") }
        if controller.callOnOnProjector { parts.append("name on the projector") }
        return parts.joined(separator: " · ")
    }
}
