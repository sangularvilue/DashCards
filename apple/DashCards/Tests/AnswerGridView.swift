import SwiftUI
import DashCardsCore

/// Every student's answer to a right-or-wrong question, as tiles, across the whole course.
/// Click the wrong ones, then mark the rest right. Handwriting recognition suggests which
/// look right, but nothing is graded without a click. With names showing and several
/// classes, the tiles are grouped by class. The grid is lazy: thumbnails are decoded (small)
/// as they scroll into view, so a hundred or more answers stay quick.
struct AnswerGrid: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let item: TestItem
    let compact: Bool
    var focus: FocusState<GradeByQuestionView.Focus?>.Binding
    @Binding var studentId: UUID?
    let say: (GradeToast) -> Void
    /// Once every answer is marked: the next question, or the results.
    let finish: FinishAction
    let showPaper: (Enrollment) -> Void
    let oneAtATime: () -> Void

    @State private var columns = 3
    @State private var commentFor: Enrollment?
    private var reader: AnswerReader { .shared }

    struct Tile {
        let e: Enrollment
        let r: ItemResponse?
        /// The scanned answer, if it's on this device.
        let url: URL?
        var graded: Bool { r?.points != nil }
    }

    private var accepted: [String] {
        item.acceptedAnswers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        let tiles = makeTiles()
        let auto = tiles.filter { $0.r?.autoGraded == true }.count
        VStack(spacing: 0) {
            topBar(tiles)
            if auto > 0 {
                Label("DashCards marked \(auto) right from the handwriting. Check the rest; click any to change it.", systemImage: "wand.and.stars")
                    .font(.system(size: 12)).foregroundStyle(Theme.textMuted).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
            Divider().overlay(Theme.line)
            GeometryReader { geo in
                let cols = max(1, min(4, Int((geo.size.width - 32 + 12) / 272)))
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: cols), alignment: .leading, spacing: 12) {
                            ForEach(sections(tiles), id: \.id) { sec in
                                Section {
                                    ForEach(sec.tiles, id: \.e.id) { t in
                                        tile(t).id(t.e.id)
                                    }
                                } header: {
                                    if let title = sec.title {
                                        HStack(spacing: 8) {
                                            SectionLabel(title)
                                            Text(sec.summary).font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit()
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.top, sec.id == tiles.first?.e.classId ? 0 : 10)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: studentId) { _, id in
                        if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                    }
                }
                .onAppear { columns = cols }
                .onChange(of: cols) { _, c in columns = c }
            }
        }
        .focusable()
        .focused(focus, equals: .grader)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { handle($0, tiles) }
        .task(id: item.id) {
            // Answers not read yet go to the front of the handwriting queue (fill-ins that clearly
            // read as the key are marked right as they're read).
            Transcriber.shared.prioritize(test: ctx.test.id, item: item.id, first: nil, store: store)
        }
        .sheet(item: $commentFor) { e in CommentSheet(ctx: ctx, item: item, student: e) }
        .onAppear {
            if !tiles.contains(where: { $0.e.id == studentId }) { studentId = tiles.first?.e.id }
            focus.wrappedValue = .grader
        }
    }

    private func makeTiles() -> [Tile] {
        let lib = store.library
        return ctx.students(on: item.id).map { e in
            let r = ctx.response(e.id, item.id, in: lib)
            let url = r?.image.map(TestScanStore.url(for:)).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            return Tile(e: e, r: r, url: url)
        }
    }

    private func suggestion(_ t: Tile) -> AnswerSuggestion? {
        reader.suggestion(for: t.r, accepted: accepted)
    }

    private struct TileSection { let id: UUID; let title: String?; let summary: String; let tiles: [Tile] }

    /// One section, or (names showing, several classes) one per class, in the grading order.
    private func sections(_ tiles: [Tile]) -> [TileSection] {
        guard !ctx.anonymous, ctx.multiClass else { return [TileSection(id: ctx.test.id, title: nil, summary: "", tiles: tiles)] }
        var out = [TileSection]()
        for t in tiles {
            if let last = out.last, last.id == t.e.classId {
                out[out.count - 1] = TileSection(id: last.id, title: last.title, summary: "", tiles: last.tiles + [t])
            } else {
                out.append(TileSection(id: t.e.classId, title: ctx.className(t.e.classId), summary: "", tiles: [t]))
            }
        }
        return out.map { s in
            let done = s.tiles.filter(\.graded).count
            return TileSection(id: s.id, title: s.title, summary: "\(done) of \(s.tiles.count) marked", tiles: s.tiles)
        }
    }

    // MARK: The bar

    @ViewBuilder private func topBar(_ tiles: [Tile]) -> some View {
        let rest = tiles.filter { !$0.graded && $0.url != nil }
        let ungraded = tiles.filter { !$0.graded && $0.r?.image != nil }
        let suggested = ungraded.filter { if case .looksRight = suggestion($0) { true } else { false } }
        let reading = rest.contains { t in t.r?.image.map { Transcriber.shared.reading.contains($0) } ?? false }
        let lead = Group {
            if !rest.isEmpty {
                HStack(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        Text("Click the ones that are wrong, then")
                        Text("Click the wrong ones, then")
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .font(.system(size: 13)).foregroundStyle(Theme.textMuted).lineLimit(1)
                    Button("Mark the rest right") { markRestRight(tiles) }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                        .fixedSize()
                        .help("Full marks for the \(rest.count) answer\(rest.count == 1 ? "" : "s") you haven't clicked (Return)")
                }
            } else if ungraded.isEmpty {
                Button(finish.label, action: finish.action)
                    .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
                    .help("Return")
            } else {
                Text("Click an answer to mark it").font(.system(size: 13)).foregroundStyle(Theme.textMuted).lineLimit(1).fixedSize()
            }
        }
        let trail = HStack(spacing: 8) {
            if reading {
                ProgressView().controlSize(.small).help("Reading the handwriting…")
            }
            if !suggested.isEmpty {
                Button { accept(suggested) } label: {
                    Label("Accept \(suggested.count) suggestion\(suggested.count == 1 ? "" : "s")", systemImage: "wand.and.stars")
                        .lineLimit(1)
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
                .help("Mark right the answers that read like the key")
            }
            moreMenu
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { lead; Spacer(minLength: 8); trail }
            VStack(alignment: .leading, spacing: 8) {
                lead
                HStack { Spacer(minLength: 0); trail }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.window)
    }

    private var moreMenu: some View {
        Menu {
            Button("Grade one at a time, as text", action: oneAtATime)
            if let s = ctx.students.first(where: { $0.id == studentId }) {
                Button("Show \(ctx.label(s, on: item.id))'s paper") { showPaper(s) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(Theme.textMuted)
        .help("More")
        .accessibilityLabel("More")
    }

    // MARK: A tile

    private enum Mark { case none, right, wrong, part(Double) }

    private func mark(_ r: ItemResponse?) -> Mark {
        guard let p = r?.points else { return .none }
        if p <= 0.001 { return .wrong }
        if p >= item.points - 0.001 { return .right }
        return .part(p)
    }

    private func tile(_ t: Tile) -> some View {
        let m = mark(t.r)
        let s = suggestion(t)
        let focused = t.e.id == studentId
        let border: Color = switch m {
        case .right: Theme.right
        case .wrong: Theme.wrong
        case .part: Theme.accent
        case .none: Theme.lineStrong
        }
        let suggestedRight: Bool = if case .none = m, case .looksRight = s { true } else { false }
        return Button { toggle(t) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let url = t.url {
                            AnswerThumb(url: url)
                        } else {
                            Text(t.r?.image != nil ? "Scan is on another device" : "Not scanned")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Theme.canvas)
                        }
                    }
                    .frame(height: item.kind == .fillInBlank ? 84 : 140)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    badge(m).padding(5)
                }
                HStack(spacing: 6) {
                    Text(ctx.label(t.e, on: item.id)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
                        .lineLimit(1).fixedSize()
                    if t.r?.flagged == true {
                        Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(Theme.wrong).accessibilityLabel("Flagged")
                    }
                    if t.r?.comment?.isEmpty == false {
                        Image(systemName: "text.bubble").font(.system(size: 10)).foregroundStyle(Theme.textFaint).accessibilityLabel("Has a comment")
                    }
                    if let text = readText(s) {
                        Text("“\(text)”").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                            .lineLimit(1).truncationMode(.tail)
                            .help("What the handwriting reads as")
                    }
                    Spacer(minLength: 4)
                    if case .none = m, let s {
                        hint(s).fixedSize()
                    } else if case .right = m, t.r?.autoGraded == true {
                        Text("Marked right by DashCards").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.right)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(suggestedRight ? Theme.right.opacity(0.06) : Theme.window))
            .overlay {
                if case .none = m {
                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                        .strokeBorder(t.url == nil ? Theme.lineStrong : Theme.line, style: StrokeStyle(lineWidth: 1, dash: t.url == nil ? [4, 3] : []))
                } else {
                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(border, lineWidth: 2)
                }
            }
            .overlay {
                if focused && focus.wrappedValue == .grader {
                    RoundedRectangle(cornerRadius: Theme.Radius.tile + 3, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.55), lineWidth: 2).padding(-4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Reason / feedback…", systemImage: "text.bubble") { commentFor = t.e }
            Button(t.r?.flagged == true ? "Remove the flag" : "Flag for a second look", systemImage: "flag") {
                store.edit(ctx, t.e.id, item.id) { $0.flagged.toggle() }
            }
            Button("Show the paper", systemImage: "doc.text.magnifyingglass") { showPaper(t.e) }
            if t.graded {
                Divider()
                Button("Clear the mark", systemImage: "arrow.uturn.backward") { store.edit(ctx, t.e.id, item.id) { $0.points = nil } }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(t, m, s))
        .accessibilityHint("Toggles right and wrong")
    }

    @ViewBuilder private func badge(_ m: Mark) -> some View {
        switch m {
        case .right: symbol("checkmark", Theme.right)
        case .wrong: symbol("xmark", Theme.wrong)
        case .part(let p):
            Text("\(pointsLabel(p))/\(pointsLabel(item.points))").font(.system(size: 11, weight: .bold)).monospacedDigit()
                .foregroundStyle(.white).padding(.horizontal, 6).frame(height: 20)
                .background(Capsule().fill(Theme.accent))
        case .none: EmptyView()
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
            .frame(width: 22, height: 22).background(Circle().fill(color))
    }

    @ViewBuilder private func hint(_ s: AnswerSuggestion) -> some View {
        switch s {
        case .looksRight: Text("Looks right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.right)
        case .check: Text("Check").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.wrong)
        }
    }

    private func readText(_ s: AnswerSuggestion?) -> String? {
        switch s {
        case .looksRight(let t), .check(let t): t
        case nil: nil
        }
    }

    private func accessibilityText(_ t: Tile, _ m: Mark, _ s: AnswerSuggestion?) -> String {
        var parts = [ctx.label(t.e, on: item.id)]
        switch m {
        case .right: parts.append("marked right")
        case .wrong: parts.append("marked wrong")
        case .part(let p): parts.append(pointsPhrase(p))
        case .none: parts.append(t.url == nil ? "not scanned" : "not marked")
        }
        if let text = readText(s) { parts.append("reads as \(text)") }
        if case .looksRight = s, case .none = m { parts.append("looks right") }
        return parts.joined(separator: ", ")
    }

    // MARK: Grading

    /// Unmarked or right → wrong; wrong → right.
    private func toggle(_ t: Tile) {
        studentId = t.e.id
        focus.wrappedValue = .grader
        let wrongNow: Bool = if case .wrong = mark(t.r) { true } else { false }
        set(t.e.id, right: wrongNow)
    }

    private func set(_ e: UUID, right: Bool) {
        let full = item.points
        store.edit(ctx, e, item.id) { $0.points = right ? full : 0 }
    }

    private func set(_ ids: [UUID], right: Bool) {
        let full = item.points
        store.edit(ctx, ids, item.id) { $0.points = right ? full : 0 }
    }

    private func markRestRight(_ tiles: [Tile]) {
        let ids = tiles.filter { !$0.graded && $0.url != nil }.map(\.e.id)
        markRight(ids, saying: "Marked \(ids.count) right")
    }

    private func accept(_ suggested: [Tile]) {
        let ids = suggested.map(\.e.id)
        markRight(ids, saying: "Accepted \(ids.count) suggestion\(ids.count == 1 ? "" : "s")")
    }

    private func markRight(_ ids: [UUID], saying text: String) {
        guard !ids.isEmpty else { return }
        // One change for all of them, however many: one save, one sync.
        set(ids, right: true)
        let store = store, ctx = ctx, item = item
        say(GradeToast(text: text, undo: {
            store.edit(ctx, ids, item.id) { $0.points = nil }
        }))
    }

    // MARK: Keyboard

    private func handle(_ press: KeyPress, _ tiles: [Tile]) -> KeyPress.Result {
        guard focus.wrappedValue == .grader, !tiles.isEmpty else { return .ignored }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        let i = tiles.firstIndex { $0.e.id == studentId } ?? 0
        func move(_ by: Int) { studentId = tiles[min(max(0, i + by), tiles.count - 1)].e.id }
        switch press.key {
        case .leftArrow: move(-1); return .handled
        case .rightArrow: move(1); return .handled
        case .upArrow: move(-columns); return .handled
        case .downArrow: move(columns); return .handled
        case .space: toggle(tiles[i]); return .handled
        case .return:
            if tiles.contains(where: { !$0.graded && $0.url != nil }) { markRestRight(tiles) } else if !tiles.contains(where: { !$0.graded && $0.r?.image != nil }) { finish.action() }
            return .handled
        default: break
        }
        switch press.characters.lowercased() {
        case "1", "0":
            set(tiles[i].e.id, right: press.characters == "1")
            // On to the next answer still waiting. After the last, the bar's button says what's next.
            let waiting = tiles.indices.filter { $0 != i && !tiles[$0].graded && tiles[$0].url != nil }
            if let next = waiting.first(where: { $0 > i }) ?? waiting.first {
                studentId = tiles[next].e.id
            }
        case "c": commentFor = tiles[i].e
        case "l": store.edit(ctx, tiles[i].e.id, item.id) { $0.flagged.toggle() }
        default: return .ignored
        }
        return .handled
    }
}
