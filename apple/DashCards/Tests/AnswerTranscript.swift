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

/// Turns written answers into text the first time they're shown, a question at a
/// time: the answer on screen first, then the rest of the class in the background
/// so the next one is ready. Saves the text into `ItemResponse.transcript`.
@MainActor @Observable
final class Transcriber {
    static let shared = Transcriber()

    /// Image paths being read now or waiting.
    private(set) var reading: Set<String> = []
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var working = false

    private struct Job {
        var test: UUID, enrollment: UUID, item: UUID, path: String, url: URL
    }

    /// Reads this question's answers that have no text yet, starting with `first`'s.
    func transcribe(_ ctx: GradingContext, item: TestItem, first: UUID?, store: LibraryStore) {
        let lib = store.library
        var list = ctx.students(on: item.id)
        if let i = list.firstIndex(where: { $0.id == first }) { list.insert(list.remove(at: i), at: 0) }
        var fresh = [Job]()
        for e in list {
            guard let r = ctx.response(e.id, item.id, in: lib), r.transcript == nil, let path = r.image else { continue }
            let url = TestScanStore.url(for: path)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if reading.contains(path) {
                // Already waiting: the one on screen jumps the queue.
                if e.id == first, let k = queue.firstIndex(where: { $0.path == path }) { queue.insert(queue.remove(at: k), at: 0) }
                continue
            }
            reading.insert(path)
            fresh.append(Job(test: ctx.test.id, enrollment: e.id, item: item.id, path: path, url: url))
        }
        queue.insert(contentsOf: fresh, at: 0)
        guard !working, !queue.isEmpty else { return }
        working = true
        Task { await drain(store) }
    }

    private func drain(_ store: LibraryStore) async {
        while !queue.isEmpty {
            let job = queue.removeFirst()
            let url = job.url
            let text = await Task.detached(priority: .userInitiated) { AnswerReader.transcribe(url) }.value
            store.update { lib in
                guard var s = lib.submission(test: job.test, enrollment: job.enrollment), var r = s.responses[job.item],
                      r.transcript == nil, r.image == job.path else { return }
                r.transcript = text
                s.responses[job.item] = r
                lib.save(s)
            }
            reading.remove(job.path)
        }
        working = false
    }
}

// MARK: - Showing it with its notes

#if os(macOS)
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
#else
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
#endif

extension NSAttributedString.Key {
    /// The note a stretch of the shown text belongs to (its id).
    static let answerNote = NSAttributedString.Key("DashCardsAnswerNote")
    /// Text that isn't in the transcript: a correction's replacement.
    static let answerInsert = NSAttributedString.Key("DashCardsAnswerInsert")
}

/// A highlight for commented words: a soft marker yellow, like comments in a shared document.
enum NoteColors {
    static let highlight = Color(light: 0xFBEBB5, dark: 0x4D4220)
    static let highlightActive = Color(light: 0xF5D46A, dark: 0x7A6524)
}

/// The transcript as shown: comments highlighted, corrections struck through
/// with their replacement after them. Keeps the map between shown and
/// transcript offsets (UTF-16), since the replacements add text.
struct TranscriptDisplay {
    let text: NSAttributedString
    /// Each inserted replacement: where it is in the shown text, and the transcript offset it sits at.
    let inserts: [(range: NSRange, at: Int)]

    init(transcript: String, notes: [AnswerNote], active: UUID?, size: CGFloat) {
        let base = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.lineSpacing = size * 0.42
        let font = PlatformFont.systemFont(ofSize: size)
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: PlatformColor(Theme.text), .paragraphStyle: para]
        let ns = transcript as NSString
        let len = ns.length
        // Corrections in order, skipping any that overlap an earlier one.
        var corrections = [AnswerNote]()
        for n in notes.filter({ $0.kind == .correction && $0.location >= 0 && $0.length > 0 && $0.location + $0.length <= len })
            .sorted(by: { $0.location < $1.location }) where n.location >= (corrections.last.map { $0.location + $0.length } ?? 0) {
            corrections.append(n)
        }
        var inserts = [(NSRange, Int)]()
        var cursor = 0
        for c in corrections {
            base.append(NSAttributedString(string: ns.substring(with: NSRange(location: cursor, length: c.location - cursor)), attributes: plain))
            var struck = plain
            struck[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            struck[.strikethroughColor] = PlatformColor(Theme.wrong)
            struck[.foregroundColor] = PlatformColor(Theme.textMuted)
            struck[.answerNote] = c.id.uuidString
            if c.id == active { struck[.backgroundColor] = PlatformColor(NoteColors.highlight) }
            base.append(NSAttributedString(string: ns.substring(with: NSRange(location: c.location, length: c.length)), attributes: struck))
            let replacement = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !replacement.isEmpty {
                var ins = plain
                ins[.foregroundColor] = PlatformColor(Theme.accentText)
                ins[.font] = PlatformFont.systemFont(ofSize: size, weight: .semibold)
                ins[.answerNote] = c.id.uuidString
                ins[.answerInsert] = true
                if c.id == active { ins[.backgroundColor] = PlatformColor(NoteColors.highlight) }
                let s = " " + replacement
                inserts.append((NSRange(location: base.length, length: (s as NSString).length), c.location + c.length))
                base.append(NSAttributedString(string: s, attributes: ins))
            }
            cursor = c.location + c.length
        }
        base.append(NSAttributedString(string: ns.substring(from: cursor), attributes: plain))
        self.inserts = inserts
        // Comments: highlight their words (in shown offsets).
        for n in notes where n.kind == .comment && n.location >= 0 && n.length > 0 && n.location + n.length <= len {
            let a = Self.toDisplay(n.location, inserts: inserts, end: false), b = Self.toDisplay(n.location + n.length, inserts: inserts, end: true)
            guard b > a else { continue }
            let r = NSRange(location: a, length: b - a)
            base.addAttribute(.backgroundColor, value: PlatformColor(n.id == active ? NoteColors.highlightActive : NoteColors.highlight), range: r)
            base.addAttribute(.answerNote, value: n.id.uuidString, range: r)
        }
        text = base
    }

    static func toDisplay(_ t: Int, inserts: [(range: NSRange, at: Int)], end: Bool) -> Int {
        t + inserts.filter { end ? $0.at < t : $0.at <= t }.reduce(0) { $0 + $1.range.length }
    }

    /// A shown offset as a transcript offset (inside a replacement: where it sits).
    func toTranscript(_ d: Int) -> Int {
        var shift = 0
        for i in inserts {
            if d >= i.range.location + i.range.length { shift += i.range.length }
            else if d > i.range.location { return i.at }
        }
        return d - shift
    }

    func toTranscript(_ r: NSRange) -> NSRange {
        let a = toTranscript(r.location), b = toTranscript(r.location + r.length)
        return NSRange(location: a, length: max(0, b - a))
    }

    /// The note under a shown offset, if any.
    func note(at d: Int) -> UUID? {
        for k in [d, d - 1] where k >= 0 && k < text.length {
            if let s = text.attribute(.answerNote, at: k, effectiveRange: nil) as? String { return UUID(uuidString: s) }
        }
        return nil
    }

    func height(for width: CGFloat) -> CGFloat {
        guard text.length > 0 else { return 24 }
        let r = text.boundingRect(with: CGSize(width: max(40, width), height: .greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return ceil(r.height) + 4
    }
}

/// What the selectable text reports back.
struct TranscriptActions {
    var select: (NSRange) -> Void
    var tapNote: (UUID) -> Void
    var comment: () -> Void
    var correct: () -> Void
}

#if os(macOS)
/// The transcript in a read-only, selectable NSTextView.
struct TranscriptTextView: NSViewRepresentable {
    let display: TranscriptDisplay
    let actions: TranscriptActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let tv = NSTextView(frame: .zero)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.selectedTextAttributes = [.backgroundColor: NSColor(Theme.accent).withAlphaComponent(0.28)]
        tv.delegate = context.coordinator
        tv.textStorage?.setAttributedString(display.text)
        tv.setAccessibilityLabel("The answer as text")
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        context.coordinator.parent = self
        guard let storage = tv.textStorage, !storage.isEqual(to: display.text) else { return }
        let sel = tv.selectedRange()
        storage.setAttributedString(display.text)
        if sel.location + sel.length <= storage.length { tv.setSelectedRange(sel) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 600
        return CGSize(width: w, height: display.height(for: w))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TranscriptTextView
        init(_ p: TranscriptTextView) { parent = p }

        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            let r = tv.selectedRange()
            let display = parent.display, actions = parent.actions
            DispatchQueue.main.async {
                actions.select(display.toTranscript(r))
                if r.length == 0, let id = display.note(at: r.location) { actions.tapNote(id) }
            }
        }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            guard view.selectedRange().length > 0 else { return menu }
            let c = NSMenuItem(title: "Comment…", action: #selector(comment), keyEquivalent: "")
            c.target = self
            let k = NSMenuItem(title: "Correct…", action: #selector(correct), keyEquivalent: "")
            k.target = self
            menu.insertItem(c, at: 0)
            menu.insertItem(k, at: 1)
            menu.insertItem(.separator(), at: 2)
            return menu
        }

        @objc func comment() { parent.actions.comment() }
        @objc func correct() { parent.actions.correct() }
    }
}
#else
/// The transcript in a read-only, selectable UITextView.
struct TranscriptTextView: UIViewRepresentable {
    let display: TranscriptDisplay
    let actions: TranscriptActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.delegate = context.coordinator
        tv.attributedText = display.text
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.accessibilityLabel = "The answer as text"
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        guard !tv.attributedText.isEqual(to: display.text) else { return }
        let sel = tv.selectedRange
        tv.attributedText = display.text
        if sel.location + sel.length <= display.text.length { tv.selectedRange = sel }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 600
        return CGSize(width: w, height: display.height(for: w))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TranscriptTextView
        init(_ p: TranscriptTextView) { parent = p }

        func textViewDidChangeSelection(_ tv: UITextView) {
            let r = tv.selectedRange
            let display = parent.display, actions = parent.actions
            DispatchQueue.main.async {
                actions.select(display.toTranscript(r))
                if r.length == 0, let id = display.note(at: r.location) { actions.tapNote(id) }
            }
        }

        func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0 else { return nil }
            let mine = [UIAction(title: "Comment", image: UIImage(systemName: "text.bubble")) { [weak self] _ in self?.parent.actions.comment() },
                        UIAction(title: "Correct", image: UIImage(systemName: "pencil.line")) { [weak self] _ in self?.parent.actions.correct() }]
            return UIMenu(children: mine + suggestedActions)
        }
    }
}
#endif

// MARK: - The panel

/// How a written answer is shown: as text, as the scan, or both side by side.
enum AnswerView: String, CaseIterable, Identifiable {
    case text = "Text", scan = "Scan", both = "Both"
    var id: String { rawValue }
}

/// One written answer as a document: the text (selectable, with the teacher's
/// comments and corrections in the margin), the scan, or both.
struct TranscriptPanel: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let item: TestItem
    let student: Enrollment
    let compact: Bool
    @Binding var zoom: CGFloat
    var focus: FocusState<GradeByQuestionView.Focus?>.Binding

    @AppStorage("testAnswerView") private var shown = AnswerView.text
    /// The selected words, in transcript offsets.
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var activeNote: UUID?
    @State private var composer: Composer?
    @State private var editing = false
    @State private var draft = ""

    struct Composer: Equatable {
        var kind: AnswerNote.Kind
        /// Editing this note; nil for a new one.
        var noteId: UUID?
        var range: NSRange
        var text: String
    }

    private var response: ItemResponse? { ctx.response(student.id, item.id, in: store.library) }
    private var scanURL: URL? {
        guard let rel = response?.image else { return nil }
        let url = TestScanStore.url(for: rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    private var textSize: CGFloat { (item.kind == .fillInBlank ? 24 : 19) * min(zoom, 2) }

    var body: some View {
        let r = response
        let mode: AnswerView = compact && shown == .both ? .text : shown
        VStack(spacing: 0) {
            toolbar(r, mode: mode)
            Divider().overlay(Theme.line)
            Group {
                switch mode {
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
            Transcriber.shared.transcribe(ctx, item: item, first: student.id, store: store)
        }
        .onChange(of: student.id) {
            selection = NSRange(location: 0, length: 0)
            activeNote = nil
            composer = nil
            editing = false
        }
        .background { shortcuts }
    }

    // MARK: Toolbar

    private func toolbar(_ r: ItemResponse?, mode: AnswerView) -> some View {
        let canMark = mode != .scan && !editing && (r?.transcript?.isEmpty == false)
        return HStack(spacing: 10) {
            Picker("Show", selection: $shown) {
                ForEach(AnswerView.allCases.filter { !compact || $0 != .both }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("The text read from the handwriting, the scan, or both. The scan is what they wrote.")
            Spacer(minLength: 4)
            if canMark {
                Button { startNote(.comment) } label: { Label("Comment", systemImage: "text.bubble") }
                    .disabled(selection.length == 0)
                    .help("Comment on the selected words (⌥⌘M)")
                Button { startNote(.correction) } label: { Label("Correct", systemImage: "pencil.line") }
                    .disabled(selection.length == 0)
                    .help("Correct the selected words (⌥⌘K)")
            }
            if mode != .scan, !editing, r?.transcript != nil {
                Button { draft = r?.transcript ?? ""; editing = true; composer = nil } label: {
                    Label("Edit text", systemImage: "character.cursor.ibeam")
                }
                .help("Fix a word the handwriting reader got wrong")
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

    private var shortcuts: some View {
        Group {
            Button("") { startNote(.comment) }.keyboardShortcut("m", modifiers: [.command, .option])
            Button("") { startNote(.correction) }.keyboardShortcut("k", modifiers: [.command, .option])
        }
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
        if editing {
            editor(r)
        } else if let t = r?.transcript, !t.isEmpty {
            GeometryReader { geo in
                // Comments beside the text when there's room for both; under it otherwise.
                let stacked = compact || geo.size.width < 640
                ScrollView {
                    if stacked {
                        VStack(alignment: .leading, spacing: 12) {
                            page(t, r)
                            margin(t, r)
                        }
                        .padding(12)
                    } else {
                        HStack(alignment: .top, spacing: 14) {
                            page(t, r).frame(maxWidth: 680)
                            margin(t, r).frame(width: 230)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        } else if r?.transcript != nil {
            VStack(spacing: 10) {
                placeholder("No handwriting could be read", "Check the scan, or type what it says.")
                    .frame(maxHeight: 160)
                Button("Type it in") { draft = ""; editing = true }.buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let rel = r?.image, Transcriber.shared.reading.contains(rel) {
            placeholder("Reading the handwriting…", "The scan is under Scan meanwhile.", progress: true)
        } else if r?.image != nil && scanURL == nil {
            placeholder("The scan is on another device", "You can still give a score.")
        } else if r?.image == nil {
            placeholder("Not scanned yet", "You can still give a score.")
        } else {
            placeholder("Reading the handwriting…", "The scan is under Scan meanwhile.", progress: true)
        }
    }

    private func page(_ t: String, _ r: ItemResponse?) -> some View {
        let notes = r?.notes ?? []
        let display = TranscriptDisplay(transcript: t, notes: notes, active: activeNote, size: textSize)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                Text("Read from the handwriting. Check it against the scan.")
                    .lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            TranscriptTextView(display: display, actions: TranscriptActions(
                select: { selection = $0 },
                tapNote: { activeNote = $0 },
                comment: { startNote(.comment) },
                correct: { startNote(.correction) }))
        }
        .padding(.horizontal, compact ? 18 : 28).padding(.vertical, compact ? 16 : 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.line))
    }

    // MARK: Margin

    @ViewBuilder private func margin(_ t: String, _ r: ItemResponse?) -> some View {
        let notes = (r?.notes ?? []).sorted { $0.location < $1.location }
        VStack(alignment: .leading, spacing: 8) {
            if let c = composer {
                composerCard(c, t)
            }
            ForEach(notes) { n in
                if composer?.noteId != n.id { noteCard(n, t) }
            }
            if notes.isEmpty && composer == nil {
                Text(compact ? "Select words to comment on them or correct them." : "Select words in the answer to comment on them or correct them.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private func quote(_ s: String, struck: Bool) -> some View {
        Text("“\(s)”")
            .font(.system(size: 12))
            .strikethrough(struck, color: Theme.wrong)
            .foregroundStyle(Theme.textMuted)
            .lineLimit(2)
    }

    private func composerCard(_ c: Composer, _ t: String) -> some View {
        let words = (t as NSString).length >= c.range.location + c.range.length ? (t as NSString).substring(with: c.range) : ""
        return VStack(alignment: .leading, spacing: 8) {
            Label(c.kind == .comment ? "Comment" : "Correction", systemImage: c.kind == .comment ? "text.bubble" : "pencil.line")
                .font(.system(size: 12, weight: .semibold))
            quote(words, struck: c.kind == .correction)
            TextField(c.kind == .comment ? "Your comment" : "Should read", text: Binding(
                get: { composer?.text ?? "" }, set: { composer?.text = $0 }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
                .font(.system(size: 13))
                .focused(focus, equals: .comment)
                .onSubmit { saveNote() }
                .onKeyPress(.escape) { composer = nil; focus.wrappedValue = .grader; return .handled }
            HStack(spacing: 8) {
                Button(c.noteId == nil ? "Add" : "Save") { saveNote() }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .disabled(c.kind == .comment && c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { composer = nil; focus.wrappedValue = .grader }
                    .buttonStyle(.borderless).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            if c.kind == .correction {
                Text("Leave it empty to strike the words out.").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.accentLine, lineWidth: 1.5))
    }

    private func noteCard(_ n: AnswerNote, _ t: String) -> some View {
        let active = activeNote == n.id
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: n.kind == .comment ? "text.bubble.fill" : "pencil.line")
                    .font(.system(size: 11))
                    .foregroundStyle(n.kind == .comment ? Theme.textFaint : Theme.accentText)
                    .padding(.top, 2)
                quote(n.quote(in: t), struck: n.kind == .correction)
                Spacer(minLength: 0)
            }
            if n.kind == .correction {
                let to = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(to.isEmpty ? "Struck out" : "→ \(to)")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(to.isEmpty ? Theme.textMuted : Theme.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(n.text).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            if active {
                HStack(spacing: 12) {
                    Button("Edit") { composer = Composer(kind: n.kind, noteId: n.id, range: NSRange(location: n.location, length: n.length), text: n.text); focus.wrappedValue = .comment }
                    Button("Delete", role: .destructive) { delete(n.id) }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.accentText)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .strokeBorder(active ? NoteColors.highlightActive : Theme.line, lineWidth: active ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { activeNote = active ? nil : n.id }
        .contextMenu {
            Button("Edit") { composer = Composer(kind: n.kind, noteId: n.id, range: NSRange(location: n.location, length: n.length), text: n.text) }
            Button("Delete", role: .destructive) { delete(n.id) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Editing the text

    private func editor(_ r: ItemResponse?) -> some View {
        let hasNotes = !(r?.notes ?? []).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text("Type what the student wrote. The scan is the truth; this text is what you mark up.")
                .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            TextEditor(text: $draft)
                .font(.system(size: textSize))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.window))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.accentLine))
                .focused(focus, equals: .comment)
            if hasNotes {
                Label("Your comments and corrections move with their words. Any on words you delete are removed.", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            HStack(spacing: 10) {
                Button("Done") { saveText() }.buttonStyle(PrimaryButtonStyle(compact: true)).keyboardShortcut(.return, modifiers: .command)
                Button("Cancel") { editing = false; focus.wrappedValue = .grader }.buttonStyle(.borderless).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
        }
        .padding(16)
    }

    // MARK: Changes (each saves straight away)

    private func startNote(_ kind: AnswerNote.Kind) {
        guard selection.length > 0, let t = response?.transcript, selection.location + selection.length <= (t as NSString).length else { return }
        let words = (t as NSString).substring(with: selection)
        composer = Composer(kind: kind, noteId: nil, range: selection, text: kind == .correction ? words : "")
        if shown == .scan { shown = .text }
        focus.wrappedValue = .comment
    }

    private func saveNote() {
        guard let c = composer else { return }
        let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.kind == .comment && text.isEmpty { return }
        var newId = c.noteId
        store.edit(ctx, student.id, item.id) { r in
            var notes = r.notes ?? []
            if let id = c.noteId, let i = notes.firstIndex(where: { $0.id == id }) {
                notes[i].text = text
            } else {
                let n = AnswerNote(kind: c.kind, location: c.range.location, length: c.range.length, text: text)
                newId = n.id
                notes.append(n)
            }
            r.notes = notes
        }
        activeNote = newId
        composer = nil
        focus.wrappedValue = .grader
    }

    private func delete(_ id: UUID) {
        store.edit(ctx, student.id, item.id) { r in
            r.notes?.removeAll { $0.id == id }
            if r.notes?.isEmpty == true { r.notes = nil }
        }
        if activeNote == id { activeNote = nil }
    }

    private func saveText() {
        let new = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        store.edit(ctx, student.id, item.id) { r in
            let notes = AnswerNote.adjusted(r.notes ?? [], from: r.transcript ?? "", to: new)
            r.transcript = new
            r.notes = notes.isEmpty ? nil : notes
        }
        editing = false
        selection = NSRange(location: 0, length: 0)
        focus.wrappedValue = .grader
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
