import SwiftUI

/// Whether the class can see the class view, in one line for the teacher's header:
/// "● Projecting on LG TV (full screen)", "● Projector window open on this screen",
/// "○ Not projecting [Show on LG TV ⌄]" on a Mac; "● Showing on the TV" or "○ No TV" on iPad and iPhone.
struct ProjectorStatus: View {
    /// A header: the short form (iPad and iPhone keep the help for a tap).
    var compact = false
    #if os(macOS)
    @State private var placement = ProjectorPlacement.shared
    #else
    @State private var display = ExternalDisplay.shared
    @State private var showHelp = false
    #endif

    var body: some View {
        #if os(macOS)
        HStack(spacing: 8) {
            StatusDot(on: placement.isOpen)
            Text(placement.statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(placement.isOpen ? Theme.text : Theme.textMuted)
                .lineLimit(1)
                .accessibilityLabel(placement.statusText)
            ProjectorControls(compact: placement.isOpen, prominent: false)
        }
        .onAppear { placement.refresh() }
        #else
        Button { showHelp = true } label: {
            HStack(spacing: 6) {
                StatusDot(on: display.connected)
                Text(iosText).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(display.connected ? Theme.text : Theme.textMuted)
                    .lineLimit(compact ? 1 : 3)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("How the class view gets to a TV")
        .popover(isPresented: $showHelp) {
            ProjectorHint().font(.system(size: 13)).padding(16).frame(idealWidth: 320).presentationCompactAdaptation(.popover)
        }
        #endif
    }

    #if os(iOS)
    private var iosText: String {
        if display.connected { return "Showing on " + (display.name ?? "the TV") }
        return compact ? "No TV" : "No TV · turn on Screen Mirroring in Control Center"
    }
    #endif
}

/// ● green when the class view is showing somewhere, ○ when it isn't. Never colour alone: the words beside it say which.
private struct StatusDot: View {
    let on: Bool
    var body: some View {
        Group {
            if on { Circle().fill(Theme.right) } else { Circle().strokeBorder(Theme.textFaint, lineWidth: 1.5) }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

/// Setup screens (Present a lesson, Next up): where the class view will go when the session
/// starts. On a Mac with another display it goes there by itself, so this is information with a
/// way to change it, not a second button to press.
struct ProjectorDestination: View {
    #if os(macOS)
    @State private var placement = ProjectorPlacement.shared
    #endif

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 6) {
            if placement.isOpen {
                ProjectorStatus()
            } else if let screen = placement.preferredScreen {
                HStack(spacing: 8) {
                    Image(systemName: "tv").foregroundStyle(Theme.accentText).accessibilityHidden(true)
                    Text("Class view will show on \(screen.localizedName), full screen, when you start.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    ProjectorControls(compact: true)
                }
            } else {
                ProjectorStatus()
                Text("No second display. Connect a projector or TV (or AirPlay to one as a separate display), or open the projector window here.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { placement.refresh() }
        #else
        ProjectorHint()
        #endif
    }
}

/// A projector preview thumbnail that says where the class view is when clicked, with the same
/// choices as the header (Mac), or how to reach a TV (iPad and iPhone).
struct ProjectorPreviewChoices: ViewModifier {
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                Color.clear.contentShape(Rectangle()).onTapGesture { showing = true }
            }
            .help("Where the class view shows")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { showing = true }
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel("Projector")
                    #if os(macOS)
                    ProjectorStatus()
                    ProjectorPlaces()
                    #else
                    ProjectorStatus()
                    ProjectorHint().font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                    #endif
                }
                .padding(16)
                .frame(width: 340, alignment: .leading)
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
            }
    }
}

extension View {
    /// Click the projector preview to see, and change, where the class view shows.
    func projectorPreviewChoices() -> some View { modifier(ProjectorPreviewChoices()) }
}

#if os(macOS)
/// Every place the class view can go, as buttons (the preview's popover).
private struct ProjectorPlaces: View {
    @Environment(\.openWindow) private var openWindow
    @State private var placement = ProjectorPlacement.shared

    var body: some View {
        let open = { openWindow(id: "projector") }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(placement.otherScreens, id: \.localizedName) { s in
                Button("Full screen on \(s.localizedName)") { placement.show(on: s, open: open) }
            }
            Button("Full screen on this screen") { placement.show(on: nil, open: open) }
            Button("In a window on this screen") { placement.show(on: nil, fullScreen: false, open: open) }
            if placement.isOpen {
                Divider()
                Button("Exit full screen") { placement.exitFullScreen() }.disabled(!placement.isFullScreen)
                Button("Close the projector") { placement.close() }
            }
        }
        .buttonStyle(.link)
        .foregroundStyle(Theme.accentText)
        .font(.system(size: 13))
    }
}
#endif
