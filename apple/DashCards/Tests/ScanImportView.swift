import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// Reads scanned pages from files (a stack run through a copier's scanner as one PDF, or photos
/// of pages) and records them as if they'd been scanned with the camera. Off the main thread,
/// a few pages at a time, cancellable.
@MainActor @Observable
final class ScanImporter {
    struct Problem: Identifiable {
        let id = UUID()
        var file: String
        /// 1-based page in the file, and how many the file has.
        var page: Int
        var pagesInFile: Int
        var reason: String
        var thumbnail: CGImage?
        var where_: String { pagesInFile > 1 ? "\(file), page \(page)" : file }
    }

    struct Tally: Identifiable {
        var target: TestClassTarget
        var testName: String
        var className: String
        var pages = 0
        var students = Set<UUID>()
        var replaced = 0
        var id: String { target.id }
    }

    enum Phase: Equatable { case idle, reading, finished, cancelled }

    private(set) var phase = Phase.idle
    private(set) var done = 0
    private(set) var total = 0
    private(set) var tallies: [Tally] = []
    private(set) var problems: [Problem] = []
    /// Pages with no codes at all (blank backs of double-sided copies, cover sheets).
    private(set) var blankPages = 0
    private(set) var recorded = 0
    private(set) var replaced = 0
    private var task: Task<Void, Never>?

    var isRunning: Bool { phase == .reading }

    private struct Job: Sendable {
        var url: URL
        var fileName: String
        var index: Int
        var pagesInFile: Int
    }

    private struct Outcome: @unchecked Sendable {
        var job: Job
        var result: Result<TestPageRead, TestPageReadFailure>?
        var thumbnail: CGImage?
    }

    func start(urls: [URL], courseId: UUID, store: LibraryStore, onRecord: ((ScanLogEntry) -> Void)? = nil) {
        store.update { $0.numberTestsAndClasses(in: courseId) }
        guard !isRunning, !urls.isEmpty else { return }
        phase = .reading
        done = 0; total = 0; tallies = []; problems = []; blankPages = 0; recorded = 0; replaced = 0
        _ = TestPDF.registerFonts
        task = Task {
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            let files = await Task.detached(priority: .userInitiated) { Self.expand(urls) }.value
            var jobs = [Job]()
            for url in files {
                let n = await Task.detached(priority: .userInitiated) { ScannedPages.pageCount(of: url) }.value
                if n == 0 {
                    problems.append(Problem(file: url.lastPathComponent, page: 1, pagesInFile: 1,
                                            reason: "This file couldn't be opened as a PDF or a picture.", thumbnail: nil))
                }
                jobs += (0..<n).map { Job(url: url, fileName: url.lastPathComponent, index: $0, pagesInFile: n) }
            }
            total = jobs.count
            let lib = store.library
            let width = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
            await withTaskGroup(of: Outcome.self) { group in
                var next = 0
                func add() {
                    guard next < jobs.count else { return }
                    let job = jobs[next]
                    next += 1
                    group.addTask { await Self.read(job, courseId: courseId, library: lib) }
                }
                for _ in 0..<width { add() }
                while let outcome = await group.next() {
                    if Task.isCancelled { group.cancelAll(); break }
                    handle(outcome, courseId: courseId, store: store, onRecord: onRecord)
                    done += 1
                    add()
                }
            }
            problems.sort { ($0.file, $0.page) < ($1.file, $1.page) }
            phase = Task.isCancelled ? .cancelled : .finished
            // The handwriting is read in the background, in grading order (fill-in answers that clearly
            // read as the key are marked right as they're read).
            Transcriber.shared.enqueue(tests: store.library.tests(in: courseId).map(\.id), store: store)
        }
    }

    func cancel() { task?.cancel() }

    /// Folders become the files inside them (one level, sorted by name).
    nonisolated private static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return [url] }
            let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            return inside.filter { ScannedPages.isPDF($0) || UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
    }

    /// Renders one page and reads it, with the written answers cut out. Runs off the main thread.
    nonisolated private static func read(_ job: Job, courseId: UUID, library lib: Library) async -> Outcome {
        guard !Task.isCancelled else { return Outcome(job: job, result: nil) }
        return autoreleasepool {
            guard let image = ScannedPages.image(of: job.url, page: job.index) else { return Outcome(job: job, result: nil) }
            let result = TestPageReader.read(image, courseId: courseId, library: lib, withImages: true)
            var thumb: CGImage?
            if case .failure(let f) = result, f != .noCodes { thumb = ScannedPages.thumbnail(image) }
            return Outcome(job: job, result: result, thumbnail: thumb)
        }
    }

    private func handle(_ o: Outcome, courseId: UUID, store: LibraryStore, onRecord: ((ScanLogEntry) -> Void)?) {
        let lib = store.library
        func problem(_ reason: String) {
            problems.append(Problem(file: o.job.fileName, page: o.job.index + 1, pagesInFile: o.job.pagesInFile, reason: reason, thumbnail: o.thumbnail))
        }
        switch o.result {
        case nil:
            problem("This page couldn't be opened.")
        case .failure(.noCodes):
            blankPages += 1
        case .failure(let f):
            problem(ScanWords.failure(f, courseId: courseId, in: lib))
        case .success(let read):
            guard let owner = TestPageReader.owner(of: read.id, courseId: courseId, in: lib) else {
                return problem(ScanWords.unknownPage(read.id, courseId: courseId, in: lib))
            }
            guard let entry = TestPageReader.recordAndDescribe(read, owner: owner, store: store) else {
                return problem("The page was read but couldn't be saved on this device.")
            }
            recorded += 1
            if entry.replaced { replaced += 1 }
            let i = tallies.firstIndex { $0.target == entry.target } ?? {
                let cls = lib.classGroup(entry.classId)?.name ?? "Class"
                tallies.append(Tally(target: entry.target, testName: entry.testName, className: cls))
                return tallies.count - 1
            }()
            tallies[i].pages += 1
            tallies[i].students.insert(owner.enrollment.id)
            if entry.replaced { tallies[i].replaced += 1 }
            onRecord?(entry)
        }
    }
}

/// "Import scans…": pick PDFs or pictures of pages, watch them being read, then see what was saved.
struct ScanImportView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The course whose tests the pages belong to; nil lets the teacher pick (from the File menu).
    let courseId: UUID?
    /// Opens the file picker straight away.
    var choosesFilesFirst = true
    var onRecord: ((ScanLogEntry) -> Void)? = nil
    /// Shown in its own window (File ▸ Import Scans…) rather than a sheet: no Done button.
    var inWindow = false

    @State private var importer = ScanImporter()
    @State private var picking = false
    @State private var pickedCourse: UUID?
    @State private var dropTargeted = false

    static let types: [UTType] = [.pdf, .jpeg, .png, .heic, .tiff, .image]

    private var course: UUID? { courseId ?? pickedCourse ?? defaultCourse }
    private var defaultCourse: UUID? {
        let lib = store.library
        return lib.courses.first { !lib.tests(in: $0.id).isEmpty }?.id ?? lib.courses.first?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.canvas)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 460, idealHeight: 600)
        #endif
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { begin(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !importer.isRunning, course != nil else { return false }
            begin(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .task {
            Transcriber.shared.warmUp()
            // Straight to the file picker, once the sheet has finished appearing.
            guard choosesFilesFirst, courseId != nil, importer.phase == .idle else { return }
            try? await Task.sleep(for: .milliseconds(350))
            picking = true
        }
        .interactiveDismissDisabled(importer.isRunning)
    }

    private func begin(_ urls: [URL]) {
        guard let course else { return }
        importer.start(urls: urls, courseId: course, store: store, onRecord: onRecord)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Import scans").font(.system(size: 17, weight: .bold))
                Text(course.flatMap { store.library.course($0)?.name } ?? "PDFs or pictures of test pages")
                    .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            }
            Spacer()
            if !inWindow {
                Button(importer.isRunning ? "Stop" : "Done") {
                    if importer.isRunning { importer.cancel() } else { dismiss() }
                }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.window)
    }

    @ViewBuilder private var content: some View {
        switch importer.phase {
        case .idle: start
        case .reading: progress
        case .finished, .cancelled: summary
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            if courseId == nil {
                let courses = store.library.courses
                if courses.isEmpty {
                    Text("Make a course and a test first.").foregroundStyle(Theme.textMuted)
                } else {
                    Picker("Course", selection: Binding(get: { course ?? courses[0].id }, set: { pickedCourse = $0 })) {
                        ForEach(courses) { Text($0.name).tag($0.id) }
                    }
                    .fixedSize()
                }
            }
            VStack(spacing: 10) {
                Image(systemName: "doc.viewfinder").font(.system(size: 34)).foregroundStyle(Theme.textFaint)
                Text("Choose PDFs or pictures of the pages, or drop them here.")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Text("A whole stack scanned on a copier works: every page says whose it is, so any order is fine. Pages scanned before are replaced.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
                Button("Choose files…") { picking = true }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 220)
                    .disabled(course == nil)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(dropTargeted ? Theme.accentSoft : Theme.window))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(dropTargeted ? Theme.accentLine : Theme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            Text("Only the written answers are kept, as pictures on this device.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
    }

    private var progress: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                Text(importer.total == 0 ? "Opening files…" : "Reading page \(min(importer.done + 1, importer.total)) of \(importer.total)")
                    .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                ProgressView(value: Double(importer.done), total: Double(max(1, importer.total)))
                    .tint(Theme.accent)
                Text("\(importer.recorded) saved · \(importer.problems.count) couldn't be read")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                Button("Stop") { importer.cancel() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(importer.recorded)").font(Theme.display(40)).foregroundStyle(Theme.text).monospacedDigit()
                Text("page\(importer.recorded == 1 ? "" : "s") saved").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            }
            Text(summaryLine).font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
        }
        if !importer.tallies.isEmpty {
            SectionLabel("Saved")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(importer.tallies) { t in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(t.testName) · \(t.className)").font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Text("\(t.pages) page\(t.pages == 1 ? "" : "s") · \(t.students.count) student\(t.students.count == 1 ? "" : "s")")
                                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                            }
                            if t.replaced > 0 {
                                Text("\(t.replaced) replaced pages scanned before").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                            }
                            MissingPagesList(testId: t.target.testId, classId: t.target.classId)
                        }
                        .padding(14)
                        if t.id != importer.tallies.last?.id { Divider() }
                    }
                }
            }
        }
        if !importer.problems.isEmpty {
            SectionLabel("Couldn't read")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(importer.problems) { p in
                        HStack(alignment: .top, spacing: 12) {
                            Group {
                                if let t = p.thumbnail {
                                    Image(decorative: t, scale: 1).resizable().scaledToFit()
                                } else {
                                    Image(systemName: "doc").font(.system(size: 20)).foregroundStyle(Theme.textFaint)
                                }
                            }
                            .frame(width: 52, height: 66)
                            .background(Theme.canvas)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.line))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.where_).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                Text(p.reason).font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        if p.id != importer.problems.last?.id { Divider() }
                    }
                }
            }
            Text("Rescan those pages flat and straight, with all four corner codes on the page, or scan them with the camera.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
        HStack {
            Button("Import more…") { picking = true }.buttonStyle(SecondaryButtonStyle())
            Spacer()
        }
    }

    private var summaryLine: String {
        var parts = [String]()
        if importer.phase == .cancelled {
            parts.append("Stopped after \(importer.done) of \(importer.total) pages")
        } else {
            parts.append("\(importer.total) page\(importer.total == 1 ? "" : "s") read")
        }
        if importer.replaced > 0 { parts.append("\(importer.replaced) replaced") }
        if !importer.problems.isEmpty { parts.append("\(importer.problems.count) couldn't be read") }
        if importer.blankPages > 0 { parts.append("\(importer.blankPages) blank or without codes, skipped") }
        return parts.joined(separator: " · ")
    }
}
