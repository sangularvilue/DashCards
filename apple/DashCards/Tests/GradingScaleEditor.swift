import SwiftUI
import DashCardsCore

/// Edit a course's grading scale: start from a preset (A–F with + and −, A–F, A–E, 7 to 1,
/// pass / fail) and change any name or cutoff, add or remove grades.
struct GradingScaleEditor: View {
    let courseName: String
    let save: (GradingScale) -> Void
    let cancel: () -> Void

    @State private var scale: GradingScale

    init(courseName: String, scale: GradingScale, save: @escaping (GradingScale) -> Void, cancel: @escaping () -> Void) {
        self.courseName = courseName
        self.save = save
        self.cancel = cancel
        _scale = State(initialValue: scale)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Grading scale").font(.system(size: 17, weight: .semibold))
                    Text("For every test in \(courseName)").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                Spacer()
                Menu {
                    ForEach(GradingScale.presets, id: \.name) { p in
                        Button(p.name) { scale = p }
                    }
                } label: {
                    Label("Start from", systemImage: "list.bullet")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Panel(padding: 0) {
                        VStack(spacing: 0) {
                            HStack {
                                Text("Grade").frame(width: 110, alignment: .leading)
                                Text("From").frame(width: 110, alignment: .leading)
                                Text("Covers").frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            ForEach(scale.grades.indices, id: \.self) { i in
                                Divider().overlay(Theme.line)
                                row(i)
                            }
                        }
                    }
                    HStack {
                        Button { addGrade() } label: { Label("Add a grade", systemImage: "plus") }
                            .buttonStyle(SecondaryButtonStyle())
                        Spacer()
                    }
                    Text(scale.problem ?? "A grade starts at its percent and runs up to the next grade's. Cutoffs count to two decimal places, so 86.67 covers 26 out of 30.")
                        .font(.system(size: 12)).foregroundStyle(scale.problem == nil ? Theme.textFaint : Theme.wrong)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .background(Theme.canvas)
            Divider().overlay(Theme.line)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save scale") {
                    var s = scale
                    s.grades = s.grades.map { GradingScale.Grade($0.label.trimmingCharacters(in: .whitespaces), $0.minPercent) }
                    if GradingScale.presets.first(where: { $0.grades == s.grades }) == nil { s.name = "Custom" }
                    save(s)
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(scale.problem != nil)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Theme.window)
    }

    private func row(_ i: Int) -> some View {
        let last = i == scale.grades.count - 1
        return HStack(spacing: 10) {
            TextField("Grade", text: Binding(get: { scale.grades[safe: i]?.label ?? "" }, set: { if scale.grades.indices.contains(i) { scale.grades[i].label = $0 } }))
                .textFieldStyle(.roundedBorder)
                .font(Theme.display(14))
                .frame(width: 100)
            HStack(spacing: 4) {
                TextField("Cutoff", value: Binding(get: { ((scale.grades[safe: i]?.minPercent ?? 0) * 100).rounded() / 100 },
                                                   set: { if scale.grades.indices.contains(i) { scale.grades[i].minPercent = $0 } }),
                          format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .frame(width: 76)
                Text("%").foregroundStyle(Theme.textMuted)
            }
            .frame(width: 110, alignment: .leading)
            Text(i == 0 ? "and above" : "below \(formatPoints(((scale.grades[safe: i - 1]?.minPercent ?? 0) * 100).rounded() / 100))%")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
            if last { Text("lowest").font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
            Button { scale.grades.remove(at: i) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textMuted)
                .disabled(scale.grades.count <= 2)
                .help("Remove this grade")
                .accessibilityLabel("Remove \(scale.grades[safe: i]?.label ?? "grade")")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14).padding(.vertical, 7)
    }

    /// A new grade halfway between the last two cutoffs (or below the last).
    private func addGrade() {
        let g = scale.grades
        guard let last = g.last else { scale.grades = GradingScale.plain.grades; return }
        if g.count >= 2 {
            let mid = ((g[g.count - 2].minPercent + last.minPercent) / 2 * 100).rounded() / 100
            if last.minPercent <= 0 {
                // Keep the floor at the bottom: insert above it.
                scale.grades.insert(GradingScale.Grade("New", max(mid, 1)), at: g.count - 1)
                return
            }
        }
        scale.grades.append(GradingScale.Grade("New", max(0, last.minPercent - 10)))
    }
}
