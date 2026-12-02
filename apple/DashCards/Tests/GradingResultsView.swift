import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// The end of grading: the class's statistics and grade distribution, the Curv-o-matic,
/// everyone's grades, the names reveal, saving the grades, and handing results back.
struct GradingResultsView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let className: String
    @Binding var anonymous: Bool
    let open: (UUID?, UUID?) -> Void
    @State private var paper: MarkSheetTarget?
    @State private var curving = false
    @State private var editingScale = false
    /// Show the class as it was before the curve.
    @State private var showBefore = false
    @State private var stackOrder: TestReturnPDF.StackOrder = .printed

    /// Everything the tab shows, worked out once per change.
    struct Model {
        let test: PaperTest
        let scale: GradingScale
        let curve: TestCurve?
        /// Fully graded students, with their own percents.
        let own: [GradeDot]
        /// The same students with the grade they get (curved where it applies).
        let final: [GradeDot]
        let notScanned: Int
        let partlyGraded: Int
        let flags: Int
        /// Students whose score changed after the curve was applied (their curve no longer applies).
        let stale: Int

        var curved: Bool { curve != nil }
    }

    private func model(_ lib: Library) -> Model {
        let test = ctx.test
        let subs = ctx.students.map { ($0, ctx.submission($0.id, in: lib)) }
        let curve = test.curve(for: ctx.classId)
        var own = [GradeDot](), final = [GradeDot]()
        var partly = 0, notScanned = 0, stale = 0
        for (e, s) in subs {
            guard let s else { notScanned += 1; continue }
            guard let p = TestResults.percent(test, s) else { partly += 1; continue }
            own.append(GradeDot(id: e.id, label: ctx.label(e), percent: p))
            final.append(GradeDot(id: e.id, label: ctx.label(e), percent: TestResults.finalPercent(test, s, curve: curve) ?? p))
            if let curve, TestResults.curvedPercent(test, s, curve: curve) == nil { stale += 1 }
        }
        return Model(test: test, scale: lib.gradingScale(course: test.courseId), curve: curve, own: own, final: final,
                     notScanned: notScanned, partlyGraded: partly, flags: subs.reduce(0) { $0 + TestResults.flagCount($1.1) }, stale: stale)
    }

    var body: some View {
        let lib = store.library
        let m = model(lib)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                grades(m)
                if let curve = m.curve { curveSummary(curve, m) }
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
            CurvomaticView(students: m.own, scale: m.scale, current: m.curve, apply: { curve in
                store.update { lib in
                    guard var t = lib.test(ctx.test.id) else { return }
                    t.setCurve(curve, for: ctx.classId)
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

    // MARK: Grades: stats and the dot plot

    private func grades(_ m: Model) -> some View {
        let before = showBefore || !m.curved
        let dots = before ? m.own : m.final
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
            Panel(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(before ? "By grade" : "By grade, curved").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(ctx.anonymous ? "Hover a dot for the student's number" : "Hover a dot for the name")
                            .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    }
                    GradeDotPlot(labels: m.scale.grades.map(\.label), columns: GradeDotPlot.columns(dots, scale: m.scale), height: 210)
                }
            }
            Text(countsNote(m)).font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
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
            Label(m.curved ? "Curv-o-matic…" : "Curv-o-matic", systemImage: "wand.and.stars")
        }
        .buttonStyle(PrimaryButtonStyle(compact: true))
        .disabled(m.own.count < 2)
        .help(m.own.count < 2 ? "Grade at least two students' tests fully to curve them" : "Curve the class to a mean and spread, or to a number of each grade")
    }

    private func countsNote(_ m: Model) -> String {
        var parts = ["\(m.own.count) of \(ctx.students.count) fully graded"]
        if m.partlyGraded > 0 { parts.append("\(m.partlyGraded) not fully graded, left out of these numbers") }
        if m.notScanned > 0 { parts.append("\(m.notScanned) not scanned") }
        if m.flags > 0 { parts.append("⚑ \(m.flags) to look at again") }
        return parts.joined(separator: " · ") + ". SD is the spread of this class (population SD); the quartiles interpolate between scores."
    }

    // MARK: The curve

    private func curveSummary(_ curve: TestCurve, _ m: Model) -> some View {
        let r = CurveResult(saved: curve, scale: m.scale)
        let how: String = switch curve.method {
        case .meanSD: "Curved to a mean of \(percentText(curve.targetMean ?? 0)) and an SD of \(formatPoints(curve.targetSD ?? 0))"
        case .counts: "Curved to " + zip(curve.scale?.grades ?? m.scale.grades, curve.targetCounts ?? []).filter { $0.1 > 0 }
            .map { "\($0.1) \($0.0.label)" }.joined(separator: ", ")
        }
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Curve")
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(how).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            Text((curve.neverDown ? "Nobody curved down · " : "") + "applied \(curve.appliedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        }
                        Spacer()
                        Button("Change…") { curving = true }.buttonStyle(SecondaryButtonStyle())
                        Button("Remove curve", role: .destructive) {
                            store.update { lib in
                                guard var t = lib.test(ctx.test.id) else { return }
                                t.setCurve(nil, for: ctx.classId)
                                lib.save(t)
                            }
                            showBefore = false
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    CurveSummaryChips(result: r)
                    if m.stale > 0 {
                        Label("\(m.stale) student\(m.stale == 1 ? "'s score has" : "s' scores have") changed since the curve, so \(m.stale == 1 ? "it shows" : "they show") without it. Open the Curv-o-matic and apply it again to include \(m.stale == 1 ? "them" : "everyone").",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12)).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: Everyone's grades

    private func studentTable(_ lib: Library, _ m: Model) -> some View {
        let test = ctx.test
        let curved = m.curved
        let heads = ["Student", "Score", "%", "Grade"] + (curved ? ["Curved", "Grade"] : []) + ["Flags", "Status"]
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Students")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        resultRow(heads.map { AnyView(Text($0)) }, header: true, curved: curved)
                        Color.clear.frame(width: 38, height: 1)
                    }
                    ForEach(ctx.students) { e in
                        let s = ctx.submission(e.id, in: lib)
                        let sc = s?.score(on: test)
                        let own = TestResults.percent(test, s)
                        let c = TestResults.curvedPercent(test, s, curve: m.curve)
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
        let widths: [CGFloat?] = [nil, 84, 58, 46] + (curved ? [62, 46] : []) + [44, 96]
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
                VStack(spacing: 0) {
                    ForEach(Array(ctx.test.items.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { Divider().overlay(Theme.line) }
                        let avg = TestResults.average(item, in: subs)
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 13, weight: .bold)).frame(width: 22, alignment: .leading)
                            Text(item.prompt.isEmpty ? item.kind.name : item.prompt).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(TestResults.gradedCount(item, in: subs)) of \(ctx.students.count) graded")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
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

    private var baseName: String { "\(ctx.test.displayName) - \(className)" }

    private func saveSection(_ m: Model) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Save grades")
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: Binding(get: { !anonymous }, set: { anonymous = !$0 })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reveal names").font(.system(size: 13, weight: .semibold))
                            Text("Grading is anonymous until you turn this on: on each question, students get new numbers in a new order, so you can't tell who's who from one question to the next.")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    Divider().overlay(Theme.line)
                    FlowLayout(spacing: 10) {
                        ExportButton("Grades (CSV)", systemImage: "tablecells", type: .commaSeparatedText, fileName: "\(baseName) - grades") {
                            try makeCSV()
                        }
                        ExportButton("Results sheets (PDF)", systemImage: "doc.richtext", type: .pdf, fileName: "\(baseName) - results", printable: true) {
                            try makeResultsSheets()
                        }
                    }
                    Text("Both have students' names. The CSV has a row per student: each question's points, the total, percent and grade\(m.curved ? ", and the curved percent and grade" : ""), for your gradebook. The results sheets have a page per student with their score, what they got right and your comments, in their print style.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func rows(_ lib: Library) -> [ResultRow] {
        let test = lib.test(ctx.test.id) ?? ctx.test
        let scale = lib.gradingScale(course: test.courseId), curve = test.curve(for: ctx.classId)
        return lib.roster(ctx.classId).map { e in
            let s = ctx.submission(e.id, in: lib)
            return ResultRow(name: e.name, card: e.card, submission: s, printStyle: TestResultsPDF.style(test, studentId: e.studentId, in: lib),
                             grade: TestResults.finalPercent(test, s, curve: curve).map { scale.label(for: $0) },
                             curvedPercent: TestResults.curvedPercent(test, s, curve: curve))
        }
    }

    @MainActor private func makeCSV() throws -> URL {
        let lib = store.library
        let test = lib.test(ctx.test.id) ?? ctx.test
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(ExportButton.safeName(baseName)) - grades.csv")
        try TestResults.csv(test, rows: rows(lib), scale: lib.gradingScale(course: test.courseId), curve: test.curve(for: ctx.classId))
            .write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor private func makeResultsSheets() throws -> URL {
        let lib = store.library
        return try TestResultsPDF.make(test: lib.test(ctx.test.id) ?? ctx.test, className: className, rows: rows(lib),
                                       fileName: ExportButton.safeName("\(baseName) - results"))
    }

    // MARK: Returning results

    private func returnSection(_ lib: Library, _ m: Model) -> some View {
        let scanned = ctx.students.filter { ctx.submission($0.id, in: lib) != nil }.count
        let pages = TestReturnPDF.stackPages(test: ctx.test, classId: ctx.classId, library: lib)
        let doubleSided = (ctx.test.printSettings ?? .standard).doubleSided
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Return results")
            Panel {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Emailing each student their graded test will come with DashCards+. For now, print or send these.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Graded tests").font(.system(size: 13, weight: .semibold))
                        Text("Each student's scanned test, marked: bubbles right or wrong with the answer, points for every question, rubric scores, your comments and corrections on their writing, and the key or model answer beside each question. A new page for each student.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                        FlowLayout(spacing: 10) {
                            ExportButton("Graded tests (PDF)", systemImage: "doc.on.doc", type: .pdf, fileName: "\(baseName) - graded tests", printable: true) {
                                let lib = store.library
                                return try TestReturnPDF.gradedTests(test: lib.test(ctx.test.id) ?? ctx.test, classId: ctx.classId, library: lib,
                                                                     className: className, fileName: "\(baseName) - graded tests")
                            }
                            ExportButton("A PDF per student", systemImage: "folder", type: .folder, fileName: "\(baseName) - graded tests") {
                                let lib = store.library
                                return try TestReturnPDF.gradedTestsFolder(test: lib.test(ctx.test.id) ?? ctx.test, classId: ctx.classId, library: lib,
                                                                           className: className, folderName: "\(baseName) - graded tests")
                            }
                        }
                        .disabled(scanned == 0)
                    }

                    Divider().overlay(Theme.line)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Print onto the originals").font(.system(size: 13, weight: .semibold))
                        Text("Hand back the papers students wrote on, marked: a PDF of just the marks (✓ and ✗, points in the margin, the right bubble ringed, short comments up the margin and the score on page 1) to print over the original pages. Longer comments say \u{201C}see sheet\u{201D}: hand out the results sheets with them.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 5) {
                            step(1, "Put the scanned tests back in one stack (\(pages) page\(pages == 1 ? "" : "s") for \(scanned) student\(scanned == 1 ? "" : "s")), each student's pages in order, sorted \(stackOrder == .printed ? "by name, as they were printed: \(firstNames(lib))" : "in the order you scanned them").")
                            step(2, "Print a test sheet with the first page in the tray. Your printer decides which way up: many main trays print on the side facing down, bypass trays on the side facing up. Check the ✓s land beside the questions.")
                            step(3, "Load the whole stack the same way and print the PDF at actual size (100%, not \u{201C}fit to page\u{201D})\(doubleSided ? ", double-sided, as the tests were" : ", one side").")
                        }
                        HStack(spacing: 10) {
                            Picker("Stack order", selection: $stackOrder) {
                                ForEach(TestReturnPDF.StackOrder.allCases) { Text($0.title).tag($0) }
                            }
                            .fixedSize()
                            Spacer(minLength: 0)
                        }
                        FlowLayout(spacing: 10) {
                            Button {
                                do {
                                    let url = try overlay(firstPageOnly: true)
                                    TestMarkSheetPDF.print(url, jobName: url.deletingPathExtension().lastPathComponent, actualSize: true)
                                } catch {}
                            } label: { Label("Print a test sheet…", systemImage: "printer") }
                            .buttonStyle(SecondaryButtonStyle())
                            .help("Prints the first student's first page of marks, to check which way the paper goes in")
                            ExportButton("Marks for the originals (PDF)", systemImage: "square.3.layers.3d.down.right", type: .pdf,
                                         fileName: "\(baseName) - marks to print on originals", printable: true, actualSize: true) {
                                try overlay(firstPageOnly: false)
                            }
                        }
                        .disabled(scanned == 0)
                    }
                }
            }
        }
    }

    private func overlay(firstPageOnly: Bool) throws -> URL {
        let lib = store.library
        return try TestReturnPDF.overlay(test: lib.test(ctx.test.id) ?? ctx.test, classId: ctx.classId, library: lib, order: stackOrder,
                                         fileName: "\(baseName) - \(firstPageOnly ? "test sheet" : "marks to print on originals")",
                                         firstPageOnly: firstPageOnly)
    }

    /// "Ada, Ben, Cal…": the first few in the printed order (or numbers while names are hidden).
    private func firstNames(_ lib: Library) -> String {
        let first = TestReturnPDF.stack(ctx.test, classId: ctx.classId, in: lib, order: .printed).prefix(3)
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
