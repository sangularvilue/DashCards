import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// The end of grading, for the whole course or one class: the statistics and grade distribution
/// (with a breakdown by class), the Curv-o-matic, everyone's grades, saving the grades, and
/// handing results back.
///
/// Curves: the Curv-o-matic curves the scope on screen, the whole course or one class. A student's
/// grade uses their class's own curve if it has one, else the whole course's, else none; applying a
/// course-wide curve replaces the classes' own (see PaperTest.curve(forClass:)).
struct GradingResultsView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let open: (UUID?, UUID?) -> Void
    @State private var paper: MarkSheetTarget?
    @State private var curving = false
    @State private var editingScale = false
    /// Show the grades as they were before the curve.
    @State private var showBefore = false
    /// Colour the dot plot by class (names showing only).
    @State private var byClass = false
    @State private var stackOrder: TestReturnPDF.StackOrder = .printed
    /// The class whose stack of originals is printed onto (stacks are per class).
    @State private var stackClass: UUID?

    /// Everything the tab shows, worked out once per change.
    struct Model {
        let test: PaperTest
        let scale: GradingScale
        /// The curve applied to exactly this scope (what the Curv-o-matic changes).
        let scopeCurve: TestCurve?
        /// Whether anyone in scope has a curve (their class's own or the course's).
        let curved: Bool
        /// Fully graded students, with their own percents.
        let own: [GradeDot]
        /// The same students with the grade they get (curved where it applies).
        let final: [GradeDot]
        let notScanned: Int
        let partlyGraded: Int
        let flags: Int
        /// Students whose score changed after their curve was applied (their curve no longer applies).
        let stale: Int
    }

    private func model(_ lib: Library) -> Model {
        let test = ctx.test
        let classIndex = Dictionary(ctx.classes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var own = [GradeDot](), final = [GradeDot]()
        var partly = 0, notScanned = 0, stale = 0, flags = 0, curved = false
        for e in ctx.students {
            let s = ctx.submission(e.id, in: lib)
            flags += TestResults.flagCount(s)
            guard let s else { notScanned += 1; continue }
            guard let p = TestResults.percent(test, s) else { partly += 1; continue }
            let curve = test.curve(forClass: e.classId)?.curve
            if curve != nil { curved = true }
            let label = ctx.label(e) + (ctx.classLabel(e).map { " · \($0)" } ?? "")
            own.append(GradeDot(id: e.id, label: label, percent: p, tint: classIndex[e.classId]))
            final.append(GradeDot(id: e.id, label: label, percent: TestResults.finalPercent(test, s, curve: curve) ?? p, tint: classIndex[e.classId]))
            if let curve, TestResults.curvedPercent(test, s, curve: curve) == nil { stale += 1 }
        }
        return Model(test: test, scale: lib.gradingScale(course: test.courseId), scopeCurve: test.curve(ctx.curveScope), curved: curved,
                     own: own, final: final, notScanned: notScanned, partlyGraded: partly, flags: flags, stale: stale)
    }

    var body: some View {
        let lib = store.library
        let m = model(lib)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                grades(m)
                curveSection(m, lib)
                studentTable(lib, m)
                questionAverages(lib)
                saveSection(m)
                returnSection(lib, m)
            }
            .padding(20)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .markSheetPresenter($paper)
        .sheet(isPresented: $curving) {
            CurvomaticView(students: m.own, scale: m.scale, current: m.scopeCurve, scopeName: curveScopeName,
                           note: curvomaticNote(lib), apply: { curve in
                store.update { lib in
                    guard var t = lib.test(ctx.test.id) else { return }
                    t.setCurve(curve, ctx.curveScope)
                    lib.save(t)
                }
                showBefore = false
                curving = false
            }, cancel: { curving = false })
            #if os(macOS)
            .frame(minWidth: 780, idealWidth: 860, minHeight: 640, idealHeight: 760)
            #endif
        }
        .sheet(isPresented: $editingScale) {
            GradingScaleEditor(courseName: lib.course(ctx.test.courseId)?.name ?? "this course", scale: m.scale, save: { scale in
                store.update { $0.setGradingScale(scale == .standard ? nil : scale, course: ctx.test.courseId) }
                editingScale = false
            }, cancel: { editingScale = false })
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 640)
            #endif
        }
    }

    /// "the whole course" / "3rd Period".
    private var curveScopeName: String { ctx.isCourse ? (ctx.multiClass ? "the whole course" : ctx.classes.first?.name ?? "the class") : ctx.scopeName }

    /// What applying a curve here does to other curves.
    private func curvomaticNote(_ lib: Library) -> String? {
        let test = ctx.test
        if ctx.isCourse {
            let own = test.classesWithOwnCurve.map { ctx.className($0) }
            return own.isEmpty ? nil : "Applying replaces \(listText(own))'s own curve\(own.count == 1 ? "" : "s"), so everyone uses this one."
        }
        if test.curve(.course) != nil {
            return "This gives \(ctx.scopeName) a curve of its own. It takes the place of the whole course's curve for these students."
        }
        return nil
    }

    // MARK: Grades: stats, by class, and the dot plot

    private func grades(_ m: Model) -> some View {
        let before = showBefore || !m.curved
        let dots = before ? m.own : m.final
        let tinted = byClass && !ctx.anonymous && ctx.multiClass
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    gradesLabel(m)
                    Spacer()
                    gradesButtons(m)
                }
                VStack(alignment: .leading, spacing: 8) {
                    gradesLabel(m)
                    HStack(spacing: 10) { gradesButtons(m) }
                }
            }
            GradeStatCards(stats: GradeStats(dots.map(\.percent)), totalPoints: m.test.totalPoints)
            if ctx.multiClass { classTable(dots) }
            Panel(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { plotTitle(before); Spacer(); plotControls }
                        VStack(alignment: .leading, spacing: 6) { plotTitle(before); plotControls }
                    }
                    GradeDotPlot(labels: m.scale.grades.map(\.label), columns: GradeDotPlot.columns(dots, scale: m.scale),
                                 height: dots.count > 40 ? 250 : 210, tinted: tinted)
                    if tinted { ClassLegend(names: ctx.classes.map(\.name)) }
                }
            }
            Text(countsNote(m)).font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func plotTitle(_ before: Bool) -> some View {
        Text(before ? "By grade" : "By grade, curved").font(.system(size: 13, weight: .semibold))
    }

    @ViewBuilder private var plotControls: some View {
        HStack(spacing: 12) {
            if ctx.multiClass {
                Toggle("Colour by class", isOn: $byClass)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                    .font(.system(size: 12))
                    .disabled(ctx.anonymous)
                    .help(ctx.anonymous ? "Show names to colour students by class: a class can give a student away." : "Each class in its own colour")
                    .fixedSize()
            }
            Text(ctx.anonymous ? "Hover a dot for the student's number" : "Hover a dot for the name")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
        }
    }

    /// Class, n, mean, median, SD: one row per class, then the whole course.
    private func classTable(_ dots: [GradeDot]) -> some View {
        let byId = Dictionary(ctx.students.map { ($0.id, $0.classId) }, uniquingKeysWith: { a, _ in a })
        let rows = CourseStats.byClass(dots.compactMap { d in byId[d.id].map { (classId: $0, percent: d.percent) } }, order: ctx.classes.map(\.id))
        let all = GradeStats(dots.map(\.percent))
        let tinted = byClass && !ctx.anonymous
        func line(_ name: String, _ s: GradeStats?, tint: Int?, bold: Bool) -> some View {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if let tint, tinted { Circle().fill(ClassLegend.color(tint)).frame(width: 8, height: 8) }
                    Text(name).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(s.map { "\($0.count)" } ?? "0").frame(width: 34, alignment: .trailing)
                Text(s.map { percentText($0.mean) } ?? "–").frame(width: 62, alignment: .trailing)
                Text(s.map { percentText($0.median) } ?? "–").frame(width: 62, alignment: .trailing)
                Text(s.map { "±" + percentText($0.sd) } ?? "–").frame(width: 62, alignment: .trailing)
            }
            .font(.system(size: 13, weight: bold ? .semibold : .regular)).monospacedDigit()
            .padding(.horizontal, 14).padding(.vertical, 7)
        }
        return Panel(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Class").frame(maxWidth: .infinity, alignment: .leading)
                    Text("n").frame(width: 34, alignment: .trailing)
                    Text("Mean").frame(width: 62, alignment: .trailing)
                    Text("Median").frame(width: 62, alignment: .trailing)
                    Text("SD").frame(width: 62, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
                .padding(.horizontal, 14).padding(.vertical, 8)
                ForEach(Array(ctx.classes.enumerated()), id: \.element.id) { i, c in
                    Divider().overlay(Theme.line)
                    line(c.name, rows.first { $0.classId == c.id }?.stats, tint: i, bold: false)
                }
                Divider().overlay(Theme.lineStrong)
                line("All classes", all, tint: nil, bold: true)
            }
        }
    }

    @ViewBuilder private func gradesLabel(_ m: Model) -> some View {
        HStack(spacing: 10) {
            SectionLabel("Grades")
            if m.curved {
                Picker("Show", selection: $showBefore) {
                    Text("Curved").tag(false)
                    Text("Before the curve").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    @ViewBuilder private func gradesButtons(_ m: Model) -> some View {
        Button { editingScale = true } label: {
            Label("Scale: \(m.scale.name)", systemImage: "slider.horizontal.3").lineLimit(1)
        }
        .buttonStyle(SecondaryButtonStyle())
        .help("How percents become grades, for every test in this course")
        Button { curving = true } label: {
            Label(m.scopeCurve != nil ? "Curv-o-matic…" : "Curv-o-matic", systemImage: "wand.and.stars").lineLimit(1)
        }
        .buttonStyle(PrimaryButtonStyle(compact: true))
        .disabled(m.own.count < 2)
        .help(m.own.count < 2 ? "Grade at least two students' tests fully to curve them"
              : "Curve \(curveScopeName) to a mean and spread, or to a number of each grade")
    }

    private func countsNote(_ m: Model) -> String {
        var parts = ["\(m.own.count) of \(ctx.students.count) fully graded"]
        if m.partlyGraded > 0 { parts.append("\(m.partlyGraded) not fully graded, left out of these numbers") }
        if m.notScanned > 0 { parts.append("\(m.notScanned) not scanned") }
        if m.flags > 0 { parts.append("⚑ \(m.flags) to look at again") }
        let who = ctx.multiClass ? "everyone shown" : "this class"
        return parts.joined(separator: " · ") + ". SD is the spread of \(who) (population SD); the quartiles interpolate between scores."
    }

    // MARK: The curve

    /// What decides these students' grades: the scope's own curve, or (one class) the course's; and any classes with their own.
    @ViewBuilder private func curveSection(_ m: Model, _ lib: Library) -> some View {
        let test = ctx.test
        let shown: (curve: TestCurve, scope: CurveScope)? = ctx.scopeClass.flatMap { test.curve(forClass: $0) } ?? test.curve(.course).map { ($0, .course) }
        let others = ctx.isCourse ? test.classesWithOwnCurve.filter { id in ctx.classes.contains { $0.id == id } } : []
        if let shown {
            curveSummary(shown.curve, scope: shown.scope, m, others: others)
        } else if !others.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Curve")
                Panel {
                    Text(othersText(others)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func othersText(_ ids: [UUID]) -> String {
        let parts = ids.compactMap { id in ctx.test.curve(.classGroup(id)).map { "\(ctx.className(id)) (\($0.appliedAt.formatted(date: .abbreviated, time: .omitted)))" } }
        return "Curved on its own: \(parts.joined(separator: ", ")). " + (ids.count == 1 ? "Its students' grades use that curve." : "Their students' grades use those curves.")
    }

    private func scopeTitle(_ scope: CurveScope) -> String {
        switch scope {
        case .course: ctx.allClasses.count > 1 ? "the whole course" : "the class"
        case .classGroup(let id): ctx.className(id)
        }
    }

    private func curveSummary(_ curve: TestCurve, scope: CurveScope, _ m: Model, others: [UUID]) -> some View {
        let r = CurveResult(saved: curve, scale: m.scale)
        let how: String = switch curve.method {
        case .meanSD: "to a mean of \(percentText(curve.targetMean ?? 0)) and an SD of \(formatPoints(curve.targetSD ?? 0))"
        case .counts: "to " + zip(curve.scale?.grades ?? m.scale.grades, curve.targetCounts ?? []).filter { $0.1 > 0 }
            .map { "\($0.1) \($0.0.label)" }.joined(separator: ", ")
        }
        let mine = scope == ctx.curveScope
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Curve")
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            curveTitle(curve, scope: scope, how: how)
                            Spacer()
                            curveButtons(mine: mine)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            curveTitle(curve, scope: scope, how: how)
                            HStack(spacing: 10) { curveButtons(mine: mine) }
                        }
                    }
                    CurveSummaryChips(result: r)
                    if !mine {
                        Text("To curve \(ctx.scopeName) on its own, open the Curv-o-matic. A class's own curve comes before the whole course's.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                    }
                    if !others.isEmpty {
                        Text(othersText(others) + " A class's own curve comes before the whole course's.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    if m.stale > 0 {
                        Label("\(m.stale) student\(m.stale == 1 ? "'s score has" : "s' scores have") changed since the curve, so \(m.stale == 1 ? "it shows" : "they show") without it. Open the Curv-o-matic and apply it again to include \(m.stale == 1 ? "them" : "everyone").",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12)).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func curveTitle(_ curve: TestCurve, scope: CurveScope, how: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Curved with \(scopeTitle(scope)) on \(curve.appliedAt.formatted(date: .abbreviated, time: .omitted))")
                .font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text((how.prefix(1).uppercased() + how.dropFirst()) + (curve.neverDown ? " · nobody curved down" : "")
                 + " · \(curve.original.count) students")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func curveButtons(mine: Bool) -> some View {
        if mine {
            Button("Change…") { curving = true }.buttonStyle(SecondaryButtonStyle())
            Button("Remove curve", role: .destructive) {
                store.update { lib in
                    guard var t = lib.test(ctx.test.id) else { return }
                    t.setCurve(nil, ctx.curveScope)
                    lib.save(t)
                }
                showBefore = false
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    // MARK: Everyone's grades

    private var showClass: Bool { !ctx.anonymous && ctx.multiClass }

    private func studentTable(_ lib: Library, _ m: Model) -> some View {
        let test = ctx.test
        let curved = m.curved
        let heads = ["Student"] + (showClass ? ["Class"] : []) + ["Score", "%", "Grade"] + (curved ? ["Curved", "Grade"] : []) + ["Flags", "Status"]
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Students")
            Panel(padding: 0) {
                LazyVStack(spacing: 0) {
                    HStack(spacing: 0) {
                        resultRow(heads.map { AnyView(Text($0)) }, header: true, curved: curved)
                        Color.clear.frame(width: 38, height: 1)
                    }
                    ForEach(ctx.students) { e in
                        let s = ctx.submission(e.id, in: lib)
                        let sc = s?.score(on: test)
                        let own = TestResults.percent(test, s)
                        let c = TestResults.curvedPercent(test, s)
                        let flags = TestResults.flagCount(s)
                        let left = TestResults.leftToGrade(test, s)
                        Divider().overlay(Theme.line)
                        HStack(spacing: 0) {
                            Button { open(nil, e.id) } label: {
                                resultRow([
                                    AnyView(HStack(spacing: 8) {
                                        if !ctx.anonymous { CardChip(number: e.card) }
                                        Text(ctx.label(e)).fontWeight(.medium).lineLimit(1)
                                    }),
                                ] + (showClass ? [AnyView(Text(ctx.className(e.classId)).foregroundStyle(Theme.textMuted))] : []) + [
                                    AnyView(Text(sc.map { "\(formatPoints($0.points)) / \(formatPoints(test.totalPoints))" } ?? "–")),
                                    AnyView(Text(own.map { percentText($0) } ?? sc.flatMap { test.totalPoints > 0 ? "\(percentText($0.points / test.totalPoints * 100))…" : nil } ?? "–")),
                                    AnyView(Text(own.map { m.scale.label(for: $0) } ?? "–").fontWeight(.semibold)),
                                ] + (curved ? [
                                    AnyView(Text(c.map { percentText($0) } ?? "–").foregroundStyle(c.map { $0 > (own ?? 0) + 0.05 } == true ? Theme.accentText : Theme.text)),
                                    AnyView(Text(c.map { m.scale.label(for: $0) } ?? "–").fontWeight(.semibold)),
                                ] : []) + [
                                    AnyView(Text(flags == 0 ? "" : "⚑ \(flags)").foregroundStyle(Theme.wrong)),
                                    AnyView(Text(s == nil ? "Not scanned" : left == 0 ? "✓ Graded" : "\(left) to grade")
                                        .foregroundStyle(left == 0 && s != nil ? Theme.right : Theme.textMuted)),
                                ], header: false, curved: curved)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button { paper = MarkSheetTarget(testId: test.id, enrollmentId: e.id, label: ctx.anonymous ? ctx.label(e) : nil) } label: {
                                Image(systemName: "doc.text.magnifyingglass").frame(width: 28, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Theme.accentText)
                            .disabled(s == nil)
                            .help("Show the paper: their copy with answers, points and your comments")
                            .accessibilityLabel("Show the paper")
                            .padding(.trailing, 10)
                        }
                    }
                }
            }
        }
    }

    private func resultRow(_ cells: [AnyView], header: Bool, curved: Bool) -> some View {
        let widths: [CGFloat?] = [nil] + (showClass ? [96] : []) + [84, 58, 46] + (curved ? [62, 46] : []) + [44, 96]
        return HStack(spacing: 8) {
            ForEach(cells.indices, id: \.self) { i in
                cells[i]
                    .font(header ? .system(size: 11, weight: .medium) : .system(size: 13))
                    .foregroundStyle(header ? Theme.textFaint : Theme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: widths[i] == nil ? .infinity : widths[i], alignment: .leading)
                    .frame(width: widths[i], alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, header ? 8 : 9)
    }

    private func questionAverages(_ lib: Library) -> some View {
        let subs = ctx.students.compactMap { ctx.submission($0.id, in: lib) }
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Each question")
            Panel(padding: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(ctx.test.items.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { Divider().overlay(Theme.line) }
                        let avg = TestResults.average(item, in: subs)
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 13, weight: .bold)).frame(width: 22, alignment: .leading)
                            Text(rich: item.prompt.isEmpty ? item.kind.name : item.prompt).font(.system(size: 13)).lineLimit(1)
                            if let img = item.image { QuestionImageThumb(image: img, side: 22) }
                            Spacer(minLength: 8)
                            Text("\(TestResults.gradedCount(item, in: subs)) of \(ctx.students.count) graded")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1).fixedSize()
                            Text("average " + (avg.map { "\(formatPoints(($0 * 10).rounded() / 10)) / \(formatPoints(item.points))" } ?? "–"))
                                .font(.system(size: 13, weight: .medium)).frame(width: 130, alignment: .trailing)
                        }
                        .monospacedDigit()
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: Saving the grades

    /// "Logic" (the course) or "3rd Period Logic", for file names.
    private var scopeFileName: String {
        let lib = store.library
        if let id = ctx.scopeClass, let c = lib.classGroup(id) { return lib.displayName(c) }
        if ctx.classes.count == 1, let c = ctx.classes.first { return lib.displayName(c) }
        return lib.course(ctx.test.courseId)?.name ?? "All classes"
    }

    private var baseName: String { "\(ctx.test.displayName) - \(scopeFileName)" }

    private func saveSection(_ m: Model) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Save grades")
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    FlowLayout(spacing: 10) {
                        ExportButton("Grades (CSV)", systemImage: "tablecells", type: .commaSeparatedText, fileName: "\(baseName) - grades") {
                            try makeCSV()
                        }
                        ExportButton("Results sheets (PDF)", systemImage: "doc.richtext", type: .pdf, fileName: "\(baseName) - results", printable: true) {
                            try makeResultsSheets()
                        }
                    }
                    Text("Both have students' names, whether or not they're showing here. The CSV has a row per student\(ctx.multiClass ? " with their class" : ""): each question's points, the total, percent and grade\(m.curved ? ", and the curved percent and grade" : ""), for your gradebook. The results sheets have a page per student with their score, what they got right and your comments, in their print style.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Everyone in scope with their names, class after class, by card.
    private func rows(_ lib: Library) -> [ResultRow] {
        let test = lib.test(ctx.test.id) ?? ctx.test
        let scale = lib.gradingScale(course: test.courseId)
        return ctx.classes.flatMap { lib.roster($0.id) }.map { e in
            let s = ctx.submission(e.id, in: lib)
            return ResultRow(name: e.name, card: e.card, submission: s, printStyle: TestResultsPDF.style(test, studentId: e.studentId, in: lib),
                             grade: TestResults.finalPercent(test, s).map { scale.label(for: $0) },
                             curvedPercent: TestResults.curvedPercent(test, s),
                             className: ctx.multiClass ? lib.classGroup(e.classId).map(lib.displayName) : nil)
        }
    }

    @MainActor private func makeCSV() throws -> URL {
        let lib = store.library
        let test = lib.test(ctx.test.id) ?? ctx.test
        let all = rows(lib)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(ExportButton.safeName(baseName)) - grades.csv")
        try TestResults.csv(test, rows: all, scale: lib.gradingScale(course: test.courseId), curved: all.contains { $0.curvedPercent != nil })
            .write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor private func makeResultsSheets() throws -> URL {
        let lib = store.library
        let one = ctx.classes.count == 1 ? ctx.classes.first.map(lib.displayName) ?? "" : ""
        return try TestResultsPDF.make(test: lib.test(ctx.test.id) ?? ctx.test, className: one, rows: rows(lib),
                                       fileName: ExportButton.safeName("\(baseName) - results"))
    }

    // MARK: Returning results

    /// The class whose originals are printed onto: the one chosen, or the scope's first.
    private var originalsClass: UUID? { stackClass.flatMap { id in ctx.classes.contains { $0.id == id } ? id : nil } ?? ctx.classes.first?.id }

    private func returnSection(_ lib: Library, _ m: Model) -> some View {
        let scanned = ctx.students.filter { ctx.submission($0.id, in: lib) != nil }.count
        let stackId = originalsClass
        let stackScanned = stackId.map { id in ctx.students.filter { $0.classId == id && ctx.submission($0.id, in: lib) != nil }.count } ?? 0
        let pages = stackId.map { TestReturnPDF.stackPages(test: ctx.test, classId: $0, library: lib) } ?? 0
        let doubleSided = (ctx.test.printSettings ?? .standard).doubleSided
        let classIds = ctx.classes.map(\.id)
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Return results")
            Panel {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Emailing each student their graded test will come with DashCards+. For now, print or send these.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Graded tests").font(.system(size: 13, weight: .semibold))
                        Text("Each student's scanned test, marked: bubbles right or wrong with the answer, points for every question, rubric scores, your comments and corrections on their writing, and the key or model answer beside each question. A new page for each student\(ctx.multiClass ? ", class by class" : "").")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                        FlowLayout(spacing: 10) {
                            ExportButton("Graded tests (PDF)", systemImage: "doc.on.doc", type: .pdf, fileName: "\(baseName) - graded tests", printable: true) {
                                let lib = store.library
                                return try TestReturnPDF.gradedTests(test: lib.test(ctx.test.id) ?? ctx.test, classIds: classIds, library: lib,
                                                                     fileName: "\(baseName) - graded tests")
                            }
                            ExportButton("A PDF per student", systemImage: "folder", type: .folder, fileName: "\(baseName) - graded tests") {
                                let lib = store.library
                                return try TestReturnPDF.gradedTestsFolder(test: lib.test(ctx.test.id) ?? ctx.test, classIds: classIds, library: lib,
                                                                           folderName: "\(baseName) - graded tests")
                            }
                        }
                        .disabled(scanned == 0)
                    }

                    Divider().overlay(Theme.line)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Print onto the originals").font(.system(size: 13, weight: .semibold))
                        Text("Hand back the papers students wrote on, marked: a PDF of just the marks (✓ and ✗, points in the margin, the right bubble ringed, short comments up the margin and the score on page 1) to print over the original pages. Longer comments say \u{201C}see sheet\u{201D}: hand out the results sheets with them.\(ctx.multiClass ? " Each class's papers are a stack of their own." : "")")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            if ctx.multiClass {
                                Picker("Class", selection: Binding(get: { stackId }, set: { stackClass = $0 })) {
                                    ForEach(ctx.classes) { c in Text(c.name).tag(Optional(c.id)) }
                                }
                                .fixedSize()
                            }
                            Picker("Stack order", selection: $stackOrder) {
                                ForEach(TestReturnPDF.StackOrder.allCases) { Text($0.title).tag($0) }
                            }
                            .fixedSize()
                            Spacer(minLength: 0)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            step(1, "Put \(ctx.multiClass ? "\(stackId.map(ctx.className) ?? "the class")'s" : "the") scanned tests back in one stack (\(pages) page\(pages == 1 ? "" : "s") for \(stackScanned) student\(stackScanned == 1 ? "" : "s")), each student's pages in order, sorted \(stackOrder == .printed ? "by name, as they were printed: \(firstNames(lib, stackId))" : "in the order you scanned them").")
                            step(2, "Print a test sheet with the first page in the tray. Your printer decides which way up: many main trays print on the side facing down, bypass trays on the side facing up. Check the ✓s land beside the questions.")
                            step(3, "Load the whole stack the same way and print the PDF at actual size (100%, not \u{201C}fit to page\u{201D})\(doubleSided ? ", double-sided, as the tests were" : ", one side").")
                        }
                        FlowLayout(spacing: 10) {
                            Button {
                                do {
                                    if let id = stackId {
                                        let url = try overlay(id, firstPageOnly: true)
                                        TestMarkSheetPDF.print(url, jobName: url.deletingPathExtension().lastPathComponent, actualSize: true)
                                    }
                                } catch {}
                            } label: { Label("Print a test sheet…", systemImage: "printer") }
                            .buttonStyle(SecondaryButtonStyle())
                            .help("Prints the first student's first page of marks, to check which way the paper goes in")
                            ExportButton("Marks for the originals (PDF)", systemImage: "square.3.layers.3d.down.right", type: .pdf,
                                         fileName: "\(stackFileBase(stackId)) - marks to print on originals", printable: true, actualSize: true) {
                                guard let id = stackId else { throw CocoaError(.fileNoSuchFile) }
                                return try overlay(id, firstPageOnly: false)
                            }
                        }
                        .disabled(stackScanned == 0)
                    }
                }
            }
        }
    }

    /// "Unit 3 test - 3rd Period Logic": one class's stack.
    private func stackFileBase(_ classId: UUID?) -> String {
        let lib = store.library
        return "\(ctx.test.displayName) - \(classId.flatMap { lib.classGroup($0) }.map(lib.displayName) ?? scopeFileName)"
    }

    private func overlay(_ classId: UUID, firstPageOnly: Bool) throws -> URL {
        let lib = store.library
        return try TestReturnPDF.overlay(test: lib.test(ctx.test.id) ?? ctx.test, classId: classId, library: lib, order: stackOrder,
                                         fileName: "\(stackFileBase(classId)) - \(firstPageOnly ? "test sheet" : "marks to print on originals")",
                                         firstPageOnly: firstPageOnly)
    }

    /// "Ada, Ben, Cal…": the first few in the printed order (or numbers while names are hidden).
    private func firstNames(_ lib: Library, _ classId: UUID?) -> String {
        guard let classId else { return "–" }
        let first = TestReturnPDF.stack(ctx.test, classId: classId, in: lib, order: .printed).prefix(3)
        let names = first.map { ctx.anonymous ? ctx.label($0) : $0.name }
        return names.isEmpty ? "–" : names.joined(separator: ", ") + "…"
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(Theme.display(11)).foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.ink))
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "3rd Period, 5th Period and 7th Period".
func listText(_ names: [String]) -> String {
    switch names.count {
    case 0: ""
    case 1: names[0]
    default: names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
