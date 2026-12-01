import SwiftUI
import DashCardsCore

/// The end of grading: everyone's scores, averages, flags, the names reveal,
/// and the exports (CSV for a gradebook, results sheets to hand back).
struct GradingResultsView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let className: String
    @Binding var anonymous: Bool
    let open: (UUID?, UUID?) -> Void
    @State private var csvURL: URL?
    @State private var pdfURL: URL?
    @State private var exportError: String?
    @State private var paper: MarkSheetTarget?

    private struct ExportInput: Equatable {
        var test: PaperTest
        var subs: [TestSubmission]
        var names: [String]
    }

    var body: some View {
        let lib = store.library
        let test = ctx.test
        let subs = ctx.students.compactMap { ctx.submission($0.id, in: lib) }
        let fullyGraded = subs.filter { $0.score(on: test).graded }.count
        let avg = TestResults.classAverage(test, in: subs)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    stat("Class average", avg.map { "\(formatPoints(($0 * 10).rounded() / 10)) / \(formatPoints(test.totalPoints))" } ?? "–",
                         detail: avg.flatMap { a in test.totalPoints > 0 ? "\(Int((a / test.totalPoints * 100).rounded()))%" : nil } ?? "No scores yet")
                    stat("Fully graded", "\(fullyGraded) of \(ctx.students.count)", detail: "students")
                    stat("Flags", "\(subs.reduce(0) { $0 + TestResults.flagCount($1) })", detail: "flagged or bubbles to check")
                }
                studentTable(lib)
                questionAverages(subs)
                revealAndExport
            }
            .padding(20)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .task(id: ExportInput(test: test, subs: subs, names: ctx.students.map(\.name))) { makeExports(lib) }
        .markSheetPresenter($paper)
    }

    private func stat(_ title: String, _ value: String, detail: String) -> some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(title)
                Text(value).font(Theme.display(26)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
        }
    }

    private func studentTable(_ lib: Library) -> some View {
        let test = ctx.test
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Students")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    resultRow(["Student", "Score", "%", "Flags", "Status"].map { AnyView(Text($0)) }, header: true)
                    ForEach(ctx.students) { e in
                        let s = ctx.submission(e.id, in: lib)
                        let sc = s?.score(on: test)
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
                                AnyView(Text(sc.flatMap { test.totalPoints > 0 ? "\(Int(($0.points / test.totalPoints * 100).rounded()))%" : nil } ?? "–")),
                                AnyView(Text(flags == 0 ? "" : "⚑ \(flags)").foregroundStyle(Theme.wrong)),
                                AnyView(Text(s == nil ? "Not scanned" : left == 0 ? "✓ Graded" : "\(left) to grade")
                                    .foregroundStyle(left == 0 && s != nil ? Theme.right : Theme.textMuted)),
                            ], header: false)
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

    private func resultRow(_ cells: [AnyView], header: Bool) -> some View {
        let widths: [CGFloat?] = [nil, 100, 60, 60, 110]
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

    private func questionAverages(_ subs: [TestSubmission]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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

    private var revealAndExport: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("When you're done")
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: Binding(get: { !anonymous }, set: { anonymous = !$0 })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reveal names").font(.system(size: 13, weight: .semibold))
                            Text("Grading is anonymous until you turn this on: students show as numbers in a shuffled order that stays the same each time.")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    Divider().overlay(Theme.line)
                    HStack(spacing: 10) {
                        if let csvURL {
                            ShareLink(item: csvURL) { Label("Export CSV", systemImage: "tablecells") }.buttonStyle(SecondaryButtonStyle())
                        }
                        if let pdfURL {
                            ShareLink(item: pdfURL) { Label("Results sheets (PDF)", systemImage: "doc.richtext") }.buttonStyle(SecondaryButtonStyle())
                        }
                        Spacer()
                    }
                    Text(exportError ?? "Both have students' names. The CSV has a row per student and a column per question; the results sheets have a page per student with what they got right, your comments and their points, in their print style. The page button beside a student shows their marked paper.")
                        .font(.system(size: 12)).foregroundStyle(exportError == nil ? Theme.textFaint : Theme.wrong)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func makeExports(_ lib: Library) {
        let rows = lib.roster(ctx.classId).map {
            ResultRow(name: $0.name, card: $0.card, submission: ctx.submission($0.id, in: lib),
                      printStyle: TestResultsPDF.style(ctx.test, studentId: $0.studentId, in: lib))
        }
        let base = "\(ctx.test.displayName) \(className) results".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        do {
            let csv = FileManager.default.temporaryDirectory.appendingPathComponent("\(base).csv")
            try TestResults.csv(ctx.test, rows: rows).write(to: csv, atomically: true, encoding: .utf8)
            csvURL = csv
            pdfURL = try TestResultsPDF.make(test: ctx.test, className: className, rows: rows, fileName: "\(base) sheets")
            exportError = nil
        } catch {
            exportError = "Couldn't make the files: \(error.localizedDescription)"
        }
    }
}
