import SwiftUI
import Vision
import ImageIO
import DashCardsCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// A written answer as text: read from the handwriting with Vision, shown like a
// document the teacher can mark up (comments on words, corrections), with the
// scan beside it. The scan is the truth; the text is an aid, and the teacher can
// fix it when the handwriting was misread.

// MARK: - Reading

extension AnswerReader {
    /// The handwriting as prose: the lines top to bottom, joined with spaces.
    nonisolated static func transcribe(_ url: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) } catch { return "" }
        // Vision's boxes have their origin at the bottom left: higher lines first, then left to right.
        let lines = (request.results ?? []).sorted { a, b in
            abs(a.boundingBox.midY - b.boundingBox.midY) > 0.02 ? a.boundingBox.midY > b.boundingBox.midY : a.boundingBox.minX < b.boundingBox.minX
        }
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads the handwriting of every written answer in the background, once, and saves it as
/// `ItemResponse.transcript` (so it syncs and survives relaunch). One queue for the whole app:
/// pages join it as they're scanned or imported, and the grading sheet adds anything not read
/// yet when it opens. It works in grading order (fill in the blank first, then short answers,
/// then essays, a question at a time across the course), one or two answers at a time at low
/// priority, so the teacher can check bubbles and grade what's read while the rest is read.
/// Fill-in answers that clearly read as the key are marked right as they're read (AutoGrader).
/// Opening an answer that isn't read yet moves it, and the rest of its question, to the front.
@MainActor @Observable
final class Transcriber {
    static let shared = Transcriber()

    /// Image paths waiting or being read.
    private(set) var reading: Set<String> = []
    /// Waiting or being read, by test (for progress).
    private(set) var pendingByTest: [UUID: Int] = [:]
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var running = 0
    @ObservationIgnored private var warmed = false
    /// How many answers are read at once.
    private let width = 2

    private struct Job: Sendable {
        var test: UUID, enrollment: UUID, item: UUID, path: String, url: URL
        /// When the picture was saved: a rescan in the meantime makes this reading stale.
        var stamp: Date?
        /// Fill-in answers the auto-grader may mark right (with their key and points).
        var autoAccepted: [String]?
        var points: Double
    }

    func pending(test: UUID) -> Int { pendingByTest[test] ?? 0 }

    /// Queue every written answer in these tests that has a picture on this device and no text yet.
    func enqueue(tests testIds: [UUID], store: LibraryStore) {
        let lib = store.library
        // Settings ▸ Grading: auto-marking clear fill-in answers can be turned off.
        let autoMark = lib.settings.autoMarkFillIn
        var fresh = [Job]()
        for test in testIds.compactMap(lib.test) {
            let subs = lib.submissions(for: test.id)
            // Grading order: the steps in turn, each question across the whole course in its anonymous order.
            let written = test.items.filter { !$0.kind.isBubbled }
            let ordered = written.filter { $0.kind == .fillInBlank } + written.filter { $0.kind == .shortAnswer } + written.filter { $0.kind == .essay }
            for item in ordered {
                let order = AnonymousOrder.order(subs, seed: AnonymousOrder.seed(test: test.id, course: test.courseId, item: item.id)) { $0.enrollmentId }
                for s in order {
                    guard let r = s.responses[item.id], r.transcript == nil, let path = r.image, !reading.contains(path) else { continue }
                    let url = TestScanStore.url(for: path)
                    guard let stamp = Self.modified(url) else { continue } // the scan is on another device
                    fresh.append(Job(test: test.id, enrollment: s.enrollmentId, item: item.id, path: path, url: url, stamp: stamp,
                                     autoAccepted: autoMark && AutoGrader.eligible(item) && r.points == nil ? item.acceptedAnswers : nil, points: item.points))
                }
            }
        }
        add(fresh, front: false)
        start(store)
    }

    /// The teacher opened this question (and this student's answer): read them next.
    func prioritize(test: UUID, item: UUID, first: UUID?, store: LibraryStore) {
        if !queue.contains(where: { $0.test == test }) { enqueue(tests: [test], store: store) }
        let mine = queue.filter { $0.test == test && $0.item == item }
        guard !mine.isEmpty else { return }
        queue.removeAll { $0.test == test && $0.item == item }
        let firstJobs = mine.filter { $0.enrollment == first }
        queue.insert(contentsOf: firstJobs + mine.filter { $0.enrollment != first }, at: 0)
    }

    /// Vision's first request loads its models (10–30 s on some Macs): do that before the first answer needs it.
    func warmUp() {
        guard !warmed else { return }
        warmed = true
        Task.detached(priority: .utility) {
            let ctx = CGContext(data: nil, width: 96, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)
            ctx?.setFillColor(gray: 1, alpha: 1)
            ctx?.fill(CGRect(x: 0, y: 0, width: 96, height: 32))
            guard let img = ctx?.makeImage() else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([request])
        }
    }

    private func add(_ jobs: [Job], front: Bool) {
        let new = jobs.filter { !reading.contains($0.path) }
        guard !new.isEmpty else { return }
        for j in new {
            reading.insert(j.path)
            pendingByTest[j.test, default: 0] += 1
        }
        if front { queue.insert(contentsOf: new, at: 0) } else { queue.append(contentsOf: new) }
    }

    private func start(_ store: LibraryStore) {
        while running < width, !queue.isEmpty {
            let job = queue.removeFirst()
            running += 1
            Task {
                await read(job, store)
                running -= 1
                start(store)
            }
        }
    }

    private func read(_ job: Job, _ store: LibraryStore) async {
        let url = job.url, auto = job.autoAccepted != nil
        let result = await Task.detached(priority: .utility) { () -> (text: String, readings: [String], confidence: Float) in
            if auto {
                let r = AnswerReader.recognizeWithConfidence(url)
                return (r.texts.first ?? "", r.texts, r.confidence)
            }
            return (AnswerReader.transcribe(url), [], 0)
        }.value
        defer {
            reading.remove(job.path)
            pendingByTest[job.test] = max(0, (pendingByTest[job.test] ?? 1) - 1)
            if pendingByTest[job.test] == 0 { pendingByTest[job.test] = nil }
        }
        // Rescanned while it was being read: this reading is of the old picture.
        guard Self.modified(url) == job.stamp else { return }
        if auto { AnswerReader.shared.remember(job.path, result.readings, replacing: true) }
        let markRight = auto && result.confidence >= AutoGrader.minConfidence
            && AnswerMatch.matches([result.text], accepted: job.autoAccepted ?? [])
        store.update { lib in
            guard var s = lib.submission(test: job.test, enrollment: job.enrollment), var r = s.responses[job.item],
                  r.image == job.path else { return }
            if r.transcript == nil { r.transcript = result.text }
            // It never marks an answer wrong: a misread shouldn't cost a student a point.
            if markRight, r.points == nil {
                r.points = job.points
                r.autoGraded = true
            }
            s.responses[job.item] = r
            lib.save(s)
        }
    }

    nonisolated private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}


// MARK: - The panel

/// How a written answer is shown: as text, as the scan, or both side by side.
enum AnswerView: String, CaseIterable, Identifiable {
    case text = "Text", scan = "Scan", both = "Both"
    var id: String { rawValue }
}

/// One written answer as a document: the text (with the teacher's comments and suggestions, see
/// TranscriptReview.swift), the scan, or both. Every change saves straight away and can be undone.
struct TranscriptPanel: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.undoManager) private var undoManager
    let ctx: GradingContext
    let item: TestItem
    let student: Enrollment
    let compact: Bool
    @Binding var zoom: CGFloat
    var focus: FocusState<GradeByQuestionView.Focus?>.Binding

    @AppStorage("testAnswerView") private var shown = AnswerView.text
    @AppStorage("transcriptMode") private var mode = TranscriptMode.suggest
    /// The selected words, in shown offsets.
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var activeNote: UUID?
    @State private var composer: NoteComposer?
    @FocusState private var composing: Bool
    /// No handwriting could be read and the teacher chose to type the answer in.
    @State private var typingIn = false
    /// The teacher chose a view while this answer's text was still being read: keep to it.
    @State private var pickedWhileReading = false

    private var response: ItemResponse? { ctx.response(student.id, item.id, in: store.library) }
    private var scanURL: URL? {
        guard let rel = response?.image else { return nil }
        let url = TestScanStore.url(for: rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    private var textSize: CGFloat { (item.kind == .fillInBlank ? 24 : 19) * min(zoom, 2) }

    /// The text isn't read yet but the scan is here: show the scan meanwhile.
    private func waitingForText(_ r: ItemResponse?) -> Bool { r?.transcript == nil && scanURL != nil }

    /// Nothing to suggest changes to in an empty text: type it in.
    private func effectiveMode(_ t: String) -> TranscriptMode { t.isEmpty ? .fix : mode }

    var body: some View {
        let r = response
        let chosen: AnswerView = compact && shown == .both ? .text : shown
        // Until the text arrives, the scan (unless the teacher picked a view); then the text, by itself.
        let view: AnswerView = waitingForText(r) && chosen == .text && !pickedWhileReading ? .scan : chosen
        VStack(spacing: 0) {
            toolbar(r, view: view)
            Divider().overlay(Theme.line)
            Group {
                switch view {
                case .scan: scan
                case .text: document(r)
                case .both:
                    HStack(spacing: 0) {
                        document(r)
                        Divider().overlay(Theme.line)
                        scan
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvas)
        .task(id: "\(student.id)\(item.id)\(r?.image ?? "")") {
            // Not read yet: this answer, then the rest of the question, go to the front of the queue.
            if r?.transcript == nil { Transcriber.shared.prioritize(test: ctx.test.id, item: item.id, first: student.id, store: store) }
        }
        .onChange(of: student.id) {
            pickedWhileReading = false
            typingIn = false
            clearSelection()
        }
        .onChange(of: mode) { clearSelection() }
        .background { shortcuts }
    }

    private func clearSelection() {
        selection = NSRange(location: 0, length: 0)
        activeNote = nil
        composer = nil
    }

    // MARK: Toolbar

    private func toolbar(_ r: ItemResponse?, view: AnswerView) -> some View {
        let hasText = r?.transcript?.isEmpty == false
        let waiting = waitingForText(r)
        return HStack(spacing: 10) {
            Picker("Show", selection: Binding(get: { view }, set: { v in
                shown = v
                if waiting { pickedWhileReading = true }
            })) {
                ForEach(AnswerView.allCases.filter { !compact || $0 != .both }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("The text read from the handwriting, the scan, or both. The scan is what they wrote.")
            if waiting, let rel = r?.image, Transcriber.shared.reading.contains(rel) {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(compact ? "Reading…" : "Reading the handwriting…").foregroundStyle(Theme.textFaint)
                }
                .font(.system(size: 11))
                .help("The text appears here once it's read. Meanwhile, here's the scan.")
            }
            Spacer(minLength: 4)
            if view != .scan, hasText {
                Button(action: startComment) { Label("Comment", systemImage: "plus.bubble") }
                    .disabled(selection.length == 0)
                    .help("Comment on the selected words (⌥⌘M)")
                modePicker
            }
        }
        .buttonStyle(.borderless)
        .labelStyle(CompactLabelStyle(iconOnly: compact))
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Theme.accentText)
        .lineLimit(1)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.window)
    }

    /// Fix text / Suggest / View, like a shared document's Editing / Suggesting / Viewing.
    @ViewBuilder private var modePicker: some View {
        let picker = Picker("Typing", selection: $mode) {
            ForEach(TranscriptMode.allCases) { m in
                Label(m.title, systemImage: m.symbol).tag(m)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help(mode.help)
        if compact {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var shortcuts: some View {
        Button("") { startComment() }.keyboardShortcut("m", modifiers: [.command, .option])
            .hidden()
            .accessibilityHidden(true)
    }

    // MARK: Scan

    @ViewBuilder private var scan: some View {
        if let url = scanURL {
            AnswerImage(url: url, zoom: zoom)
        } else {
            placeholder(response?.image == nil ? "Not scanned yet" : "The scan is on another device", "You can still give a score.")
        }
    }

    private func placeholder(_ title: String, _ detail: String, progress: Bool = false) -> some View {
        VStack(spacing: 8) {
            if progress { ProgressView().controlSize(.small) } else {
                Image(systemName: "doc.viewfinder").font(.system(size: 28)).foregroundStyle(Theme.textFaint)
            }
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textMuted).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Document

    @ViewBuilder private func document(_ r: ItemResponse?) -> some View {
        if let t = r?.transcript, !t.isEmpty || typingIn {
            GeometryReader { geo in
                // Comments beside the text when there's room for both; under it otherwise.
                TranscriptDocument(
                    transcript: t, notes: r?.notes ?? [], mode: effectiveMode(t), size: textSize,
                    stacked: compact || geo.size.width < 640,
                    activeNote: $activeNote, selection: $selection, composer: $composer, composing: $composing,
                    edit: edit, startComment: startComment, saveComment: saveComment,
                    cancelComment: { composer = nil; focus.wrappedValue = .grader },
                    deleteNote: delete, handOff: handOff)
            }
        } else if r?.transcript != nil {
            VStack(spacing: 10) {
                placeholder("No handwriting could be read", "Check the scan, or type what it says.")
                    .frame(maxHeight: 160)
                Button("Type it in") { typingIn = true }.buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let rel = r?.image, Transcriber.shared.reading.contains(rel) {
            placeholder("Reading the handwriting…", "It's next in line. The scan is under Scan.", progress: true)
        } else if r?.image != nil && scanURL == nil {
            placeholder("The scan is on another device", "You can still give a score.")
        } else if r?.image == nil {
            placeholder("Not scanned yet", "You can still give a score.")
        } else {
            placeholder("Not read yet", "The handwriting is read in the background. The scan is under Scan.", progress: true)
        }
    }

    // MARK: Changes (each saves straight away, and can be undone)

    /// Typing in the text. In Suggest, the edit becomes corrections on the original words; in Fix
    /// text, it changes the text and the notes move with their words.
    private func edit(_ range: NSRange, _ replacement: String, _ forward: Bool) -> (text: NSAttributedString, caret: Int)? {
        guard let r = response, let t = r.transcript else { return nil }
        let notes = r.notes ?? []
        switch effectiveMode(t) {
        case .view:
            return nil
        case .fix:
            let ns = t as NSString
            let lo = max(0, min(range.location, ns.length)), hi = max(lo, min(range.location + range.length, ns.length))
            let new = ns.replacingCharacters(in: NSRange(location: lo, length: hi - lo), with: replacement)
            guard new != t else { return nil }
            let moved = AnswerNote.adjusted(notes, from: t, to: new)
            commit("Fix Text") { r in
                r.transcript = new
                r.notes = moved.isEmpty ? nil : moved
            }
            return (TranscriptDisplay(transcript: new, notes: moved, active: activeNote, mode: .fix, size: textSize).text,
                    lo + (replacement as NSString).length)
        case .suggest:
            let out = SuggestedText.applying(range: range, replacement: replacement, forward: forward, transcript: t, notes: notes)
            if out.changed {
                commit("Suggestion") { r in r.notes = out.notes.isEmpty ? nil : out.notes }
                activeNote = out.touched
            }
            return (TranscriptDisplay(transcript: t, notes: out.notes, active: activeNote, mode: .suggest, size: textSize).text, out.caret)
        }
    }

    private func startComment() {
        guard selection.length > 0, let t = response?.transcript else { return }
        let display = TranscriptDisplay(transcript: t, notes: response?.notes ?? [], active: nil, mode: effectiveMode(t), size: textSize)
        let range = display.toTranscript(selection)
        guard range.length > 0 else { return }
        if shown == .scan { shown = .text }
        composer = NoteComposer(noteId: nil, range: range, text: "")
        composing = true
    }

    private func saveComment() {
        guard let c = composer else { return }
        let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var id = c.noteId
        commit(c.noteId == nil ? "Comment" : "Edit Comment") { r in
            var notes = r.notes ?? []
            if let noteId = c.noteId, let i = notes.firstIndex(where: { $0.id == noteId }) {
                notes[i].text = text
            } else {
                let n = AnswerNote(kind: .comment, location: c.range.location, length: c.range.length, text: text)
                id = n.id
                notes.append(n)
            }
            r.notes = notes
        }
        activeNote = id
        composer = nil
        selection = NSRange(location: 0, length: 0)
        focus.wrappedValue = .grader
    }

    private func delete(_ id: UUID) {
        let kind = response?.notes?.first { $0.id == id }?.kind
        commit(kind == .correction ? "Remove Suggestion" : "Delete Comment") { r in
            r.notes?.removeAll { $0.id == id }
            if r.notes?.isEmpty == true { r.notes = nil }
        }
        if activeNote == id { activeNote = nil }
    }

    /// Done typing in the text: back to scoring, so number keys give points again.
    private func handOff() {
        focus.wrappedValue = nil
        DispatchQueue.main.async { focus.wrappedValue = .grader }
    }

    /// Saves a change to this answer's text or notes, with Undo (Edit ▸ Undo, ⌘Z) to put them back.
    private func commit(_ name: String, _ change: (inout ItemResponse) -> Void) {
        let before = response.map { NoteSnapshot(transcript: $0.transcript, notes: $0.notes) }
        store.edit(ctx, student.id, item.id, change)
        guard let before, let undoManager else { return }
        NoteSnapshot.registerUndo(restoring: before, name: name, store: store, ctx: ctx, student: student.id, item: item.id, undoManager: undoManager)
    }
}

/// An answer's text and notes, to put back on Undo.
private struct NoteSnapshot {
    var transcript: String?
    var notes: [AnswerNote]?

    @MainActor
    static func registerUndo(restoring snap: NoteSnapshot, name: String, store: LibraryStore, ctx: GradingContext,
                             student: UUID, item: UUID, undoManager: UndoManager) {
        undoManager.registerUndo(withTarget: store) { store in
            MainActor.assumeIsolated {
                let now = ctx.response(student, item, in: store.library).map { NoteSnapshot(transcript: $0.transcript, notes: $0.notes) }
                store.edit(ctx, student, item) { r in
                    r.transcript = snap.transcript
                    r.notes = snap.notes
                }
                // Redo puts this back.
                if let now { registerUndo(restoring: now, name: name, store: store, ctx: ctx, student: student, item: item, undoManager: undoManager) }
            }
        }
        undoManager.setActionName(name)
    }
}

/// Icon and title, or just the icon when space is short.
struct CompactLabelStyle: LabelStyle {
    var iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 4) { configuration.icon; configuration.title }
        }
    }
}
