import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// The lesson's order along the bottom of the editor: a thumbnail per slide, a small card per
/// question or quiz, a "+" between every pair (and at both ends) to insert there.
/// Drag to reorder; ←/→ move the selection, ⌫ deletes (⌘Z puts it back).
struct LessonTimeline<InsertMenu: View>: View {
    let lesson: Lesson
    let quizzes: [UUID: QuestionSet]
    @Binding var selection: UUID?
    let edits: LessonEdits
    var focus: FocusState<LessonEditorFocus?>.Binding
    var compact = false
    /// The insert menu's items for a position (0 = before the first item).
    @ViewBuilder let insertMenu: (Int) -> InsertMenu
    let onDelete: (UUID) -> Void
    let onDuplicate: (UUID) -> Void

    @State private var dragging: UUID?
    @State private var beforeDrag: Lesson?

    private var thumbH: CGFloat { compact ? 54 : 72 }
    private var thumbW: CGFloat { thumbH * 16 / 9 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 0) {
                    plus(at: 0)
                    ForEach(Array(lesson.items.enumerated()), id: \.element.id) { i, item in
                        tile(item, index: i).id(item.id)
                        plus(at: i + 1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, compact ? 10 : 16)
                .padding(.bottom, compact ? 8 : 12)
            }
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
        .overlay {
            if lesson.items.isEmpty {
                Text("Nothing here yet: use + or Insert to add slides from a PDF, a quiz or a question.")
                    .font(.system(size: 13)).foregroundStyle(Theme.textFaint)
                    .padding(.leading, 60)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.canvas)
        .focusable()
        .focused(focus, equals: .timeline)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow], phases: .down) { press in
            // ⌥← moves the selected item one place left; ← just moves the selection.
            if press.modifiers.contains(.option), let s = selection { edits.change("Move") { $0.nudge(s, by: -1) }; return .handled }
            step(-1); return .handled
        }
        .onKeyPress(keys: [.rightArrow], phases: .down) { press in
            if press.modifiers.contains(.option), let s = selection { edits.change("Move") { $0.nudge(s, by: 1) }; return .handled }
            step(1); return .handled
        }
        .onKeyPress(.delete) { deleteSelected(); return .handled }
        .onKeyPress(.deleteForward) { deleteSelected(); return .handled }
        .onDrop(of: [.text], isTargeted: nil) { _ in finishDrag(); return true }
    }

    // MARK: Pieces

    private func plus(at index: Int) -> some View {
        Menu { insertMenu(index) } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.textMuted)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.window))
                .overlay(Circle().strokeBorder(Theme.lineStrong))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Insert here")
        .accessibilityLabel(index == 0 ? "Insert at the start" : index == lesson.items.count ? "Insert at the end" : "Insert after item \(index)")
        .frame(width: 34, height: thumbH)
    }

    private func tile(_ item: LessonItem, index: Int) -> some View {
        let selected = selection == item.id
        return VStack(alignment: .leading, spacing: 6) {
            thumbnail(item)
                .frame(width: thumbW, height: thumbH)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.line))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2.5))
                .opacity(dragging == item.id ? 0.4 : 1)
            caption(item, index: index)
                .frame(width: thumbW, alignment: .leading)
                .padding(.leading, 3)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selection = item.id
            focus.wrappedValue = .timeline
        }
        .onDrag {
            dragging = item.id
            beforeDrag = edits.lesson
            return NSItemProvider(object: item.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: TileDrop(target: item.id, dragging: $dragging, move: move, finish: finishDrag))
        .contextMenu {
            Menu("Insert Before") { insertMenu(index) }
            Menu("Insert After") { insertMenu(index + 1) }
            Divider()
            if item.question != nil { Button("Duplicate") { onDuplicate(item.id) } }
            Button("Move Left") { edits.change("Move") { $0.items.swapAt(index, index - 1) } }.disabled(index == 0)
            Button("Move Right") { edits.change("Move") { $0.items.swapAt(index, index + 1) } }.disabled(index >= lesson.items.count - 1)
            Divider()
            Button("Delete", role: .destructive) { onDelete(item.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func thumbnail(_ item: LessonItem) -> some View {
        switch item {
        case .slide(let s):
            SlideImage(slide: SlideRef(s, lessonId: lesson.id), matte: .black)
        case .question(let q):
            VStack(alignment: .leading, spacing: 4) {
                Text(q.text.isEmpty ? "Untitled question" : q.text)
                    .font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                    .foregroundStyle(q.text.isEmpty ? Color(hex: 0x5B6566) : Theme.ink)
                    .lineLimit(compact ? 2 : 3)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    ForEach(q.options.indices, id: \.self) { k in
                        LetterTile(letter: q.letter(k), size: compact ? 11 : 14, fill: q.correct == k ? Theme.right : Theme.ink)
                    }
                }
            }
            .padding(compact ? 6 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        case .quiz(_, let setId):
            let set = quizzes[setId]
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: "list.bullet.rectangle").font(.system(size: compact ? 11 : 13)).foregroundStyle(Theme.accentText)
                Spacer(minLength: 0)
                Text(set?.name ?? "Deleted quiz").font(.system(size: compact ? 10 : 12, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(set.map { "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")" } ?? "skipped")
                    .font(.system(size: compact ? 9 : 10)).foregroundStyle(set == nil ? Theme.wrong : Theme.textMuted)
            }
            .padding(compact ? 6 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.accentSoft)
        }
    }

    @ViewBuilder
    private func caption(_ item: LessonItem, index: Int) -> some View {
        switch item {
        case .slide(let s):
            let n = lesson.items.prefix(index + 1).filter { $0.slide != nil }.count
            HStack(spacing: 4) {
                Text("\(n)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.textMuted)
                Text(s.title ?? "Slide").font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
                if s.notes != nil { Image(systemName: "text.alignleft").font(.system(size: 9)).foregroundStyle(Theme.textFaint).accessibilityLabel("has notes") }
            }
        case .question(let q):
            kindLabel(q.lessonKind.uppercased(), color: q.correct == nil ? Theme.textMuted : q.isUngradedCheck ? Theme.wrong : Theme.text)
        case .quiz:
            kindLabel("QUIZ", color: Theme.accentText)
        }
    }

    private func kindLabel(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold)).tracking(0.5).foregroundStyle(color).lineLimit(1)
    }

    // MARK: Keys and dragging

    private func step(_ d: Int) {
        let ids = lesson.items.map(\.id)
        guard !ids.isEmpty else { return }
        let i = selection.flatMap { ids.firstIndex(of: $0) } ?? (d > 0 ? -1 : ids.count)
        selection = ids[min(max(0, i + d), ids.count - 1)]
    }

    private func deleteSelected() {
        if let s = selection { onDelete(s) }
    }

    private func move(_ id: UUID, onto target: UUID) {
        edits.update { l in
            guard let from = l.items.firstIndex(where: { $0.id == id }), let to = l.items.firstIndex(where: { $0.id == target }) else { return }
            l.items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    private func finishDrag() {
        if let beforeDrag { edits.registerUndo(restoring: beforeDrag, name: "Move") }
        if let dragging { selection = dragging }
        dragging = nil
        beforeDrag = nil
    }
}

/// Live reordering: the dragged item moves into place as it passes over the others.
private struct TileDrop: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?
    let move: (UUID, UUID) -> Void
    let finish: () -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target else { return }
        withAnimation(.easeOut(duration: 0.18)) { move(d, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        finish()
        return true
    }
}
