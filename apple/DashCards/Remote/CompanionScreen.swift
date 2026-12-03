import SwiftUI
import DashCardsCore

/// What the companion screen's buttons do (BeCameraView sends them over the link).
struct CompanionActions {
    var advance: () -> Void = {}
    var back: () -> Void = {}
    var callOn: () -> Void = {}
    var setBlank: (Bool) -> Void = { _ in }
    var pointerDown: () -> Void = {}
    var pointerDrag: (CGSize) -> Void = { _ in }
    var pointerUp: () -> Void = {}
}

/// The phone as camera and clicker for a Mac or iPad, once connected: the camera picture (or,
/// hidden, a calm "Reading cards" line on black), the teacher's view of the question or the
/// slide's notes, and big controls for walking the room: hide the camera, the laser pointer,
/// blank the projector, Back and the next step. Plain data in, actions out, so it renders anywhere.
struct CompanionScreen<Preview: View, MenuItems: View>: View {
    let status: HostStatus
    let cardsInView: Int
    var syncSummary: String?
    @Binding var cameraHidden: Bool
    var showTeacherView = true
    let pointing: Bool
    /// The pointer follows a finger dragged on its button, not the phone's motion.
    var touchPointer = false
    let actions: CompanionActions
    @ViewBuilder var preview: Preview
    @ViewBuilder var menu: MenuItems

    @AppStorage("companion.notesOpen") private var notesOpen = true

    private var companion: CompanionInfo? { status.companion }
    private var canPoint: Bool { companion?.features.contains(.pointer) == true }
    private var canBlank: Bool { companion?.features.contains(.blank) == true }
    private var blanked: Bool { companion?.blanked == true }

    var body: some View {
        ZStack(alignment: .top) {
            if cameraHidden {
                // The camera keeps reading; the screen goes dark and quiet to save the battery.
                Color.black.ignoresSafeArea()
            } else {
                preview.ignoresSafeArea()
            }
            VStack(spacing: 10) {
                if cameraHidden { CalmReadingStatus(status: status, cardsInView: cardsInView) } else { banner }
                Spacer(minLength: 0)
                middle
                tools
                if !status.button.isEmpty {
                    VStack(spacing: 6) {
                        PhoneClickerButtons(title: status.button, canGoBack: status.canGoBack, onAdvance: actions.advance, onBack: actions.back)
                        Text(status.canGoBack ? "or a volume button: one goes on, the other back" : "or press a volume button")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(cameraHidden ? Theme.inkMuted : .white)
                            .shadow(color: .black.opacity(cameraHidden ? 0 : 0.6), radius: 3)
                    }
                }
            }
            .padding(16)
        }
        .environment(\.colorScheme, cameraHidden ? .dark : colorScheme)
        // A tap you can feel: each card that counts, each change of step, the pointer going on.
        // (Settings ▸ Companion phone can turn the taps off.)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: status.answered) { old, new in haptics && new > old }
        .sensoryFeedback(.success, trigger: status.teacher?.phase) { old, new in haptics && old != nil && new != nil && old != new }
        .sensoryFeedback(.selection, trigger: status.caption) { _, _ in haptics }
        .sensoryFeedback(.impact(weight: .medium), trigger: pointing) { _, new in new }
    }

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppSettings.Key.haptics) private var haptics = true

    // MARK: Top

    @ViewBuilder private var banner: some View {
        if status.inSession {
            // The same black Answered card as on the Mac.
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    DashCardsMark(size: 18, inverted: true)
                    Text(status.caption).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkLine).lineLimit(2)
                    Spacer()
                    if status.companion?.blanked == true { BlankTag() }
                    if let ends = companion?.endsAt { CountdownText(endsAt: ends, size: 22) }
                }
                if status.active || status.answered > 0 {
                    (Text("\(status.answered)").foregroundStyle(.white) + Text("/\(status.expected)").foregroundStyle(Theme.inkMuted))
                        .font(Theme.display(56)).monospacedDigit()
                        .accessibilityLabel("\(status.answered) of \(status.expected) answered")
                }
                Text(status.active ? "Sweep slowly across the room. Green cards have counted; yellow ones need another look."
                                   : "\(cardsInView) cards in view.")
                    .font(.system(size: 13)).foregroundStyle(Theme.inkLine)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.ink))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    DashCardsMark(size: 20)
                    Text("Connected").font(.system(size: 16, weight: .semibold))
                }
                Text(status.caption.isEmpty ? "\(cardsInView) cards in view." : status.caption).font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                if let syncSummary {
                    Label(syncSummary, systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        }
    }

    // MARK: Middle: the question, or the slide and its notes

    @ViewBuilder private var middle: some View {
        if status.inSession, showTeacherView {
            if let t = status.teacher, t.phase != .slide, t.phase != .ready {
                PhoneTeacherPanel(view: t, answered: status.answered, expected: status.expected, onCallOn: actions.callOn)
            } else if let c = companion, !(c.now.isEmpty && c.next.isEmpty && c.notes.isEmpty) {
                presenterCard(c)
            }
        }
    }

    private func presenterCard(_ c: CompanionInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !c.now.isEmpty {
                Text(rich: c.now, weight: .semibold).font(.system(size: 17)).lineLimit(2)
            }
            if !c.next.isEmpty {
                HStack(spacing: 6) {
                    Text("NEXT").font(Theme.sectionLabel).tracking(0.44).foregroundStyle(Theme.textFaint)
                    Text(rich: c.next).font(.system(size: 13)).foregroundStyle(Theme.textMuted).lineLimit(1)
                }
            }
            if !c.notes.isEmpty {
                Divider().overlay(Theme.line)
                Button { withAnimation(.easeOut(duration: 0.2)) { notesOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("NOTES").font(Theme.sectionLabel).tracking(0.44).foregroundStyle(Theme.textFaint)
                        Image(systemName: notesOpen ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textFaint)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(notesOpen ? "Hide notes" : "Show notes")
                if notesOpen {
                    // Notes cross the link cut to 300 bytes: a few lines at most, so no scrolling.
                    Text(c.notes).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
    }

    // MARK: Tools: camera, laser, blank, more

    private var tools: some View {
        HStack(spacing: 8) {
            ToolButton(systemImage: cameraHidden ? "eye.slash" : "eye", title: cameraHidden ? "Show camera" : "Hide camera") {
                withAnimation(.easeInOut(duration: 0.25)) { cameraHidden.toggle() }
            }
            .accessibilityHint("The camera keeps reading cards either way.")
            if canPoint {
                LaserButton(pointing: pointing, touch: touchPointer, onDown: actions.pointerDown, onDrag: actions.pointerDrag, onUp: actions.pointerUp)
            } else {
                Spacer(minLength: 0)
            }
            if canBlank {
                ToolButton(systemImage: blanked ? "display" : "rectangle.inset.filled", title: blanked ? "Show screen" : "Blank", selected: blanked) {
                    actions.setBlank(!blanked)
                }
                .accessibilityLabel(blanked ? "Show the projector again" : "Blank the projector")
            }
            #if os(iOS)
            Menu { menu } label: {
                ToolFace(systemImage: "ellipsis", title: "More", selected: false)
            }
            .accessibilityLabel("More")
            #else
            // The companion screen runs on a phone; on a Mac it's only ever drawn (for previews).
            ToolFace(systemImage: "ellipsis", title: "More", selected: false)
            #endif
        }
    }
}

/// While the camera is hidden: the session in one calm line on black, with a small pulse each
/// time a card counts. The camera is still reading underneath.
struct CalmReadingStatus: View {
    let status: HostStatus
    let cardsInView: Int
    @State private var pulse = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DashCardsMark(size: 18, inverted: true)
                Text(status.inSession ? status.caption : "Connected").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkLine).lineLimit(1)
                Spacer()
                if status.companion?.blanked == true { BlankTag() }
                if let ends = status.companion?.endsAt { CountdownText(endsAt: ends, size: 22) }
            }
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Theme.accent, lineWidth: 2)
                        .frame(width: 10, height: 10)
                        .scaleEffect(1 + pulse * 1.8)
                        .opacity(1 - pulse)
                    Circle().fill(status.active ? Theme.accent : Theme.inkMuted).frame(width: 10, height: 10)
                }
                .frame(width: 30, height: 30)
                Text(line).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).monospacedDigit()
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(status.active ? "Camera hidden. It's still reading the cards." : "Camera hidden. It reads the cards when a question opens.").font(.system(size: 13)).foregroundStyle(Theme.inkMuted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onChange(of: status.answered) { old, new in
            guard new > old else { return }
            pulse = 0
            withAnimation(.easeOut(duration: 0.7)) { pulse = 1 }
        }
    }

    private var line: String {
        if status.active || status.answered > 0 {
            return (status.active ? "Reading cards · " : "") + "\(status.answered) of \(status.expected) answered"
        }
        return status.inSession ? "Camera ready" : "\(cardsInView) cards in view"
    }
}

/// Says the projector is black, beside the session line.
struct BlankTag: View {
    var body: some View {
        Text("PROJECTOR BLANK").font(.system(size: 10, weight: .bold)).tracking(0.4).foregroundStyle(Theme.ink)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Theme.inkLine))
    }
}

/// "0:42", counting down; orange in the last five seconds.
struct CountdownText: View {
    let endsAt: Date
    var size: CGFloat = 22

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let left = max(0, Int(ceil(endsAt.timeIntervalSince(ctx.date))))
            Text(String(format: "%d:%02d", left / 60, left % 60))
                .font(Theme.display(size)).monospacedDigit()
                .foregroundStyle(left <= 5 ? Theme.wrong : .white)
                .accessibilityLabel("\(left) seconds left")
        }
    }
}

/// A square tool: an icon over a short label, 64 × 58.
struct ToolButton: View {
    let systemImage: String
    let title: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { ToolFace(systemImage: systemImage, title: title, selected: selected) }
            .buttonStyle(.plain)
    }
}

struct ToolFace: View {
    let systemImage: String
    let title: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage).font(.system(size: 19, weight: .semibold))
            Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? .white : Theme.text)
        .frame(width: 64, height: 58)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(selected ? Theme.accent : Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.lineStrong))
        .contentShape(Rectangle())
    }
}

/// Hold to show the laser dot on the projector; turn and tilt the phone (or, in touch mode, drag)
/// to move it; let go to hide it.
struct LaserButton: View {
    let pointing: Bool
    let touch: Bool
    let onDown: () -> Void
    let onDrag: (CGSize) -> Void
    let onUp: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if pointing { Circle().fill(Color(hex: 0xFF2D2D).opacity(0.35)).frame(width: 26, height: 26) }
                Circle().fill(Color(hex: 0xFF2D2D)).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(pointing ? "Pointing" : "Laser").font(.system(size: 15, weight: .semibold))
                Text(pointing ? (touch ? "Drag to aim" : "Move the phone to aim") : "Hold to point")
                    .font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(pointing ? .white.opacity(0.85) : Theme.textMuted)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(pointing ? .white : Theme.text)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(pointing ? Theme.accent : Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(pointing ? Theme.accent : Theme.lineStrong))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    if !pointing { onDown() }
                    onDrag(v.translation)
                }
                .onEnded { _ in onUp() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Laser pointer")
        .accessibilityHint("Touch and hold, then move the phone to move the dot on the projector.")
        .accessibilityAddTraits(.isButton)
    }
}
