import SwiftUI
import DashCardsCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// A written answer's text, marked up like a shared document: comments on words in a margin beside
// them, and suggested changes typed straight into the text (struck words, inserted words). This file
// is the surface (text, margin, cards); TranscriptPanel (AnswerTranscript.swift) saves the changes.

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
}

/// A highlight for commented words: a soft marker yellow, like comments in a shared document.
enum NoteColors {
    static let highlight = Color(light: 0xFBEBB5, dark: 0x4D4220)
    static let highlightActive = Color(light: 0xF5D46A, dark: 0x7A6524)
}

/// What typing in the text does, like a shared document's Editing / Suggesting / Viewing.
enum TranscriptMode: String, CaseIterable, Identifiable {
    /// Fix what the handwriting reader got wrong. Changes the text itself; the student never sees it.
    case fix
    /// Type to suggest changes: struck and inserted words, which the student sees.
    case suggest
    /// Read and comment only.
    case view

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fix: "Fix text"
        case .suggest: "Suggest"
        case .view: "View"
        }
    }
    var symbol: String {
        switch self {
        case .fix: "character.cursor.ibeam"
        case .suggest: "pencil.line"
        case .view: "eye"
        }
    }
    var help: String {
        switch self {
        case .fix: "Fix words the handwriting reader got wrong. The student won't see these changes."
        case .suggest: "Type to suggest changes: deleted words are struck through, new words underlined. The student sees them."
        case .view: "Read and comment. Typing doesn't change anything."
        }
    }
    var hint: String {
        switch self {
        case .fix: "Fixing the text: the student won't see these changes."
        case .suggest: "Type to suggest changes. Select words to comment."
        case .view: "Select words to comment on them."
        }
    }
}

// MARK: - The text as shown

/// The transcript as shown: in Suggest and View, the corrections inline (struck words in orange,
/// inserted words underlined in teal); in Fix text, the transcript itself. Comments are highlighted.
struct TranscriptDisplay {
    let text: NSAttributedString
    let mode: TranscriptMode
    /// The corrections inline (nil in Fix text, where shown offsets are transcript offsets).
    let suggested: SuggestedText?
    let transcriptLength: Int

    static func attributes(size: CGFloat) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = size * 0.42
        return [.font: PlatformFont.systemFont(ofSize: size), .foregroundColor: PlatformColor(Theme.text), .paragraphStyle: para]
    }

    /// `pending`: words a comment is being written on (transcript offsets), highlighted like an active comment.
    init(transcript: String, notes: [AnswerNote], active: UUID?, mode: TranscriptMode, size: CGFloat, pending: NSRange? = nil) {
        self.mode = mode
        transcriptLength = (transcript as NSString).length
        let plain = Self.attributes(size: size)
        let base: NSMutableAttributedString
        if mode == .fix {
            base = NSMutableAttributedString(string: transcript, attributes: plain)
            suggested = nil
        } else {
            let s = SuggestedText(transcript: transcript, notes: notes)
            base = NSMutableAttributedString(string: s.text, attributes: plain)
            for seg in s.segments where seg.kind != .plain {
                var a: [NSAttributedString.Key: Any] = [:]
                if let id = seg.note { a[.answerNote] = id.uuidString }
                if seg.kind == .deleted {
                    a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    a[.strikethroughColor] = PlatformColor(Theme.wrong)
                    a[.foregroundColor] = PlatformColor(Theme.wrong)
                } else {
                    a[.foregroundColor] = PlatformColor(Theme.accentText)
                    a[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    a[.underlineColor] = PlatformColor(Theme.accent)
                }
                if seg.note != nil, seg.note == active { a[.backgroundColor] = PlatformColor(Theme.accentSoft) }
                base.addAttributes(a, range: NSRange(location: seg.location, length: seg.length))
            }
            suggested = s
        }
        text = base
        // Comments: highlight their words.
        for n in notes where n.kind == .comment {
            guard let r = range(of: n), r.length > 0 else { continue }
            base.addAttribute(.backgroundColor, value: PlatformColor(n.id == active ? NoteColors.highlightActive : NoteColors.highlight), range: r)
            base.addAttribute(.answerNote, value: n.id.uuidString, range: r)
        }
        if let p = pending, p.length > 0,
           let r = range(of: AnswerNote(kind: .comment, location: p.location, length: p.length, text: "")), r.length > 0 {
            base.addAttribute(.backgroundColor, value: PlatformColor(NoteColors.highlightActive), range: r)
        }
    }

    func toDisplay(_ t: Int, end: Bool) -> Int { suggested?.toDisplay(t, end: end) ?? t }

    /// A shown offset as a transcript offset (inside inserted words: where they sit).
    func toTranscript(_ d: Int) -> Int { min(transcriptLength, max(0, suggested?.toTranscript(d) ?? d)) }

    func toTranscript(_ r: NSRange) -> NSRange {
        let a = toTranscript(r.location), b = toTranscript(r.location + r.length)
        return NSRange(location: a, length: max(0, b - a))
    }

    /// Where a note's words are in the shown text (a correction: its struck and inserted words).
    func range(of n: AnswerNote) -> NSRange? {
        guard n.location >= 0, n.length >= 0, n.location + n.length <= transcriptLength else { return nil }
        if n.kind == .correction, let s = suggested {
            let segs = s.segments.filter { $0.note == n.id }
            guard let f = segs.first, let l = segs.last else { return nil }
            return NSRange(location: f.location, length: l.location + l.length - f.location)
        }
        let a = toDisplay(n.location, end: false)
        guard n.length > 0 else { return NSRange(location: a, length: 0) }
        return NSRange(location: a, length: max(0, toDisplay(n.location + n.length, end: true) - a))
    }

    /// The note under a shown offset, if any.
    func note(at d: Int) -> UUID? { Self.note(in: text, at: d) }

    static func note(in text: NSAttributedString, at d: Int) -> UUID? {
        for k in [d, d - 1] where k >= 0 && k < text.length {
            if let s = text.attribute(.answerNote, at: k, effectiveRange: nil) as? String { return UUID(uuidString: s) }
        }
        return nil
    }
}

/// Lays the shown text out the way the text view does (TextKit 1, no insets or padding), to place
/// the margin cards level with their words.
final class TranscriptLayout {
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    private let size: CGFloat

    init(_ text: NSAttributedString, width: CGFloat, size: CGFloat) {
        self.size = size
        storage = NSTextStorage(attributedString: text)
        container = NSTextContainer(size: CGSize(width: max(40, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
    }

    var height: CGFloat {
        guard storage.length > 0 else { return ceil(size * 1.7) }
        return ceil(manager.usedRect(for: container).height) + 4
    }

    /// The rectangles a range covers, one per line (a caret-wide one for an empty range).
    func rects(_ r: NSRange) -> [CGRect] {
        let len = storage.length
        guard len > 0 else { return [CGRect(x: 0, y: 0, width: 1, height: size * 1.3)] }
        let loc = max(0, min(r.location, len))
        if r.length == 0 {
            let g = manager.glyphIndexForCharacter(at: min(loc, len - 1))
            let line = manager.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            var x = line.minX + manager.location(forGlyphAt: g).x
            if loc >= len { x = line.maxX }
            return [CGRect(x: x, y: line.minY, width: 1, height: line.height)]
        }
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: loc, length: min(r.length, len - loc)), actualCharacterRange: nil)
        var out = [CGRect]()
        manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                        in: container) { rect, _ in out.append(rect) }
        return out
    }
}

// MARK: - The text view

/// What the text view reports back.
struct TranscriptActions {
    /// The selection changed (shown offsets), and the note at the caret.
    var select: (NSRange, UUID?) -> Void
    /// Typing: replace a range of the shown text. Returns the new shown text and where the caret
    /// goes, or nil to ignore the key.
    var edit: (_ range: NSRange, _ replacement: String, _ forward: Bool) -> (text: NSAttributedString, caret: Int)?
    /// Comment on the selected words.
    var comment: () -> Void
    /// Esc or Return: done typing, back to scoring.
    var handOff: () -> Void
}

#if os(macOS)
/// A text view that hands keys back to the grader when it isn't editable (so number keys still score).
final class ReviewTextView: NSTextView {
    var storageKeeper: NSTextStorage?
    var onReadOnlyKey: ((NSEvent) -> Void)?

    override func keyDown(with e: NSEvent) {
        let nav: Set<UInt16> = [115, 116, 119, 121, 123, 124, 125, 126]
        if !isEditable, e.modifierFlags.intersection([.command, .control]).isEmpty, !nav.contains(e.keyCode) {
            onReadOnlyKey?(e)
            return
        }
        super.keyDown(with: e)
    }
}

/// The transcript in an NSTextView: selectable, and editable in Fix text and Suggest, where every
/// edit goes through `actions.edit` (in Suggest, it becomes corrections; the text never changes directly).
struct TranscriptTextView: NSViewRepresentable {
    let display: TranscriptDisplay
    let editable: Bool
    let actions: TranscriptActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ReviewTextView {
        // TextKit 1, laid out exactly like TranscriptLayout.
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        let tv = ReviewTextView(frame: .zero, textContainer: container)
        tv.storageKeeper = storage
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = true
        tv.allowsUndo = false
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.insertionPointColor = NSColor(Theme.accent)
        tv.selectedTextAttributes = [.backgroundColor: NSColor(Theme.accent).withAlphaComponent(0.28)]
        storage.setAttributedString(display.text)
        tv.delegate = context.coordinator
        tv.setAccessibilityLabel("The answer as text")
        tv.onReadOnlyKey = { [weak tv, weak coordinator = context.coordinator] e in
            guard let tv, let coordinator else { return }
            tv.window?.makeFirstResponder(nil)
            coordinator.parent.actions.handOff()
            // Then let the grader have the key (a score, say), once it has the focus.
            guard e.keyCode != 53 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NSApp.postEvent(e, atStart: true) }
        }
        return tv
    }

    func updateNSView(_ tv: ReviewTextView, context: Context) {
        context.coordinator.parent = self
        if tv.isEditable != editable { tv.isEditable = editable }
        guard let storage = tv.textStorage, !storage.isEqual(to: display.text) else { return }
        let sel = tv.selectedRange()
        // A new look for the same text (a note made active, say): not the teacher moving the caret.
        context.coordinator.quiet = true
        storage.setAttributedString(display.text)
        tv.setSelectedRange(NSRange(location: min(sel.location, storage.length), length: min(sel.length, max(0, storage.length - sel.location))))
        context.coordinator.quiet = false
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReviewTextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 600
        let size = (display.text.length > 0 ? display.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil)?.pointSize ?? 19
        return CGSize(width: w, height: TranscriptLayout(display.text, width: w, size: size).height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TranscriptTextView
        /// Updating the text from SwiftUI: selection changes aren't the teacher's.
        var quiet = false
        init(_ p: TranscriptTextView) { parent = p }

        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
            guard parent.editable, let s else { return false }
            let sel = tv.selectedRange()
            let forward = s.isEmpty && sel.length == 0 && range.length > 0 && range.location == sel.location
            guard let out = parent.actions.edit(range, s, forward) else { return false }
            tv.textStorage?.setAttributedString(out.text)
            tv.setSelectedRange(NSRange(location: min(out.caret, out.text.length), length: 0))
            tv.scrollRangeToVisible(tv.selectedRange())
            return false
        }

        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) || sel == #selector(NSTextView.complete(_:))
                || sel == #selector(NSResponder.insertNewline(_:)) || sel == #selector(NSResponder.insertTab(_:)) {
                tv.window?.makeFirstResponder(nil)
                parent.actions.handOff()
                return true
            }
            return false
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard !quiet, let tv = n.object as? NSTextView, let storage = tv.textStorage else { return }
            let r = tv.selectedRange(), select = parent.actions.select
            let id = r.length == 0 ? TranscriptDisplay.note(in: storage, at: r.location) : nil
            DispatchQueue.main.async { select(r, id) }
        }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            guard view.selectedRange().length > 0 else { return menu }
            let c = NSMenuItem(title: "Comment…", action: #selector(comment), keyEquivalent: "")
            c.target = self
            menu.insertItem(c, at: 0)
            menu.insertItem(.separator(), at: 1)
            return menu
        }

        @objc func comment() { parent.actions.comment() }
    }
}
#else
/// A text view that hands Esc back to the grader.
final class ReviewTextView: UITextView {
    var storageKeeper: NSTextStorage?
    var onEscape: (() -> Void)?
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }
    @objc func escape() { onEscape?() }
}

/// The transcript in a UITextView: selectable, and editable in Fix text and Suggest, where every
/// edit goes through `actions.edit`.
struct TranscriptTextView: UIViewRepresentable {
    let display: TranscriptDisplay
    let editable: Bool
    let actions: TranscriptActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ReviewTextView {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        let tv = ReviewTextView(frame: .zero, textContainer: container)
        tv.storageKeeper = storage
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.autocorrectionType = .no
        tv.spellCheckingType = .no
        tv.smartDashesType = .no
        tv.tintColor = UIColor(Theme.accent)
        tv.attributedText = display.text
        tv.delegate = context.coordinator
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.accessibilityLabel = "The answer as text"
        tv.onEscape = { [weak tv, weak coordinator = context.coordinator] in
            tv?.resignFirstResponder()
            coordinator?.parent.actions.handOff()
        }
        return tv
    }

    func updateUIView(_ tv: ReviewTextView, context: Context) {
        context.coordinator.parent = self
        if tv.isEditable != editable { tv.isEditable = editable }
        guard !tv.attributedText.isEqual(to: display.text) else { return }
        let sel = tv.selectedRange
        context.coordinator.quiet = true
        tv.attributedText = display.text
        let len = display.text.length
        tv.selectedRange = NSRange(location: min(sel.location, len), length: min(sel.length, max(0, len - sel.location)))
        context.coordinator.quiet = false
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReviewTextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 600
        let size = (display.text.length > 0 ? display.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil)?.pointSize ?? 19
        return CGSize(width: w, height: TranscriptLayout(display.text, width: w, size: size).height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TranscriptTextView
        /// Updating the text from SwiftUI: selection changes aren't the teacher's.
        var quiet = false
        init(_ p: TranscriptTextView) { parent = p }

        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText s: String) -> Bool {
            guard parent.editable else { return false }
            if s == "\n" {
                tv.resignFirstResponder()
                parent.actions.handOff()
                return false
            }
            let sel = tv.selectedRange
            let forward = s.isEmpty && sel.length == 0 && range.length > 0 && range.location == sel.location
            guard let out = parent.actions.edit(range, s, forward) else { return false }
            tv.attributedText = out.text
            tv.selectedRange = NSRange(location: min(out.caret, out.text.length), length: 0)
            return false
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            guard !quiet else { return }
            let r = tv.selectedRange, select = parent.actions.select
            let id = r.length == 0 ? TranscriptDisplay.note(in: tv.attributedText, at: r.location) : nil
            DispatchQueue.main.async { select(r, id) }
        }

        func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0 else { return nil }
            let mine = [UIAction(title: "Comment", image: UIImage(systemName: "plus.bubble")) { [weak self] _ in self?.parent.actions.comment() }]
            return UIMenu(children: mine + suggestedActions)
        }
    }
}
#endif

// MARK: - The margin

/// A comment being written: new on the selected words, or an edit of one.
struct NoteComposer: Equatable {
    /// Editing this comment; nil for a new one.
    var noteId: UUID?
    /// The words, in transcript offsets.
    var range: NSRange
    var text: String
}

/// Places margin cards level with their words, pushed down (or, above the active one, up) so they
/// never overlap, like the comments beside a shared document.
enum MarginLayout {
    struct Slot: Equatable {
        var id: String
        var anchor: CGFloat
        var height: CGFloat
    }

    /// Each card's top. The pinned card (the active one) sits exactly at its words.
    static func place(_ slots: [Slot], pinned: String?, gap: CGFloat = 8) -> [String: CGFloat] {
        let s = slots.sorted { $0.anchor < $1.anchor }
        guard !s.isEmpty else { return [:] }
        var y = s.map(\.anchor)
        let p = pinned.flatMap { id in s.firstIndex { $0.id == id } }
        func down(from start: Int) {
            var i = max(1, start)
            while i < s.count {
                y[i] = max(s[i].anchor, y[i - 1] + s[i - 1].height + gap)
                i += 1
            }
        }
        if let p {
            down(from: p + 1)
            if p > 0 { for i in stride(from: p - 1, through: 0, by: -1) { y[i] = min(s[i].anchor, y[i + 1] - s[i].height - gap) } }
            if y[0] < 0 {  // No room above: stack from the top after all.
                y[0] = max(0, s[0].anchor)
                down(from: 1)
            }
        } else {
            y[0] = max(0, y[0])
            down(from: 1)
        }
        return Dictionary(uniqueKeysWithValues: zip(s.map(\.id), y))
    }
}

/// The answer as a page with its margin: the text view, the comment and suggestion cards level with
/// their words (or under the text when `stacked`), the floating "Add comment" button, and the
/// comment being written.
struct TranscriptDocument: View {
    let transcript: String
    let notes: [AnswerNote]
    let mode: TranscriptMode
    let size: CGFloat
    let stacked: Bool
    @Binding var activeNote: UUID?
    /// The selected words, in shown offsets.
    @Binding var selection: NSRange
    @Binding var composer: NoteComposer?
    var composing: FocusState<Bool>.Binding
    var edit: (_ range: NSRange, _ replacement: String, _ forward: Bool) -> (text: NSAttributedString, caret: Int)?
    var startComment: () -> Void
    var saveComment: () -> Void
    var cancelComment: () -> Void
    var deleteNote: (UUID) -> Void
    var handOff: () -> Void
    /// Fixed size and no scroll view, for drawing it offscreen.
    var still = false

    @State private var textFrame = CGRect.zero
    @State private var pageFrame = CGRect.zero
    @State private var marginFrame = CGRect.zero
    @State private var heights: [String: CGFloat] = [:]
    @State private var hovered: UUID?

    static let marginWidth: CGFloat = 248
    private static let composerId = "composer"

    var body: some View {
        let display = TranscriptDisplay(transcript: transcript, notes: notes, active: composer?.noteId ?? activeNote, mode: mode, size: size,
                                        pending: composer?.noteId == nil ? composer?.range : nil)
        let layout = TranscriptLayout(display.text, width: textFrame.width, size: size)
        if still {
            content(display, layout)
        } else {
            ScrollViewReader { proxy in
                ScrollView { content(display, layout) }
                    .onChange(of: composer?.noteId) { if stacked, composer != nil { withAnimation { proxy.scrollTo(Self.composerId, anchor: .center) } } }
                    .onChange(of: composer == nil) { if stacked, composer != nil { withAnimation { proxy.scrollTo(Self.composerId, anchor: .center) } } }
                    .onChange(of: activeNote) {
                        if stacked, let id = activeNote, composer == nil { withAnimation { proxy.scrollTo(id.uuidString, anchor: .center) } }
                    }
            }
        }
    }

    @ViewBuilder private func content(_ display: TranscriptDisplay, _ layout: TranscriptLayout) -> some View {
        if stacked {
            VStack(alignment: .leading, spacing: 12) {
                page(display, layout, floatingButton: true)
                stackedMargin(display)
            }
            .coordinateSpace(.named("doc"))
            .padding(12)
        } else {
            HStack(alignment: .top, spacing: 16) {
                page(display, layout, floatingButton: false)
                    .frame(maxWidth: 680)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { pageFrame = $0 }
                margin(display, layout)
                    .frame(width: Self.marginWidth, alignment: .topLeading)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { marginFrame = $0 }
            }
            .overlay(alignment: .topLeading) { connector(display, layout) }
            .coordinateSpace(.named("doc"))
            .padding(16)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Page

    private func page(_ display: TranscriptDisplay, _ layout: TranscriptLayout, floatingButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: mode == .fix ? mode.symbol : "text.viewfinder")
                Text(mode == .fix ? mode.hint : "Read from the handwriting. Check it against the scan.")
                    .lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: 11)).foregroundStyle(mode == .fix ? Theme.wrong : Theme.textFaint)
            TranscriptTextView(display: display, editable: mode != .view, actions: TranscriptActions(
                select: { r, id in
                    selection = r
                    if r.length == 0 { activeNote = id }
                },
                edit: edit,
                comment: startComment,
                handOff: handOff))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { textFrame = $0 }
                .overlay(alignment: .topTrailing) {
                    if floatingButton, showAddButton, let r = layout.rects(selection).first {
                        addButton.offset(x: 6, y: max(0, r.minY - 2))
                    }
                }
        }
        .padding(.horizontal, stacked ? 18 : 28).padding(.vertical, stacked ? 16 : 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(mode == .fix ? Theme.wrong.opacity(0.5) : Theme.line))
    }

    private var showAddButton: Bool { selection.length > 0 && composer == nil }

    private var addButton: some View {
        Button(action: startComment) {
            Image(systemName: "plus.bubble")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.window))
                .overlay(Circle().strokeBorder(Theme.accentLine))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Add comment (⌥⌘M)")
        .accessibilityLabel("Add comment")
    }

    // MARK: Margin beside the text

    /// Where a note's words start, in margin coordinates.
    private func anchor(_ r: NSRange?, _ layout: TranscriptLayout) -> CGFloat? {
        guard let r, let rect = layout.rects(r).first else { return nil }
        return textFrame.minY - marginFrame.minY + rect.minY
    }

    private func slots(_ display: TranscriptDisplay, _ layout: TranscriptLayout) -> [MarginLayout.Slot] {
        var out = [MarginLayout.Slot]()
        for n in notes where n.id != composer?.noteId {
            guard let r = display.range(of: n), let y = anchor(r, layout) else { continue }
            out.append(.init(id: n.id.uuidString, anchor: y, height: heights[n.id.uuidString] ?? 64))
        }
        if let c = composer {
            let a = display.toDisplay(c.range.location, end: false)
            if let y = anchor(NSRange(location: a, length: max(0, display.toDisplay(c.range.location + c.range.length, end: true) - a)), layout) {
                out.append(.init(id: Self.composerId, anchor: y, height: heights[Self.composerId] ?? 120))
            }
        }
        return out
    }

    private func pinned() -> String? { composer != nil ? Self.composerId : activeNote?.uuidString }

    private func margin(_ display: TranscriptDisplay, _ layout: TranscriptLayout) -> some View {
        let s = slots(display, layout)
        let tops = MarginLayout.place(s, pinned: pinned())
        let byId = Dictionary(uniqueKeysWithValues: notes.map { ($0.id.uuidString, $0) })
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: Self.marginWidth, height: 1)
            ForEach(s, id: \.id) { slot in
                Group {
                    if slot.id == Self.composerId {
                        composerCard
                    } else if let n = byId[slot.id] {
                        card(n)
                    }
                }
                .frame(width: Self.marginWidth - 12, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[slot.id] = $0 }
                .padding(.leading, 12)
                .alignmentGuide(.top) { _ in -(tops[slot.id] ?? slot.anchor) }
            }
            if showAddButton, let y = anchor(selection, layout) {
                // Straddling the page's edge, level with the selection, like a shared document's.
                addButton.offset(x: -24).alignmentGuide(.top) { _ in -y }
            }
            if notes.isEmpty, composer == nil, selection.length == 0 {
                Text(mode.hint)
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.marginWidth - 12, alignment: .leading)
                    .padding(.leading, 12)
                    .padding(.top, 2)
                    .alignmentGuide(.top) { _ in -max(0, textFrame.minY - marginFrame.minY) }
            }
        }
        .animation(still ? nil : .snappy(duration: 0.2), value: tops)
    }

    /// A thin line from the page edge to the active card, level with its words.
    @ViewBuilder private func connector(_ display: TranscriptDisplay, _ layout: TranscriptLayout) -> some View {
        let id = pinned()
        let s = slots(display, layout)
        if let id, let slot = s.first(where: { $0.id == id }) {
            let tops = MarginLayout.place(s, pinned: id)
            let y1 = marginFrame.minY + slot.anchor + min(14, slot.height / 2)
            let y2 = marginFrame.minY + (tops[id] ?? slot.anchor) + 14
            Path { p in
                p.move(to: CGPoint(x: pageFrame.maxX, y: y1))
                p.addLine(to: CGPoint(x: marginFrame.minX + 12, y: y2))
            }
            .stroke(id == Self.composerId || notes.first(where: { $0.id.uuidString == id })?.kind == .comment ? NoteColors.highlightActive : Theme.accentLine,
                    lineWidth: 1.5)
            .allowsHitTesting(false)
        }
    }

    // MARK: Margin under the text

    private func stackedMargin(_ display: TranscriptDisplay) -> some View {
        let ordered = notes.sorted { ($0.location, $0.length) < ($1.location, $1.length) }
        return VStack(alignment: .leading, spacing: 8) {
            if composer?.noteId == nil, composer != nil { composerCard.id(Self.composerId) }
            ForEach(ordered) { n in
                if composer?.noteId == n.id { composerCard.id(Self.composerId) } else { card(n).id(n.id.uuidString) }
            }
            if notes.isEmpty && composer == nil {
                Text(mode.hint).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Cards

    private func card(_ n: AnswerNote) -> some View {
        let active = activeNote == n.id
        let showActions = active || hovered == n.id
        return VStack(alignment: .leading, spacing: 6) {
            if n.kind == .comment {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "text.bubble.fill").font(.system(size: 10)).foregroundStyle(Theme.textFaint)
                    Text("“\(n.quote(in: transcript))”").font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
                    Spacer(minLength: 0)
                    if showActions {
                        iconButton("checkmark", "Resolve (removes the comment)") { deleteNote(n.id) }
                    }
                }
                Text(n.text).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                if showActions {
                    HStack(spacing: 12) {
                        Button("Edit") { activeNote = n.id; composer = NoteComposer(noteId: n.id, range: NSRange(location: n.location, length: n.length), text: n.text); composing.wrappedValue = true }
                        Button("Delete") { deleteNote(n.id) }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accentText)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "pencil.line").font(.system(size: 10)).foregroundStyle(Theme.accentText)
                    suggestion(n).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if showActions {
                        iconButton("xmark", "Remove this suggestion") { deleteNote(n.id) }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .strokeBorder(active ? (n.kind == .comment ? NoteColors.highlightActive : Theme.accentLine) : Theme.line, lineWidth: active ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { activeNote = active ? nil : n.id }
        .onHover { hovered = $0 ? n.id : (hovered == n.id ? nil : hovered) }
        .contextMenu {
            if n.kind == .comment {
                Button("Edit") { composer = NoteComposer(noteId: n.id, range: NSRange(location: n.location, length: n.length), text: n.text); composing.wrappedValue = true }
                Button("Delete", role: .destructive) { deleteNote(n.id) }
            } else {
                Button("Remove suggestion", role: .destructive) { deleteNote(n.id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: n.kind == .comment ? "Delete" : "Remove suggestion") { deleteNote(n.id) }
    }

    /// "Replace cant with can't" with the words struck and underlined like the text.
    private func suggestion(_ n: AnswerNote) -> Text {
        let from = n.quote(in: transcript).trimmingCharacters(in: .whitespacesAndNewlines)
        let to = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = Text(from).strikethrough(color: Theme.wrong).foregroundStyle(Theme.wrong)
        let new = Text(to).underline(color: Theme.accent).foregroundStyle(Theme.accentText)
        let word = { (s: String) in Text(s).foregroundStyle(Theme.text) }
        if from.isEmpty && to.isEmpty { return word(n.length > 0 ? "Delete a space" : "Add a space") }
        if from.isEmpty { return word("Add ") + new }
        if to.isEmpty { return word("Delete ") + old }
        return word("Replace ") + old + word(" with ") + new
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accentText)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.accentSoft))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var composerCard: some View {
        let c = composer
        let words = c.map { NSRange(location: $0.range.location, length: $0.range.length) }
            .map { AnswerNote(kind: .comment, location: $0.location, length: $0.length, text: "").quote(in: transcript) } ?? ""
        let empty = (c?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble.fill").font(.system(size: 10)).foregroundStyle(Theme.textFaint)
                Text("“\(words)”").font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
            }
            TextField("Add a comment", text: Binding(get: { composer?.text ?? "" }, set: { composer?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...6)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.window))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5))
                .focused(composing)
                .onSubmit(saveComment)
                .onKeyPress(.escape) { cancelComment(); return .handled }
            HStack(spacing: 8) {
                Button(c?.noteId == nil ? "Comment" : "Save", action: saveComment)
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(empty)
                Button("Cancel", action: cancelComment)
                    .buttonStyle(.borderless).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(NoteColors.highlightActive, lineWidth: 2))
    }
}
