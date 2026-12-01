import CoreGraphics
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// The teacher's last-used print settings: where a test that hasn't been printed yet starts.
enum TestPrintDefaults {
    private static let key = "testPrintDefaults"

    static var current: TestPrintSettings {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let s = try? JSONDecoder().decode(TestPrintSettings.self, from: data) else { return .standard }
            return s
        }
        set {
            var s = newValue
            s.printedStyles = [:]
            UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key)
        }
    }
}

/// Writing space for short answers and essays, as the teacher picks it.
enum WritingSpace: CaseIterable {
    case less, normal, more, lots
    var value: Double {
        switch self {
        case .less: 0.6
        case .normal: 1
        case .more: 1.5
        case .lots: 2
        }
    }
    var name: String {
        switch self {
        case .less: "Less"
        case .normal: "Normal"
        case .more: "More"
        case .lots: "Lots"
        }
    }
    /// The choice closest to a stored multiplier.
    static func nearest(_ v: Double) -> WritingSpace {
        allCases.min { abs($0.value - v) < abs($1.value - v) } ?? .normal
    }
}

extension StudentPrintStyle {
    /// "Large print", "OpenDyslexic": what's different about this student's copies.
    var badges: [String] {
        (largePrint ? ["Large print"] : []) + (dyslexicFont ? ["OpenDyslexic"] : [])
    }
}

/// A small grey pill ("Large print").
struct StyleBadge: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.sidebar))
            .fixedSize()
    }
}

// MARK: - The sheet

/// Print a class's copies of a test: the options on the left, a live preview of a real student's copy on the right.
struct TestPrintSheet: View {
    let testId: UUID
    let classId: UUID

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var settings: TestPrintSettings
    @State private var someOnly: Bool
    @State private var chosen = Set<UUID>()
    @State private var search = ""
    @State private var previewId: UUID?
    @State private var preview = TestPrintPreview()
    @State private var saving = false
    @State private var error: String?

    /// `makeUp` starts on "Some students", for a copy or two after the class has theirs.
    init(test: PaperTest, classId: UUID, makeUp: Bool = false) {
        testId = test.id
        self.classId = classId
        var s = test.printSettings ?? TestPrintDefaults.current
        s.writingSpace = WritingSpace.nearest(s.writingSpace).value
        _settings = State(initialValue: s)
        _someOnly = State(initialValue: makeUp)
    }

    var body: some View {
        if let test = store.library.test(testId) {
            let ctx = Context(test: test, classId: classId, lib: store.library, someOnly: someOnly, chosen: chosen, previewId: previewId)
            GeometryReader { geo in
                if geo.size.width >= 720 {
                    wide(ctx)
                } else {
                    narrow(ctx)
                }
            }
            .onChange(of: ctx.previewInputs(settings), initial: true) { _, inputs in preview.update(inputs) }
            #if os(macOS)
            .frame(minWidth: 860, idealWidth: 920, minHeight: 620, idealHeight: 720)
            #endif
            .fileExporter(isPresented: $saving, item: job(ctx).file, contentTypes: [.pdf], defaultFilename: ctx.fileName) { result in
                if case .failure(let e) = result { error = e.localizedDescription }
            }
            .alert("Couldn't make the PDF", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        } else {
            ContentUnavailableView("Test removed", systemImage: "doc.text")
        }
    }

    // MARK: Layouts

    /// Mac and iPad: options on the left, preview on the right, buttons along the bottom.
    private func wide(_ ctx: Context) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Print \(ctx.test.displayName)").font(.system(size: 17, weight: .semibold))
                    Text(ctx.className).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider().overlay(Theme.line)
            HStack(spacing: 0) {
                ScrollView { options(ctx).padding(20) }
                    .frame(width: 330)
                    .background(Theme.canvas)
                Divider().overlay(Theme.line)
                VStack(alignment: .leading, spacing: 12) {
                    previewHeader(ctx)
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 16) { pageTiles(ctx) }
                            .padding(.bottom, 16)
                    }
                }
                .padding([.horizontal, .top], 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.window)
            }
            Divider().overlay(Theme.line)
            HStack(spacing: 10) {
                summary(ctx)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SecondaryButtonStyle())
                actionButtons(ctx)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.window)
    }

    /// iPhone: the preview on top, the options under it, the buttons at the bottom.
    private func narrow(_ ctx: Context) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    previewHeader(ctx)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) { Group { pageTiles(ctx) }.frame(width: 230) }
                    }
                    .scrollIndicators(.hidden)
                    summary(ctx)
                    Divider().overlay(Theme.line)
                    options(ctx)
                }
                .padding(16)
            }
            .background(Theme.canvas)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) { actionButtons(ctx) }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.bar)
            }
            .navigationTitle("Print tests")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    // MARK: Options

    private func options(_ ctx: Context) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Who")
                Picker("Who", selection: $someOnly) {
                    Text("Whole class").tag(false)
                    Text("Some students").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if someOnly { studentChecklist(ctx) }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Spacing")
                Picker("Spacing", selection: $settings.density) {
                    ForEach(TestPrintSettings.Density.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Writing space")
                Picker("Writing space", selection: $settings.writingSpace) {
                    ForEach(WritingSpace.allCases, id: \.self) { Text($0.name).tag($0.value) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                caption("Lines for short answers and essays.")
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Pages")
                Toggle("Start each section on a new page", isOn: $settings.sectionPerPage)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Double-sided", isOn: $settings.doubleSided)
                    caption("Each copy gets an even number of pages, so two students never share a sheet.")
                }
            }
            .toggleStyle(.switch)
            #if os(macOS)
            .controlSize(.small)
            #endif

            if let note = ctx.reprintNote(settings) {
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(note) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.wrong) }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let old = ctx.test.printSettings {
                        Button("Use the settings they were printed with") {
                            settings.density = old.density
                            settings.writingSpace = WritingSpace.nearest(old.writingSpace).value
                            settings.sectionPerPage = old.sectionPerPage
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.wrong.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.wrong.opacity(0.35)))
            }
        }
        .font(.system(size: 13))
    }

    private func studentChecklist(_ ctx: Context) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search students", text: $search)
                .textFieldStyle(.roundedBorder)
            let shown = ctx.roster.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            VStack(spacing: 0) {
                ForEach(shown) { e in
                    let on = chosen.contains(e.id)
                    Button {
                        if on { chosen.remove(e.id) } else { chosen.insert(e.id); previewId = e.id }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Theme.accent : Theme.lineStrong)
                            CardChip(number: e.card)
                            Text(e.name).lineLimit(1)
                            Spacer(minLength: 4)
                            ForEach(ctx.style(e).badges, id: \.self) { StyleBadge($0) }
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if shown.isEmpty {
                    caption(ctx.roster.isEmpty ? "No students in this class yet." : "No one matches.").padding(8)
                }
            }
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
            HStack {
                caption(chosen.isEmpty ? "Pick who needs a copy." : "\(chosen.count) chosen")
                Spacer()
                if !chosen.isEmpty { Button("Clear") { chosen = [] }.buttonStyle(.borderless).font(.system(size: 12)) }
            }
        }
    }

    // MARK: Preview

    private func previewHeader(_ ctx: Context) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SectionLabel("Preview")
                Spacer()
                if ctx.printed.isEmpty {
                    caption("A blank copy")
                } else {
                    Picker("Student", selection: Binding(get: { ctx.previewEnrollment?.id }, set: { previewId = $0 })) {
                        ForEach(ctx.printed) { e in
                            let badges = ctx.style(e).badges
                            Text(badges.isEmpty ? e.name : "\(e.name) · \(badges.joined(separator: ", "))").tag(Optional(e.id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if let e = ctx.previewEnrollment {
                        ForEach(ctx.style(e).badges, id: \.self) { StyleBadge($0) }
                    }
                }
                if preview.rendering { ProgressView().controlSize(.small) }
            }
            // Students whose copies look different, one click away so the teacher can check them.
            let special = ctx.printed.filter { !ctx.style($0).isStandard }
            if !special.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        Text("Check:").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        ForEach(special) { e in
                            Button("\(e.name) (\(ctx.style(e).badges.joined(separator: ", ")))") { previewId = e.id }
                                .buttonStyle(.borderless)
                                .font(.system(size: 12, weight: ctx.previewEnrollment?.id == e.id ? .semibold : .regular))
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private func pageTiles(_ ctx: Context) -> some View {
        let count = preview.pages.count
        ForEach(0..<count, id: \.self) { i in
            VStack(spacing: 6) {
                PageImage(image: preview.pages[i])
                caption("Page \(i + 1) of \(count)")
            }
        }
        if settings.doubleSided && ctx.printed.count > 1 && count % 2 == 1 {
            VStack(spacing: 6) {
                PageImage(image: nil, blank: true)
                caption("Left blank (back of page \(count))")
            }
        }
    }

    private func summary(_ ctx: Context) -> some View {
        Text(ctx.summary(settings, pageCounts: preview.pageCounts))
            .font(.system(size: 12))
            .foregroundStyle(Theme.textFaint)
            .monospacedDigit()
    }

    // MARK: Actions

    private func job(_ ctx: Context) -> TestPrintJob {
        TestPrintJob(testId: testId, classId: classId, settings: settings, only: someOnly ? chosen : nil, store: store,
                     jobName: ctx.fileName)
    }

    @ViewBuilder private func actionButtons(_ ctx: Context) -> some View {
        let job = job(ctx)
        let none = ctx.printed.isEmpty
        #if os(macOS)
        Button("Save PDF…") { saving = true }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(none)
        #endif
        ShareLink(item: job.file, preview: SharePreview(ctx.fileName, image: Image(systemName: "doc.richtext"))) {
            #if os(macOS)
            Text("Share…")
            #else
            Label("Share PDF", systemImage: "square.and.arrow.up")
            #endif
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(none)
        Button {
            do {
                let url = try job.run()
                TestPrintMenu.print(url, jobName: job.jobName, doubleSided: settings.doubleSided)
            } catch {
                self.error = error.localizedDescription
            }
        } label: {
            Text(none ? "Print…" : "Print \(ctx.printed.count) \(ctx.printed.count == 1 ? "copy" : "copies")…").lineLimit(1)
        }
        .buttonStyle(PrimaryButtonStyle())
        .fixedSize()
        .keyboardShortcut(.defaultAction)
        .disabled(none)
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
    }
}

/// One page of the preview: white paper with a hairline edge.
private struct PageImage: View {
    let image: CGImage?
    var blank = false

    var body: some View {
        ZStack {
            Rectangle().fill(Color.white)
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            } else if !blank {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(TestLayout.pageSize.width / TestLayout.pageSize.height, contentMode: .fit)
        .overlay(Rectangle().strokeBorder(Theme.line))
    }
}

// MARK: - What the sheet works from

extension TestPrintSheet {
    /// Everything the sheet reads from the library, worked out once per render.
    struct Context {
        let test: PaperTest
        let lib: Library
        let className: String
        let period: Int?
        /// The class, by name (the order copies print in).
        let roster: [Enrollment]
        /// Whose copies print.
        let printed: [Enrollment]
        let previewEnrollment: Enrollment?

        init(test: PaperTest, classId: UUID, lib: Library, someOnly: Bool, chosen: Set<UUID>, previewId: UUID?) {
            self.test = test
            self.lib = lib
            className = lib.classGroup(classId).map(lib.displayName) ?? ""
            period = lib.classGroup(classId)?.period
            roster = lib.roster(classId).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            printed = someOnly ? roster.filter { chosen.contains($0.id) } : roster
            previewEnrollment = printed.first { $0.id == previewId } ?? printed.first
        }

        var fileName: String { "\(test.displayName) - \(className)" }

        func style(_ e: Enrollment) -> StudentPrintStyle { lib.printStyle(ofStudent: e.studentId) }

        func previewInputs(_ settings: TestPrintSettings) -> TestPrintPreview.Inputs {
            let e = previewEnrollment
            return TestPrintPreview.Inputs(
                test: test, settings: TestPrintPreview.layoutSettings(settings),
                styles: Set(printed.map(style)),
                copy: .init(enrollmentId: e?.id, name: e?.name, card: e?.card, period: e == nil ? nil : (period ?? 1),
                            style: e.map(style) ?? .standard),
                testNumber: test.number ?? 1, className: e == nil ? nil : className)
        }

        /// "6 pages per student · 24 students · 144 pages".
        func summary(_ settings: TestPrintSettings, pageCounts: [StudentPrintStyle: Int]) -> String {
            guard !printed.isEmpty else { return "No one to print for yet." }
            let pad = settings.doubleSided && printed.count > 1
            let counts = printed.compactMap { pageCounts[style($0)] }.map { pad && $0 % 2 == 1 ? $0 + 1 : $0 }
            guard counts.count == printed.count, let lo = counts.min(), let hi = counts.max() else { return "Counting pages…" }
            let total = counts.reduce(0, +)
            let per = lo == hi ? "\(lo) page\(lo == 1 ? "" : "s")" : "\(lo)–\(hi) pages"
            let who = "\(printed.count) student\(printed.count == 1 ? "" : "s")"
            if settings.doubleSided {
                let sheets = pad ? total / 2 : counts.map { ($0 + 1) / 2 }.reduce(0, +)
                return "\(per) per student · \(who) · \(sheets) sheet\(sheets == 1 ? "" : "s"), double-sided"
            }
            return "\(per) per student · \(who) · \(total) page\(total == 1 ? "" : "s")"
        }

        /// Copies already handed out are scanned with the settings they were printed with,
        /// so changing the layout after that means reprinting them.
        func reprintNote(_ settings: TestPrintSettings) -> String? {
            let printedBefore = test.printSettings != nil || !lib.submissions(for: test.id).isEmpty
            let old = test.printSettings ?? .standard
            guard printedBefore,
                  old.density != settings.density
                    || WritingSpace.nearest(old.writingSpace) != WritingSpace.nearest(settings.writingSpace)
                    || old.sectionPerPage != settings.sectionPerPage else { return nil }
            var was = "\(old.density.name) spacing, \(WritingSpace.nearest(old.writingSpace).name.lowercased()) writing space"
            if old.sectionPerPage { was += ", each section on a new page" }
            return "Copies already printed used \(was). Changing this means reprinting them all: old copies won't scan."
        }
    }
}

// MARK: - Printing and sharing

/// One print run: saves the settings on the test (and as the teacher's defaults), gives out numbers, makes the PDF.
struct TestPrintJob {
    let testId: UUID
    let classId: UUID
    let settings: TestPrintSettings
    /// Enrollment ids, for make-up copies; nil prints the whole class.
    let only: Set<UUID>?
    let store: LibraryStore
    let jobName: String

    @MainActor func run() throws -> URL {
        TestPrintDefaults.current = settings
        guard let lib = TestPDF.prepare(testId: testId, classId: classId, store: store, settings: settings, only: only),
              let test = lib.test(testId) else { throw CocoaError(.fileWriteUnknown) }
        return try TestPDF.make(test: test, classId: classId, library: lib, only: only)
    }

    /// The PDF, made only when it's shared or saved.
    var file: TestCopiesFile { TestCopiesFile { try await MainActor.run { try run() } } }
}

/// The class's copies as a PDF, made only when it's shared or saved.
struct TestCopiesFile: Transferable {
    let make: () async throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { file in SentTransferredFile(try await file.make()) }
    }
}

// MARK: - The live preview

/// Renders a student's copy off the main thread, a moment after the last change, keeping pages it has drawn.
@MainActor @Observable
final class TestPrintPreview {
    struct Copy: Equatable {
        var enrollmentId: UUID?
        var name: String?
        var card: Int?
        var period: Int?
        var style: StudentPrintStyle
    }

    struct Inputs: Equatable {
        var test: PaperTest
        /// Only what changes the layout (see `layoutSettings`).
        var settings: TestPrintSettings
        /// Every style being printed, for the page count.
        var styles: Set<StudentPrintStyle>
        var copy: Copy
        var testNumber: Int
        var className: String?
    }

    /// The preview copy's pages; nil while a page is drawing.
    private(set) var pages: [CGImage?] = []
    /// Pages per copy for each style being printed.
    private(set) var pageCounts: [StudentPrintStyle: Int] = [:]
    private(set) var rendering = false

    private struct LayoutKey: Hashable { var settings: TestPrintSettings; var style: StudentPrintStyle }
    private struct PageKey: Hashable { var layout: LayoutKey; var copy: Copy.Key; var page: Int }

    @ObservationIgnored private var layouts: [LayoutKey: TestLayout] = [:]
    @ObservationIgnored private var images: [PageKey: CGImage] = [:]
    @ObservationIgnored private var test: PaperTest?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Settings with only what changes the layout: double-sided only pads the PDF, and printed styles are per student.
    nonisolated static func layoutSettings(_ s: TestPrintSettings) -> TestPrintSettings {
        TestPrintSettings(density: s.density, writingSpace: s.writingSpace, sectionPerPage: s.sectionPerPage)
    }

    func update(_ inputs: Inputs) {
        task?.cancel()
        if test != inputs.test {
            test = inputs.test
            layouts = [:]
            images = [:]
        }
        rendering = true
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled else { return }
            await self.render(inputs)
        }
    }

    private func render(_ inputs: Inputs) async {
        let test = inputs.test, settings = inputs.settings
        let styles = inputs.styles.union([inputs.copy.style])
        let missing = styles.filter { layouts[LayoutKey(settings: settings, style: $0)] == nil }
        if !missing.isEmpty {
            let made = await Task.detached(priority: .userInitiated) {
                missing.map { ($0, TestLayout(test: test, settings: settings, style: $0)) }
            }.value
            guard !Task.isCancelled else { return }
            for (style, layout) in made { layouts[LayoutKey(settings: settings, style: style)] = layout }
        }
        pageCounts = Dictionary(uniqueKeysWithValues: styles.compactMap { s in
            layouts[LayoutKey(settings: settings, style: s)].map { (s, $0.pageCount) }
        })

        let lk = LayoutKey(settings: settings, style: inputs.copy.style)
        guard let layout = layouts[lk] else { rendering = false; return }
        let copyKey = inputs.copy.key
        // Keep showing the old page until its new drawing is ready, so the preview doesn't flash.
        let old = pages
        pages = layout.pages.indices.map { i -> CGImage? in
            if let cached = images[PageKey(layout: lk, copy: copyKey, page: i + 1)] { return cached }
            return old.indices.contains(i) ? old[i] : nil
        }
        let copy = inputs.copy
        for page in layout.pages {
            let key = PageKey(layout: lk, copy: copyKey, page: page.number)
            if images[key] != nil { continue }
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                TestPDF.registerFonts
                return try? TestPageArt.render(page: page, of: layout, testNumber: inputs.testNumber, card: copy.card, period: copy.period,
                                               studentName: copy.name, className: inputs.className, scale: 1.3)
            }.value
            guard !Task.isCancelled else { return }
            if images.count > 60 { images = [:] }
            if let image { images[key] = image }
            if pages.indices.contains(page.number - 1) { pages[page.number - 1] = image }
        }
        rendering = false
    }
}

private extension TestPrintPreview.Copy {
    struct Key: Hashable { var enrollmentId: UUID?; var name: String?; var card: Int?; var period: Int? }
    var key: Key { Key(enrollmentId: enrollmentId, name: name, card: card, period: period) }
}
