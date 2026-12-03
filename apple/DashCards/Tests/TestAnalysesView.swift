import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// The Analyses tab: which questions were hardest and easiest, which told stronger students
/// from weaker ones, how reliable the test was, how each topic went, how the classes compare,
/// and whether the students fall into groups that stumbled on different things. Fully graded
/// students in scope only (the whole course, up to 150 or so, or one class).
///
/// The analysis is worked out once per change to the test or its submissions, not on every redraw.
struct TestAnalysesView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    @State private var memo = Memo()

    /// The last analysis and what it was made from.
    final class Memo {
        var key: Int?
        var analysis: TestAnalysis?
        func get(_ key: Int, _ make: () -> TestAnalysis) -> TestAnalysis {
            if self.key == key, let analysis { return analysis }
            let a = make()
            self.key = key
            analysis = a
            return a
        }
    }

    var body: some View {
        let lib = store.library
        // A steady order (class by class, by card) whether or not names show, so the groups don't move when they do.
        let rank = Dictionary(ctx.classes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = ctx.students.sorted { (rank[$0.classId] ?? 0, $0.card) < (rank[$1.classId] ?? 0, $1.card) }
        let scanned = ordered.compactMap { ctx.submission($0.id, in: lib) }
        let classOrder = ctx.classes.map(\.id)
        let analysis = memo.get(Self.key(ctx.test, scanned, classOrder)) { TestAnalysis(test: ctx.test, submissions: scanned, classOrder: classOrder) }
        let names = Dictionary(ctx.students.map { ($0.id, ctx.label($0) + (ctx.classLabel($0).map { " · \($0)" } ?? "")) }, uniquingKeysWith: { a, _ in a })
        AnalysesContent(test: ctx.test,
                        analysis: analysis,
                        names: names,
                        anonymous: ctx.anonymous,
                        notScanned: ctx.students.count - scanned.count,
                        fileBase: "\(ctx.test.displayName) - \(fileScope(lib))",
                        classNames: Dictionary(ctx.classes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
    }

    /// What the analysis depends on, hashed (the test, the submissions, the classes' order).
    private static func key(_ test: PaperTest, _ subs: [TestSubmission], _ classes: [UUID]) -> Int {
        var h = Hasher()
        h.combine(test)
        h.combine(subs)
        h.combine(classes)
        return h.finalize()
    }

    private func fileScope(_ lib: Library) -> String {
        if ctx.classes.count == 1, let c = ctx.classes.first { return lib.displayName(c) }
        return lib.course(ctx.test.courseId)?.name ?? "All classes"
    }
}

/// The tab's content from plain values, so it can be drawn anywhere.
struct AnalysesContent: View {
    let test: PaperTest
    let analysis: TestAnalysis
    /// Student label by enrollment ("Student 7" while names are hidden).
    let names: [UUID: String]
    let anonymous: Bool
    let notScanned: Int
    let fileBase: String
    /// The classes' names, when the analysis covers several.
    let classNames: [UUID: String]

    @State private var detail: Int?
    @State private var sort = SortKey.number
    @State private var ascending = true
    @State private var view: ScatterView.Projection
    @State private var chosenK: Int?
    @State private var width: CGFloat = 900
    /// Colour the scatter by class instead of by group (names showing only).
    @State private var colourByClass = false

    init(test: PaperTest, analysis: TestAnalysis, names: [UUID: String], anonymous: Bool, notScanned: Int, fileBase: String,
         classNames: [UUID: String] = [:], view: ScatterView.Projection = .axes12, chosenK: Int? = nil, colourByClass: Bool = false) {
        self.test = test
        self.analysis = analysis
        self.names = names
        self.anonymous = anonymous
        self.notScanned = notScanned
        self.fileBase = fileBase
        self.classNames = classNames
        _view = State(initialValue: view)
        _chosenK = State(initialValue: chosenK)
        _colourByClass = State(initialValue: colourByClass)
    }

    private func className(_ id: UUID) -> String { classNames[id] ?? "Class" }

    enum SortKey { case number, kind, right, discrimination, upperLower, flags }

    private var a: TestAnalysis { analysis }
    private var narrow: Bool { width < 620 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                summary
                if a.students.count >= 5 {
                    highlights
                    if a.classes.count > 1 { byClass }
                    table
                    if !a.topics.isEmpty { topics }
                    groups
                }
            }
            .padding(narrow ? 16 : 20)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .sheet(item: Binding(get: { detail.map { DetailID(index: $0) } }, set: { detail = $0?.index })) { d in
            ItemAnalysisDetail(test: test, analysis: a, index: d.index, classNames: classNames) { detail = nil }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 600, minHeight: 460, idealHeight: 620)
            #endif
        }
    }

    private struct DetailID: Identifiable { let index: Int; var id: Int { index } }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Analyses")
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            headline
                            Spacer(minLength: 8)
                            exportButton
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            headline
                            exportButton
                        }
                    }
                    Text(gloss).font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    Text(includedNote).font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var headline: some View {
        (Text("\(a.students.count) student\(a.students.count == 1 ? "" : "s")")
            + Text(" · ").foregroundStyle(Theme.textFaint)
            + Text(a.alpha.map { "reliability α \(String(format: "%.2f", $0)) (\(TestAnalysis.alphaWord($0)))" } ?? "reliability –"))
            .font(.system(size: 17, weight: .semibold)).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private var exportButton: some View {
        ExportButton("Question statistics (CSV)", systemImage: "tablecells", type: .commaSeparatedText, fileName: "\(fileBase) - question statistics") {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(ExportButton.safeName(fileBase)) - question statistics.csv")
            try a.csv(test: test).write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        .disabled(a.students.isEmpty)
    }

    private var gloss: String {
        guard a.students.count >= 5 else {
            return "Analyses need at least 5 fully graded tests. Finish grading a few more and they'll appear here."
        }
        let what = "Reliability (Cronbach's α) says how consistently the questions rank students the same way: 0.8 or more is good for a classroom test, below 0.6 a score owes a lot to luck."
        guard let alpha = a.alpha else { return what }
        return alpha < 0.6 ? what + " Short tests and questions that don't tell students apart pull it down." : what
    }

    private var includedNote: String {
        var parts = ["Fully graded tests only"]
        if a.leftOut > 0 { parts.append("\(a.leftOut) not fully graded, left out") }
        if notScanned > 0 { parts.append("\(notScanned) not scanned") }
        let g = a.groupSize
        let who = a.classes.count > 1 ? "everyone in the \(a.classes.count) classes" : "the class"
        return parts.joined(separator: " · ") + ". The top and bottom groups are the \(g) highest and \(g) lowest scores (each 27% of \(who))."
    }

    // MARK: Hardest, easiest, most and least discriminating

    private var highlights: some View {
        let s = a.items
        let hardest = Array(s.sorted { $0.difficulty != $1.difficulty ? $0.difficulty < $1.difficulty : $0.index < $1.index }.prefix(3))
        let easiest = Array(s.sorted { $0.difficulty != $1.difficulty ? $0.difficulty > $1.difficulty : $0.index < $1.index }.prefix(3))
        let withR = s.filter { $0.discrimination != nil }
        let most = Array(withR.sorted { $0.discrimination! != $1.discrimination! ? $0.discrimination! > $1.discrimination! : $0.index < $1.index }.prefix(3))
        let least = Array(withR.sorted { $0.discrimination! != $1.discrimination! ? $0.discrimination! < $1.discrimination! : $0.index < $1.index }.prefix(3))
        let flat = s.filter { $0.discrimination == nil }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 280 : 400), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
            highlightCard("Hardest questions", "Lowest share of the points", hardest, bar: .right)
            highlightCard("Easiest questions", "Highest share of the points", easiest, bar: .right)
            highlightCard("Most discriminating", "Stronger students got these right, weaker ones didn't", most, bar: .discrimination)
            highlightCard("Least discriminating", least.contains { ($0.discrimination ?? 0) < -0.05 }
                          ? "Below 0: strong students did worse. Check the key or the wording"
                          : "These barely tell stronger from weaker students", least, bar: .discrimination,
                          footer: flat.isEmpty ? nil : "\(numberList(flat.map(\.index))): \(flatReason(flat)), so they can't tell anyone apart.")
        }
    }

    enum BarKind { case right, discrimination }

    private func highlightCard(_ title: String, _ subtitle: String, _ rows: [TestAnalysis.ItemStats], bar: BarKind, footer: String? = nil) -> some View {
        Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
                if rows.isEmpty {
                    Text("None to show").font(.system(size: 12)).foregroundStyle(Theme.textFaint).padding(.horizontal, 14).padding(.bottom, 12)
                }
                ForEach(rows) { s in
                    Divider().overlay(Theme.line)
                    Button { detail = s.index } label: { highlightRow(s, bar: bar).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .help("Show question \(s.index + 1)'s answers")
                }
                if let footer {
                    Divider().overlay(Theme.line)
                    Text(footer).font(.system(size: 11)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                }
            }
        }
    }

    private func highlightRow(_ s: TestAnalysis.ItemStats, bar: BarKind) -> some View {
        let item = test.items[s.index]
        return HStack(spacing: 10) {
            QuestionChip(number: s.index + 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(rich: promptLine(item)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Text(rowCaption(s, item)).font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(RichText.plain(item.prompt))
            VStack(alignment: .trailing, spacing: 3) {
                Text(bar == .right ? percentText(s.difficulty * 100, decimals: 0) : rText(s.discrimination))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(bar == .discrimination && (s.discrimination ?? 0) < -0.05 ? Theme.wrong : Theme.text)
                MiniBar(value: bar == .right ? s.difficulty : (s.discrimination ?? 0), signed: bar == .discrimination)
            }
            .fixedSize()
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func rowCaption(_ s: TestAnalysis.ItemStats, _ item: TestItem) -> String {
        var parts = [kindShort(item.kind)]
        parts.append("\(percentText(s.difficulty * 100, decimals: 0)) right")
        parts.append("r \(rText(s.discrimination))")
        if let t = item.topics.first { parts.append(t) }
        return parts.joined(separator: " · ")
    }

    private func flatReason(_ items: [TestAnalysis.ItemStats]) -> String {
        if items.allSatisfy({ $0.flags.contains(.everyoneRight) }) { return items.count == 1 ? "everyone got it right" : "everyone got them right" }
        if items.allSatisfy({ $0.flags.contains(.everyoneWrong) }) { return items.count == 1 ? "nobody got it right" : "nobody got them right" }
        return "everyone scored the same"
    }

    // MARK: By class

    private var byClass: some View {
        let gaps = a.classGaps.filter { $0.range >= 0.1 }.prefix(5)
        let top = a.classes.map(\.meanPercent).max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("By class")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 280 : 400), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                Panel(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mean by class").font(.system(size: 13, weight: .semibold))
                            Text("Fully graded tests in each class").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
                        ForEach(a.classes) { c in
                            Divider().overlay(Theme.line)
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(className(c.classId)).font(.system(size: 13)).lineLimit(1)
                                    Text("\(c.members.count) student\(c.members.count == 1 ? "" : "s") · SD ±\(percentText(c.sd, decimals: 0))")
                                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit().lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                MiniBar(value: c.meanPercent / 100, width: narrow ? 60 : 110, height: 6)
                                Text(percentText(c.meanPercent, decimals: 0))
                                    .font(.system(size: 13, weight: c.meanPercent == top ? .semibold : .regular)).monospacedDigit()
                                    .frame(width: 42, alignment: .trailing)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8)
                        }
                    }
                }
                Panel(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Where the classes differ most").font(.system(size: 13, weight: .semibold))
                            Text("% right in the lowest and highest class").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        }
                        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
                        if gaps.isEmpty {
                            Divider().overlay(Theme.line)
                            Text(a.classGaps.isEmpty ? "Needs at least two classes with 3 fully graded tests each." : "The classes did much the same on every question (within 10 points).")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        ForEach(Array(gaps), id: \.item) { g in
                            Divider().overlay(Theme.line)
                            Button { detail = g.item } label: { gapRow(g).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                                .help("Show question \(g.item + 1)'s answers, class by class")
                        }
                    }
                }
            }
            Text("Classes are taught at different times of day and sometimes differently: a question one class found much harder is worth a look at how it was taught, not just at the question.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func gapRow(_ g: TestAnalysis.ClassGap) -> some View {
        let item = test.items[g.item]
        return HStack(spacing: 10) {
            QuestionChip(number: g.item + 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(rich: promptLine(item)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Text("\(className(g.lowest)) \(percentText(g.lowestMean * 100, decimals: 0)) · \(className(g.highest)) \(percentText(g.highestMean * 100, decimals: 0))")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(Int((g.range * 100).rounded())) pts").font(.system(size: 13, weight: .semibold)).monospacedDigit().fixedSize()
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: Every question

    private var sortedItems: [TestAnalysis.ItemStats] {
        let key: (TestAnalysis.ItemStats) -> Double = switch sort {
        case .number: { Double($0.index) }
        case .kind: { Double(TestItemKind.allCases.firstIndex(of: test.items[$0.index].kind) ?? 0) }
        case .right: { $0.difficulty }
        case .discrimination: { $0.discrimination ?? -2 }
        case .upperLower: { $0.upperLower ?? -2 }
        case .flags: { Double($0.flags.filter(\.isWarning).count * 10 + $0.flags.count) }
        }
        return a.items.sorted { x, y in
            let kx = key(x), ky = key(y)
            if kx != ky { return ascending ? kx < ky : kx > ky }
            return x.index < y.index
        }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Every question")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    tableRow(header: true, cells: [
                        header("#", .number), header("Question", nil), narrow ? nil : header("Kind", .kind), header("% right", .right),
                        header(narrow ? "r" : "Discrim.", .discrimination), narrow ? nil : header("Top − bottom", .upperLower), header("Flags", .flags),
                    ])
                    ForEach(sortedItems) { s in
                        Divider().overlay(Theme.line)
                        Button { detail = s.index } label: { itemRow(s).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                }
            }
            Text("Click a question for its answers. “% right” is the average share of the points (for written questions, partial credit counts). Discrimination is the correlation between a question and the rest of the test: 0.3 or more is good, under 0.2 weak, below 0 a warning. Top − bottom is the top group's % right minus the bottom group's.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ title: String, _ key: SortKey?) -> AnyView {
        guard let key else { return AnyView(Text(title)) }
        return AnyView(Button {
            if sort == key { ascending.toggle() } else { sort = key; ascending = key == .number || key == .kind || key == .right }
        } label: {
            HStack(spacing: 3) {
                Text(title).lineLimit(1)
                if sort == key { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(sort == key ? Theme.text : Theme.textFaint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title.lowercased())"))
    }

    private func itemRow(_ s: TestAnalysis.ItemStats) -> some View {
        let item = test.items[s.index]
        let warn = s.flags.filter(\.isWarning)
        return tableRow(header: false, cells: [
            AnyView(Text("\(s.index + 1)").fontWeight(.semibold)),
            AnyView(Text(rich: promptLine(item)).lineLimit(1).help(RichText.plain(item.prompt))),
            narrow ? nil : AnyView(Text(kindShort(item.kind)).foregroundStyle(Theme.textMuted)),
            AnyView(HStack(spacing: 6) {
                Text(percentText(s.difficulty * 100, decimals: 0)).frame(width: 40, alignment: narrow ? .leading : .trailing)
                if !narrow { MiniBar(value: s.difficulty) }
            }),
            AnyView(Text(rText(s.discrimination)).foregroundStyle((s.discrimination ?? 0) < -0.05 ? Theme.wrong : Theme.text)),
            narrow ? nil : AnyView(Text(s.upperLower.map { signed($0) } ?? "–")),
            AnyView(Text(flagShort(s)).foregroundStyle(warn.isEmpty ? Theme.textMuted : Theme.wrong).lineLimit(1)
                .help(s.flags.map(\.text).joined(separator: "\n"))),
        ])
    }

    private func tableRow(header: Bool, cells: [AnyView?]) -> some View {
        let widths: [CGFloat?] = narrow ? [24, nil, 46, 42, 84] : [26, nil, 52, 104, 62, 92, 150]
        let shown = cells.compactMap { $0 }
        return HStack(spacing: 8) {
            ForEach(shown.indices, id: \.self) { i in
                shown[i]
                    .font(header ? .system(size: 11, weight: .medium) : .system(size: 13))
                    .foregroundStyle(header ? Theme.textFaint : Theme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: widths[i] == nil ? .infinity : widths[i], alignment: .leading)
                    .frame(width: widths[i], alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, header ? 8 : 7)
    }

    private func flagShort(_ s: TestAnalysis.ItemStats) -> String {
        // Warnings first; a narrow table has room for one, shortened.
        let flags = s.flags.filter(\.isWarning) + s.flags.filter { !$0.isWarning }
        let parts = flags.map { f -> String in
            let item = test.items[s.index]
            switch f {
            case .everyoneRight: return "All right"
            case .everyoneWrong: return "None right"
            case .negativeDiscrimination: return narrow ? "⚠ Below 0" : "⚠ Negative"
            case .weakDiscrimination: return "Weak"
            case .distractorDrawsTopGroup(let o): return narrow ? "⚠ \(optionLetter(item, o)): top" : "⚠ \(optionLetter(item, o)) draws top"
            case .distractorBeatsKey(let o): return narrow ? "⚠ \(optionLetter(item, o)) > key" : "⚠ \(optionLetter(item, o)) beats key"
            }
        }
        if narrow { return parts.first.map { $0 + (parts.count > 1 ? " +" : "") } ?? "" }
        return parts.joined(separator: ", ")
    }

    // MARK: Topics

    private var topics: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Topics")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(a.topics.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider().overlay(Theme.line) }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text("\(t.items.count) question\(t.items.count == 1 ? "" : "s") · \(numberList(t.items))")
                                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            MiniBar(value: t.mean, width: narrow ? 70 : 160, height: 6)
                            Text(percentText(t.mean * 100, decimals: 0)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                .frame(width: 42, alignment: .trailing)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: Groups

    private var clustering: TestAnalysis.Clustering? {
        let k = chosenK ?? a.bestK
        return a.clusterings.first { $0.k == k }
    }

    @ViewBuilder private var groups: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Groups")
            if let pca = a.pca, let c = clustering {
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(byClassColours
                             ? "Students placed by how their answers vary, so students with similar right and wrong answers sit together. Colours are classes."
                             : "Students placed by how their answers vary, so students with similar right and wrong answers sit together. Colours are groups found in that picture.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                        FlowLayout(spacing: 10) {
                            Picker("View", selection: $view) {
                                Text("Axes 1 · 2").tag(ScatterView.Projection.axes12)
                                if pca.explained.count >= 3 {
                                    Text("Axes 2 · 3").tag(ScatterView.Projection.axes23)
                                    Text("3D").tag(ScatterView.Projection.threeD)
                                }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                            HStack(spacing: 6) {
                                Text("Groups").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                                Picker("Groups", selection: Binding(get: { chosenK ?? a.bestK ?? 2 }, set: { chosenK = $0 })) {
                                    ForEach(a.clusterings, id: \.k) { cl in Text("\(cl.k)").tag(cl.k) }
                                }
                                .pickerStyle(.segmented).labelsHidden().fixedSize()
                                .help("How many groups to look for. \(a.bestK.map { "\($0) fits best." } ?? "")")
                            }
                            if a.classes.count > 1 {
                                HStack(spacing: 6) {
                                    Text("Colour").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                                    Picker("Colour", selection: Binding(get: { byClassColours }, set: { colourByClass = $0 })) {
                                        Text("Groups").tag(false)
                                        Text("Classes").tag(true)
                                    }
                                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                                    .disabled(anonymous)
                                    .help(anonymous ? "Show names to colour students by class: a class can give a student away." : "Colour each student by their group, or by their class")
                                }
                            }
                        }
                        if view != .threeD { axisCaption(view == .axes12 ? 1 : 2, pca, up: true) }
                        ScatterView(points: scatterPoints(pca, c), projection: view, axisNames: axisNames(pca), byClass: byClassColours)
                            .frame(height: narrow ? 260 : 340)
                        if byClassColours {
                            ClassLegend(names: a.classes.enumerated().map { "\($0.offset + 1) · \(className($0.element.classId))" })
                        }
                        if view == .threeD {
                            ForEach(0..<min(3, pca.explained.count), id: \.self) { axisCaption($0, pca, up: false) }
                            Text("Drag to turn it.").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        } else {
                            axisCaption(view == .axes12 ? 0 : 1, pca, up: false, horizontal: true)
                        }
                        Text(fitNote(c)).font(.system(size: 12)).foregroundStyle(c.silhouette < 0.25 ? Theme.wrong : Theme.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 260 : 300), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(c.groups) { groupCard($0) }
                }
                Text("With \(a.students.count) students these are hints, not diagnoses: a group is worth a closer look, a re-teach or a conversation, not a label. Groups come from the first two axes, and the picture changes as more tests are graded.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            } else {
                Panel {
                    Text("Groups need at least 6 fully graded tests and two questions that students answered differently.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
            }
        }
    }

    private func fitNote(_ c: TestAnalysis.Clustering) -> String {
        let s = String(format: "%.2f", c.silhouette)
        let best = a.bestK == c.k ? "\(c.k) groups fit best" : "\(c.k) groups (\(a.bestK ?? 0) fit best)"
        switch c.silhouette {
        case 0.5...: return "\(best): well separated (silhouette \(s))."
        case 0.25..<0.5: return "\(best): somewhat separated (silhouette \(s)). Students near the edges could go either way."
        default: return "\(best), but they hardly separate (silhouette \(s)): this class may be one group with a spread of scores."
        }
    }

    /// Colours are classes (names showing, several classes) rather than groups.
    private var byClassColours: Bool { colourByClass && !anonymous && a.classes.count > 1 }

    private func scatterPoints(_ pca: TestAnalysis.PCA, _ c: TestAnalysis.Clustering) -> [ScatterView.Point] {
        let classIndex = Dictionary(a.classes.enumerated().map { ($1.classId, $0) }, uniquingKeysWith: { x, _ in x })
        return a.students.indices.map { i in
            let sc = pca.scores[i]
            let s = a.students[i]
            let group = byClassColours ? s.classId.flatMap { classIndex[$0] } ?? 0 : c.assignment[i]
            return ScatterView.Point(id: i, label: "\(names[s.id] ?? "Student") · \(percentText(s.percent, decimals: 0))",
                                     x: sc[0], y: sc.count > 1 ? sc[1] : 0, z: sc.count > 2 ? sc[2] : 0, group: group)
        }
    }

    private func axisNames(_ pca: TestAnalysis.PCA) -> [String] {
        (0..<3).map { "Axis \($0 + 1)" }
    }

    /// "Axis 2 · 12% of the variation — higher: did better on Q3, Q5 (Division) · lower: Q8".
    private func axisCaption(_ c: Int, _ pca: TestAnalysis.PCA, up: Bool, horizontal: Bool = false) -> some View {
        let share = percentText((pca.explained[safe: c] ?? 0) * 100, decimals: 0)
        let meaning: String
        if c == 0 && pca.firstIsOverall {
            meaning = "mostly overall score" + (horizontal ? " (right = higher)" : "")
        } else {
            let top = a.topLoadings(component: c, count: 4)
            let pos = top.filter { $0.loading > 0 }.map(\.item), neg = top.filter { $0.loading < 0 }.map(\.item)
            var parts = [String]()
            let hi = horizontal ? "right" : (up ? "higher" : "higher")
            let lo = horizontal ? "left" : "lower"
            if !pos.isEmpty { parts.append("\(hi): did better on \(itemRefs(pos))") }
            if !neg.isEmpty { parts.append("\(lo): did better on \(itemRefs(neg))") }
            meaning = parts.isEmpty ? "no question stands out" : parts.joined(separator: " · ")
        }
        let arrow = horizontal ? "→ " : (up ? "↑ " : "")
        return (Text(arrow + "Axis \(c + 1) · \(share) of the variation").font(.system(size: 12, weight: .semibold))
                + Text(" — " + meaning).font(.system(size: 12)).foregroundStyle(Theme.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: horizontal ? .trailing : .leading)
            .multilineTextAlignment(horizontal ? .trailing : .leading)
    }

    /// "Q3, Q5 (Division)": numbers, with their topic when they share one.
    private func itemRefs(_ idx: [Int]) -> String {
        let list = idx.map { "Q\($0 + 1)" }.joined(separator: ", ")
        let topics = Set(idx.compactMap { test.items[$0].topics.first })
        if topics.count == 1, idx.allSatisfy({ !test.items[$0].topics.isEmpty }) { return "\(list) (\(topics.first!))" }
        return list
    }

    private func groupCard(_ g: TestAnalysis.Group) -> some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    GroupDot(index: g.index, size: 20)
                    Text("Group \(g.letter)").font(.system(size: 14, weight: .semibold))
                    Text("\(g.members.count) student\(g.members.count == 1 ? "" : "s") · mean \(percentText(g.meanPercent, decimals: 0))")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit().lineLimit(1)
                }
                diffLine("Missed more than others", g.weaker)
                diffLine("Did better than others", g.stronger)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Students").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
                    Text(memberList(g)).font(.system(size: 12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func diffLine(_ title: String, _ diffs: [TestAnalysis.ItemDiff]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
            if diffs.isEmpty {
                Text("Nothing stands out").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(diffs.prefix(5), id: \.item) { d in
                        Button { detail = d.item } label: { DiffChip(text: itemShort(d.item), group: d.group, rest: d.rest) }
                            .buttonStyle(.plain)
                            .help("\(test.items[d.item].prompt)\nThis group \(percentText(d.group * 100, decimals: 0)), everyone else \(percentText(d.rest * 100, decimals: 0))")
                    }
                }
            }
        }
    }

    private func memberList(_ g: TestAnalysis.Group) -> String {
        let list = g.members.map { a.students[$0] }.sorted { $0.percent > $1.percent }
            .map { "\(names[$0.id] ?? "Student") (\(percentText($0.percent, decimals: 0)))" }
        return list.joined(separator: ", ")
    }

    // MARK: Words

    /// "Q16 (Division)", "Q24 essay".
    private func itemShort(_ i: Int) -> String {
        let item = test.items[i]
        if let t = item.topics.first { return "Q\(i + 1) (\(t))" }
        return item.kind == .essay ? "Q\(i + 1) essay" : "Q\(i + 1)"
    }

    private func promptLine(_ item: TestItem) -> String {
        let p = item.prompt.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return p.isEmpty ? item.kind.name : p
    }

    private func numberList(_ idx: [Int]) -> String {
        let shown = idx.prefix(6).map { "Q\($0 + 1)" }.joined(separator: ", ")
        return idx.count > 6 ? shown + "…" : shown
    }
}

// MARK: - Pieces

func kindShort(_ k: TestItemKind) -> String {
    switch k {
    case .multipleChoice: "MC"
    case .trueFalse: "T/F"
    case .fillInBlank: "Blank"
    case .shortAnswer: "Short"
    case .essay: "Essay"
    }
}

/// "0.42", "−0.18", "–".
func rText(_ r: Double?) -> String {
    guard let r else { return "–" }
    let s = String(format: "%.2f", abs(r))
    return r < -0.005 ? "−" + s : s
}

/// "+0.45", "−0.20".
private func signed(_ d: Double) -> String {
    let s = String(format: "%.2f", abs(d))
    return d < -0.005 ? "−" + s : (d > 0.005 ? "+" + s : s)
}

/// A question number in a small ink tile.
struct QuestionChip: View {
    let number: Int
    var body: some View {
        Text("\(number)")
            .font(Theme.display(12)).monospacedDigit()
            .foregroundStyle(.white)
            .frame(minWidth: 26, minHeight: 22)
            .padding(.horizontal, 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.ink))
            .accessibilityLabel("Question \(number)")
    }
}

/// A tiny horizontal bar, 0…1 (or −1…1 when signed: a negative value is a short orange stub).
struct MiniBar: View {
    let value: Double
    var signed = false
    var width: CGFloat = 52
    var height: CGFloat = 5
    var body: some View {
        let v = max(-1, min(1, value))
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.line)
            if v >= 0 {
                Capsule().fill(signed ? Theme.accent : Theme.textMuted).frame(width: max(height, width * v))
            } else {
                Capsule().fill(Theme.wrong).frame(width: max(height, width * -v))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// "Q16 (Division)  20% vs 78%".
struct DiffChip: View {
    let text: String
    let group: Double
    let rest: Double
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Text("\(percentText(group * 100, decimals: 0)) vs \(percentText(rest * 100, decimals: 0))")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.textFaint).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Theme.line))
        .fixedSize()
    }
}

/// A group's colour with its letter on it, so groups never rely on colour alone.
struct GroupDot: View {
    let index: Int
    var size: CGFloat = 16
    var body: some View {
        Circle().fill(ScatterView.color(index))
            .overlay(Text(TestAnalysisLetter.of(index)).font(Theme.display(size * 0.6)).foregroundStyle(.white))
            .frame(width: size, height: size)
            .accessibilityLabel("Group \(TestAnalysisLetter.of(index))")
    }
}

enum TestAnalysisLetter {
    static func of(_ i: Int) -> String { String(UnicodeScalar(UInt8(65 + min(max(i, 0), 25)))) }
}

// MARK: - Scatter

/// Students as lettered dots on two principal axes, or three turned in space by dragging.
/// Hover (or tap) a dot for the student.
struct ScatterView: View {
    struct Point: Identifiable {
        let id: Int
        let label: String
        let x, y, z: Double
        let group: Int
    }

    enum Projection: Hashable { case axes12, axes23, threeD }

    let points: [Point]
    let projection: Projection
    let axisNames: [String]
    /// `group` is a class (coloured by ClassLegend, numbered 1, 2…) rather than a group (lettered A, B…).
    var byClass = false

    @State private var hovered: Int?
    @State private var yaw: Double = -0.6
    @State private var pitch: Double = 0.35
    @State private var dragStart: (Double, Double)?

    /// Teal, amber, violet, rose: validated as distinguishable, including for colour-blind eyes, and each dot carries its letter.
    static let palette: [Color] = [Color(hex: 0x0E7C7B), Color(hex: 0xB07A12), Color(hex: 0x6E59A5), Color(hex: 0xB8476E)]
    static func color(_ i: Int) -> Color { palette[i % palette.count] }

    private func colour(_ i: Int) -> Color { byClass ? ClassLegend.color(i) : Self.color(i) }
    private func mark(_ i: Int) -> String { byClass ? "\(i + 1)" : TestAnalysisLetter.of(i) }

    private struct Placed { let p: Point; let at: CGPoint; let depth: Double }

    private func placed(in size: CGSize) -> [Placed] {
        let pad: CGFloat = 16
        let raw: [(Double, Double, Double)] = points.map { p in
            switch projection {
            case .axes12: return (p.x, p.y, 0)
            case .axes23: return (p.y, p.z, 0)
            case .threeD:
                // Turn round the vertical axis, then tip towards the viewer.
                let x1 = p.x * cos(yaw) + p.z * sin(yaw)
                let z1 = -p.x * sin(yaw) + p.z * cos(yaw)
                let y2 = p.y * cos(pitch) - z1 * sin(pitch)
                let z2 = p.y * sin(pitch) + z1 * cos(pitch)
                return (x1, y2, z2)
            }
        }
        let reach: Double = {
            if projection == .threeD { return max(1e-9, points.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }.max() ?? 1) }
            return max(1e-9, raw.map { max(abs($0.0) * Double(size.height) / Double(size.width), abs($0.1)) }.max() ?? 1)
        }()
        let scale = (min(size.width, size.height) / 2 - pad) / reach
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let sx = projection == .threeD ? scale : (size.height / 2 - pad) / reach
        return zip(points, raw).map { p, r in
            Placed(p: p, at: CGPoint(x: centre.x + r.0 * sx, y: centre.y - r.1 * (projection == .threeD ? scale : sx)), depth: r.2)
        }
        .sorted { $0.depth < $1.depth }
    }

    var body: some View {
        GeometryReader { geo in
            let spots = placed(in: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                    if projection == .threeD {
                        axes3D(&ctx, size: size)
                    } else {
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: mid.y)); grid.addLine(to: CGPoint(x: size.width, y: mid.y))
                        grid.move(to: CGPoint(x: mid.x, y: 0)); grid.addLine(to: CGPoint(x: mid.x, y: size.height))
                        ctx.stroke(grid, with: .color(Theme.lineStrong), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    let depths = spots.map(\.depth)
                    let lo = depths.min() ?? 0, hi = depths.max() ?? 0
                    for s in spots {
                        let t = hi > lo ? (s.depth - lo) / (hi - lo) : 0.5
                        let r: CGFloat = projection == .threeD ? 6 + 4 * t : 8
                        let rect = CGRect(x: s.at.x - r, y: s.at.y - r, width: 2 * r, height: 2 * r)
                        ctx.fill(Path(ellipseIn: rect.insetBy(dx: -1.5, dy: -1.5)), with: .color(Theme.window))
                        ctx.fill(Path(ellipseIn: rect), with: .color(colour(s.p.group).opacity(projection == .threeD ? 0.55 + 0.45 * t : 1)))
                        if hovered == s.p.id {
                            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(Theme.ink), lineWidth: 1.5)
                        }
                        ctx.draw(Text(mark(s.p.group)).font(Theme.display(r * 1.05)).foregroundStyle(.white), at: s.at)
                    }
                }
                if let h = hovered, let s = spots.first(where: { $0.p.id == h }) {
                    tooltip(s.p)
                        .position(x: min(max(s.at.x, 90), geo.size.width - 90), y: max(16, s.at.y - 22))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc): hovered = nearest(loc, spots)
                case .ended: hovered = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if projection == .threeD, hypot(g.translation.width, g.translation.height) > 3 {
                    let start = dragStart ?? (yaw, pitch)
                    dragStart = start
                    yaw = start.0 + g.translation.width / 120
                    pitch = max(-1.4, min(1.4, start.1 + g.translation.height / 120))
                } else {
                    hovered = nearest(g.location, spots)
                }
            }.onEnded { _ in dragStart = nil })
        }
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scatter of \(points.count) students by \(byClass ? "class" : "group")")
    }

    private func nearest(_ loc: CGPoint, _ spots: [Placed]) -> Int? {
        let best = spots.min { hypot($0.at.x - loc.x, $0.at.y - loc.y) < hypot($1.at.x - loc.x, $1.at.y - loc.y) }
        guard let best, hypot(best.at.x - loc.x, best.at.y - loc.y) < 16 else { return nil }
        return best.p.id
    }

    private func tooltip(_ p: Point) -> some View {
        HStack(spacing: 6) {
            Circle().fill(colour(p.group)).frame(width: 14, height: 14)
                .overlay(Text(mark(p.group)).font(Theme.display(8.4)).foregroundStyle(.white))
            Text(p.label).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.lineStrong))
        .fixedSize()
    }

    private func axes3D(_ ctx: inout GraphicsContext, size: CGSize) {
        let reach = max(1e-9, points.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }.max() ?? 1)
        let scale = (min(size.width, size.height) / 2 - 16) / reach
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        for (i, v) in [(1.0, 0.0, 0.0), (0, 1, 0), (0, 0, 1)].enumerated() {
            let x1 = v.0 * cos(yaw) + v.2 * sin(yaw)
            let z1 = -v.0 * sin(yaw) + v.2 * cos(yaw)
            let y2 = v.1 * cos(pitch) - z1 * sin(pitch)
            let end = CGPoint(x: mid.x + x1 * reach * scale, y: mid.y - y2 * reach * scale)
            let start = CGPoint(x: mid.x - x1 * reach * scale, y: mid.y + y2 * reach * scale)
            var path = Path()
            path.move(to: start); path.addLine(to: end)
            ctx.stroke(path, with: .color(Theme.lineStrong), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.draw(Text("\(i + 1)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint),
                     at: CGPoint(x: end.x + (end.x - mid.x) * 0.06, y: end.y + (end.y - mid.y) * 0.06))
        }
    }
}

// MARK: - One question

/// A question's answers: who chose what (top and bottom groups side by side), its statistics and flags.
struct ItemAnalysisDetail: View {
    let test: PaperTest
    let analysis: TestAnalysis
    let index: Int
    var classNames: [UUID: String] = [:]
    let done: () -> Void
    @State private var width: CGFloat = 600
    private var narrow: Bool { width < 480 }

    var body: some View {
        let s = analysis.items[index]
        let item = test.items[index]
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                QuestionChip(number: index + 1)
                Text("Question \(index + 1)").font(.system(size: 15, weight: .semibold))
                Text("\(item.kind.name) · \(pointsPhrase(item.points))").font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
                Spacer(minLength: 8)
                Button("Done", action: done).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Theme.window)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ExpandablePrompt(text: item.prompt.isEmpty ? item.kind.name : item.prompt, size: 15, lines: 4)
                    if !item.topics.isEmpty {
                        Text("Topic: " + item.topics.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    }
                    statCards(s)
                    if !s.flags.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(s.flags.enumerated()), id: \.offset) { _, f in
                                Label(f.text.replacingOccurrences(of: "answer \(letterOf(f))", with: "answer \(letterOf(f, item))"),
                                      systemImage: f.isWarning ? "exclamationmark.triangle" : "info.circle")
                                    .font(.system(size: 12)).foregroundStyle(f.isWarning ? Theme.wrong : Theme.textMuted)
                            }
                        }
                    }
                    if item.kind.isBubbled { options(s, item) } else { written(item) }
                    if analysis.classes.count > 1 { byClass(item) }
                }
                .padding(narrow ? 14 : 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.canvas)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func letterOf(_ f: TestAnalysis.Flag) -> String {
        switch f {
        case .distractorDrawsTopGroup(let o), .distractorBeatsKey(let o): TestAnalysisLetter.of(o)
        default: ""
        }
    }

    private func letterOf(_ f: TestAnalysis.Flag, _ item: TestItem) -> String {
        switch f {
        case .distractorDrawsTopGroup(let o), .distractorBeatsKey(let o): optionLetter(item, o)
        default: ""
        }
    }

    private func statCards(_ s: TestAnalysis.ItemStats) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 92 : 120), spacing: 10)], spacing: 10) {
            stat(test.items[index].kind.isBubbled ? "% right" : "Average", percentText(s.difficulty * 100, decimals: 0))
            stat(narrow ? "Discrim." : "Discrimination", rText(s.discrimination))
            stat(narrow ? "Top − bot." : "Top − bottom", s.upperLower.map { String(format: "%+.2f", $0).replacingOccurrences(of: "-", with: "−") } ?? "–")
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionLabel(title).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(Theme.display(22)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
    }

    private func options(_ s: TestAnalysis.ItemStats, _ item: TestItem) -> some View {
        let g = analysis.groupSize
        let n = max(1, analysis.students.count)
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Who chose what")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("Answer").frame(maxWidth: .infinity, alignment: .leading)
                        Text(narrow ? "All" : "Everyone").frame(width: narrow ? 30 : 120, alignment: narrow ? .trailing : .leading)
                        Text(narrow ? "Top" : "Top \(g)").frame(width: narrow ? 34 : 52, alignment: .trailing)
                        Text(narrow ? "Bottom" : "Bottom \(g)").frame(width: narrow ? 50 : 64, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    ForEach(Array(s.options.enumerated()), id: \.offset) { _, o in
                        Divider().overlay(Theme.line)
                        HStack(spacing: 10) {
                            HStack(spacing: 8) {
                                if let opt = o.option {
                                    LetterTile(letter: optionLetter(item, opt), size: 22)
                                    Text(rich: item.options[safe: opt] ?? "").font(.system(size: 13)).lineLimit(2)
                                } else {
                                    Text("Blank").font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                                }
                                if o.isKey {
                                    Text(narrow ? "✓" : "✓ key").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.right).fixedSize()
                                        .accessibilityLabel("the key")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 6) {
                                if !narrow { MiniBar(value: Double(o.all) / Double(n), width: 70, height: 6) }
                                Text("\(o.all)").font(.system(size: 13, weight: .semibold))
                            }
                            .frame(width: narrow ? 30 : 120, alignment: narrow ? .trailing : .leading)
                            Text("\(o.upper)").frame(width: narrow ? 34 : 52, alignment: .trailing)
                                .foregroundStyle(!o.isKey && o.option != nil && o.upper > o.lower && o.upper >= 2 ? Theme.wrong : Theme.text)
                            Text("\(o.lower)").frame(width: narrow ? 50 : 64, alignment: .trailing)
                        }
                        .font(.system(size: 13)).monospacedDigit()
                        .padding(.horizontal, 14).padding(.vertical, 7)
                    }
                }
            }
            if narrow { Text("Top and bottom are the \(g) highest and \(g) lowest scores.").font(.system(size: 12)).foregroundStyle(Theme.textFaint) }
            Text("A good wrong answer draws more of the bottom group than the top. One that draws the top group, or more people than the key, is worth checking: is the key right, or is the question ambiguous?")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func written(_ item: TestItem) -> some View {
        let pts = analysis.students.map { $0.points[index] }
        let full = pts.filter { $0 >= item.points - 1e-9 }.count
        let none = pts.filter { $0 <= 1e-9 }.count
        let part = pts.count - full - none
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Scores")
            Panel {
                VStack(alignment: .leading, spacing: 6) {
                    row("Full marks", full, pts.count)
                    row("Partial credit", part, pts.count)
                    row("No points", none, pts.count)
                }
            }
        }
    }

    /// % right (or average share of the points) in each class.
    private func byClass(_ item: TestItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("By class")
            Panel {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(analysis.classes) { c in
                        HStack(spacing: 10) {
                            Text(classNames[c.classId] ?? "Class").font(.system(size: 13)).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(c.members.count)").font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                                .frame(width: 28, alignment: .trailing)
                            MiniBar(value: c.itemMeans[index], width: narrow ? 70 : 120, height: 6)
                            Text(percentText(c.itemMeans[index] * 100, decimals: 0)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }
            }
            Text(item.kind.isBubbled ? "% right in each class (the number is how many fully graded tests)." : "Average share of the points in each class (the number is how many fully graded tests).")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ count: Int, _ n: Int) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            MiniBar(value: n > 0 ? Double(count) / Double(n) : 0, width: 120, height: 6)
            Text("\(count)").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 28, alignment: .trailing)
        }
    }
}
