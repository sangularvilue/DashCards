import UniformTypeIdentifiers
import SwiftUI
import DashCardsCore

struct HistoryView: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage("history.classId") private var classId = ""

    var body: some View {
        if Device.isPhone { phoneBody } else { listBody }
    }

    // MARK: iPhone

    /// The phone: the class's share right with its trend, then students, questions, topics and sessions as cards.
    private var phoneBody: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        return NavigationStack {
            PhonePage(spacing: 16) {
                PhonePageHeader(title: "History") {
                    if let cls, let url = csvURL(cls) {
                        ExportButton("CSV", systemImage: "tablecells", type: .commaSeparatedText,
                                     fileName: url.deletingPathExtension().lastPathComponent) { url }
                            .fixedSize()
                            .accessibilityLabel("Export CSV")
                    }
                }
                if let cls {
                    let st = Stats.forClass(cls.id, in: lib)
                    classPicker(cls, lib)
                    if st.sessions.isEmpty {
                        Panel(padding: 20) {
                            Text("No sessions with this class yet.").font(.subheadline).foregroundStyle(Theme.textMuted)
                        }
                    } else {
                        summary(st)
                        let flagged = st.questions.filter { $0.flag != nil }
                        if !flagged.isEmpty {
                            card("Questions to check") {
                                ForEach(Array(flagged.enumerated()), id: \.element.id) { i, q in
                                    if i > 0 { RowDivider() }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(rich: q.question.text, weight: .semibold).font(.subheadline).foregroundStyle(Theme.text)
                                        Label(q.flag!, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.wrong)
                                    }
                                    .padding(.vertical, 10)
                                }
                            }
                        }
                        let trends = Trends.perSession(st.sessions)
                        card("Students") {
                            ForEach(Array(st.students.enumerated()), id: \.element.id) { i, s in
                                if i > 0 { RowDivider(inset: 44) }
                                HStack(spacing: 12) {
                                    CardChip(number: s.enrollment.card).frame(width: 32, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.enrollment.name).font(.body.weight(.medium)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text("answered \(s.answered) of \(s.asked)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
                                    }
                                    Spacer(minLength: 4)
                                    if let t = trends[s.id], t.count > 1 { Sparkline(values: t, width: 44, height: 18) }
                                    ScoreChip(fraction: s.keyed > 0 ? Double(s.correct) / Double(s.keyed) : nil)
                                }
                                .frame(minHeight: Theme.touch + 6)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        card("Questions") {
                            ForEach(Array(st.questions.enumerated()), id: \.element.id) { i, q in
                                if i > 0 { RowDivider() }
                                questionRow(q)
                            }
                        }
                        if !st.topics.isEmpty {
                            card("Topics") {
                                ForEach(Array(st.topics.enumerated()), id: \.element.id) { i, t in
                                    if i > 0 { RowDivider() }
                                    HStack {
                                        Text(t.tag).font(.body).foregroundStyle(Theme.text)
                                        Spacer()
                                        Text("\(t.n) answers").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
                                        ScoreChip(fraction: t.n > 0 ? Double(t.correct) / Double(t.n) : nil)
                                    }
                                    .frame(minHeight: Theme.touch)
                                }
                            }
                        }
                        card("Sessions", note: "Touch and hold a session to delete it.") {
                            ForEach(Array(st.sessions.reversed().enumerated()), id: \.element.id) { i, s in
                                if i > 0 { RowDivider() }
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.setName).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                                        Text("\(s.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(s.asked.count) question\(s.asked.count == 1 ? "" : "s")")
                                            .font(.footnote).foregroundStyle(Theme.textFaint)
                                    }
                                    Spacer(minLength: 4)
                                    ScoreChip(fraction: Trends.share(of: s))
                                }
                                .frame(minHeight: Theme.touch + 6)
                                .contentShape(Rectangle())
                                .contextMenu {
                                    Button("Delete session", systemImage: "trash", role: .destructive) { store.update { $0.deleteSession(s.id) } }
                                }
                                .accessibilityAction(named: "Delete session") { store.update { $0.deleteSession(s.id) } }
                            }
                        }
                    }
                } else {
                    Panel(padding: 20) {
                        Text("No classes yet.").font(.subheadline).foregroundStyle(Theme.textMuted)
                    }
                }
            }
            .phoneRootPage()
            .navigationTitle("History")
        }
    }

    private func classPicker(_ cls: ClassGroup, _ lib: Library) -> some View {
        Menu {
            Picker("Class", selection: Binding(get: { cls.id.uuidString }, set: { classId = $0 })) {
                ForEach(lib.classes) { c in Text(lib.displayName(c)).tag(c.id.uuidString) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(lib.displayName(cls)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.touch)
            .background(Capsule().fill(Theme.window))
            .overlay(Capsule().strokeBorder(Theme.lineStrong))
            .contentShape(Capsule())
        }
        .plainMenu()
        .accessibilityLabel("Class: \(lib.displayName(cls))")
    }

    /// The class's share right over every graded answer, and per session as a line.
    private func summary(_ st: ClassStats) -> some View {
        let keyed = st.students.reduce(0) { $0 + $1.keyed }, right = st.students.reduce(0) { $0 + $1.correct }
        let shares = st.sessions.compactMap(Trends.share)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionLabel("Right overall").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(st.sessions.count) session\(st.sessions.count == 1 ? "" : "s")").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
            }
            HStack(alignment: .bottom) {
                (Text(keyed > 0 ? "\(Int((100 * Double(right) / Double(keyed)).rounded()))" : "–").foregroundStyle(Theme.text)
                 + Text("%").foregroundStyle(Theme.textFaint))
                    .font(Theme.displayScaled(64, relativeTo: .largeTitle)).tracking(-2).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 8)
                if shares.count > 1 {
                    SessionTrendLine(values: shares).frame(width: 150, height: 56).padding(.bottom, 12)
                }
            }
            Text("\(right) of \(keyed) graded answers").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
        .accessibilityElement(children: .combine)
    }

    private func questionRow(_ q: QuestionStats) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(rich: q.question.text, weight: .medium).font(.subheadline).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text("asked \(q.timesAsked)× · \(q.n) answers")
                    if let tw = q.topWrong {
                        HStack(spacing: 4) {
                            Text("most common wrong")
                            LetterTile(letter: q.question.letter(tw.answer), size: 18)
                        }
                    }
                }
                .font(.footnote.monospacedDigit()).foregroundStyle(Theme.textFaint)
                if !q.enoughData && q.question.correct != nil {
                    Text("not enough answers yet").font(.caption).foregroundStyle(Theme.textFaint)
                }
            }
            Spacer(minLength: 4)
            if q.question.correct != nil {
                ScoreChip(fraction: q.n > 0 ? Double(q.correct) / Double(q.n) : nil)
            }
        }
        .padding(.vertical, 10)
    }

    private func card<C: View>(_ title: String, note: String? = nil, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title).padding(.horizontal, 4)
            Panel(padding: 0) {
                VStack(alignment: .leading, spacing: 0) { rows() }.padding(.horizontal, 14)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(Theme.textFaint).padding(.horizontal, 4) }
        }
    }

    // MARK: Mac and iPad

    @ViewBuilder private var listBody: some View {
        let lib = store.library
        let cls = lib.classGroup(UUID(uuidString: classId) ?? UUID()) ?? lib.classes.first
        NavigationStack {
            List {
                if let cls {
                    let st = Stats.forClass(cls.id, in: lib)
                    Section {
                        Picker("Class", selection: Binding(get: { cls.id.uuidString }, set: { classId = $0 })) {
                            ForEach(lib.classes) { c in Text(lib.displayName(c)).tag(c.id.uuidString) }
                        }
                    }
                    if st.sessions.isEmpty {
                        Text("No sessions with this class yet.").foregroundStyle(.secondary)
                    }
                    let flagged = st.questions.filter { $0.flag != nil }
                    if !flagged.isEmpty {
                        Section("Questions to check") {
                            ForEach(flagged) { q in
                                VStack(alignment: .leading) { Text(rich: q.question.text, weight: .bold); Text(q.flag!).font(.callout).foregroundStyle(.orange) }
                            }
                        }
                    }
                    if !st.sessions.isEmpty {
                        Section("Students") {
                            ForEach(st.students) { s in
                                HStack {
                                    Text("#\(s.enrollment.card)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                                    Text(s.enrollment.name)
                                    Spacer()
                                    VStack(alignment: .trailing) {
                                        Text("answered \(s.answered) of \(s.asked)")
                                        Text(s.keyed > 0 ? "\(Int((100 * Double(s.correct) / Double(s.keyed)).rounded()))% correct" : "–")
                                            .foregroundStyle(.secondary)
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                        Section("Questions") {
                            ForEach(st.questions) { q in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(rich: q.question.text)
                                        Spacer(minLength: 0)
                                        if let img = q.question.image { QuestionImageThumb(image: img, side: 28) }
                                    }
                                    HStack(spacing: 12) {
                                        Text("asked \(q.timesAsked)×")
                                        Text("\(q.n) answers")
                                        if q.question.correct != nil, q.n > 0 { Text("\(Int((100 * Double(q.correct) / Double(q.n)).rounded()))% correct") }
                                        if let tw = q.topWrong { Text("most common wrong: \(q.question.letter(tw.answer))") }
                                        if !q.enoughData && q.question.correct != nil { Text("not enough answers yet").foregroundStyle(.tertiary) }
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !st.topics.isEmpty {
                            Section("Topics") {
                                ForEach(st.topics) { t in
                                    LabeledContent(t.tag, value: t.n > 0 ? "\(Int((100 * Double(t.correct) / Double(t.n)).rounded()))% of \(t.n)" : "–")
                                }
                            }
                        }
                        Section("Sessions") {
                            ForEach(st.sessions.reversed()) { s in
                                LabeledContent("\(s.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(s.setName)", value: "\(s.asked.count) questions")
                            }
                            .onDelete { idx in
                                let list = Array(st.sessions.reversed())
                                store.update { l in idx.forEach { l.deleteSession(list[$0].id) } }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No classes yet", systemImage: "chart.bar")
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let cls, let url = csvURL(cls) {
                        ExportButton("Export CSV", systemImage: "tablecells", type: .commaSeparatedText,
                                     fileName: url.deletingPathExtension().lastPathComponent) { url }
                    }
                }
            }
        }
    }

    private func csvURL(_ cls: ClassGroup) -> URL? {
        let lib = store.library
        guard lib.sessions.contains(where: { $0.classId == cls.id }) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(lib.displayName(cls)) answers.csv")
        try? Stats.csv(cls.id, in: lib).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// The class's share right per session, a teal line over a soft fill.
private struct SessionTrendLine: View {
    let values: [Double]
    var body: some View {
        Canvas { ctx, size in
            let pts = values.enumerated().map { i, v in
                CGPoint(x: 4 + (size.width - 8) * CGFloat(i) / CGFloat(max(1, values.count - 1)), y: 4 + (size.height - 8) * (1 - CGFloat(min(1, max(0, v)))))
            }
            var area = Path()
            area.move(to: CGPoint(x: pts[0].x, y: size.height))
            pts.forEach { area.addLine(to: $0) }
            area.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .color(Theme.accentSoft))
            var line = Path(); line.addLines(pts)
            ctx.stroke(line, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            for p in pts { ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(Theme.accent)) }
        }
        .accessibilityHidden(true)
    }
}
