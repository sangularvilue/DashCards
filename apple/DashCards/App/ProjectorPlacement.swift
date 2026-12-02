#if os(macOS)
import AppKit
import SwiftUI

/// Puts the projector window on a display, full screen, in one step, and follows
/// displays as they come and go: plug in a projector while the window is open and
/// it moves there.
@MainActor @Observable
final class ProjectorPlacement {
    static let shared = ProjectorPlacement()

    /// Displays other than the one with the main window, i.e. projectors and TVs.
    private(set) var otherScreens: [NSScreen] = []
    /// Whether the projector window is open.
    private(set) var isOpen = false

    /// Where the window should go once it opens (nil = this screen).
    @ObservationIgnored private var pending: (screen: NSScreen?, fullScreen: Bool)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        refresh()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ProjectorPlacement.shared.screensChanged() }
        })
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ProjectorPlacement.shared.refresh() }
            })
        }
    }

    var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("projector") == true && $0.isVisible } }
    private var teacherScreen: NSScreen? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }?.screen ?? NSScreen.main
    }
    /// The display the projector should use when nothing says otherwise.
    var preferredScreen: NSScreen? { otherScreens.first }

    func refresh() {
        let teacher = teacherScreen
        otherScreens = NSScreen.screens.filter { $0 != teacher }
        isOpen = window != nil
    }

    /// Show the projector on `screen` (nil = the teacher's own screen), full screen or as a window.
    /// Opens the window first if it isn't open.
    func show(on screen: NSScreen?, fullScreen: Bool = true, open: () -> Void) {
        if let w = window {
            place(w, on: screen ?? teacherScreen, fullScreen: fullScreen)
        } else {
            pending = (screen, fullScreen)
            open()
        }
    }

    /// The projector window just appeared: put it where it was asked to go, or on the other display.
    func windowAppeared(_ w: NSWindow) {
        let request = pending ?? (preferredScreen, preferredScreen != nil)
        pending = nil
        refresh()
        place(w, on: request.screen ?? teacherScreen, fullScreen: request.fullScreen)
    }

    func exitFullScreen() {
        if let w = window, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
    }

    /// Moves a window to a screen. A full-screen window has to leave full screen before it can move.
    private func place(_ w: NSWindow, on screen: NSScreen?, fullScreen: Bool) {
        guard let screen else { return }
        if w.styleMask.contains(.fullScreen) {
            if w.screen == screen && fullScreen { return }
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                MainActor.assumeIsolated { ProjectorPlacement.shared.place(w, on: screen, fullScreen: fullScreen) }
            }
            w.toggleFullScreen(nil)
            return
        }
        let size = fullScreen ? screen.visibleFrame.size : CGSize(width: min(1280, screen.visibleFrame.width * 0.8), height: min(720, screen.visibleFrame.height * 0.8))
        let origin = CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2)
        w.setFrame(CGRect(origin: origin, size: size), display: true)
        w.makeKeyAndOrderFront(nil)
        if fullScreen { w.toggleFullScreen(nil) }
    }

    /// A display was plugged in or removed.
    private func screensChanged() {
        let before = Set(otherScreens.map(\.localizedName))
        refresh()
        guard let w = window, let added = otherScreens.first(where: { !before.contains($0.localizedName) }) else { return }
        // A projector just appeared and the class view is on the teacher's screen: send it over.
        if w.screen == teacherScreen { place(w, on: added, fullScreen: true) }
    }
}

/// "Show on Epson Projector" with a menu of other places to put the class view.
struct ProjectorControls: View {
    @Environment(\.openWindow) private var openWindow
    @State private var placement = ProjectorPlacement.shared
    var compact = false

    var body: some View {
        let open = { openWindow(id: "projector") }
        HStack(spacing: 8) {
            if let screen = placement.preferredScreen {
                Button { placement.show(on: screen, open: open) } label: {
                    Label("Show on \(screen.localizedName)", systemImage: "tv").lineLimit(1)
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .fixedSize()
                .help("Full screen on \(screen.localizedName) (⇧⌘P)")
            } else {
                Button { placement.show(on: nil, fullScreen: false, open: open) } label: {
                    Label(placement.isOpen ? "Projector window" : "Open projector window", systemImage: "tv").lineLimit(1)
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
            }
            Menu {
                ForEach(placement.otherScreens, id: \.localizedName) { s in
                    Button("Full screen on \(s.localizedName)") { placement.show(on: s, open: open) }
                }
                Button("Full screen on this screen") { placement.show(on: nil, open: open) }
                Button("In a window on this screen") { placement.show(on: nil, fullScreen: false, open: open) }
                if placement.isOpen {
                    Divider()
                    Button("Exit full screen") { placement.exitFullScreen() }
                    Button("Close the projector") { placement.window?.close() }
                }
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Where to show the class view")
        }
        .onAppear { placement.refresh() }
    }
}

/// View ▸ Show Projector (⇧⌘P): full screen on the other display, or on this one if there's only one.
struct ProjectorCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Show Projector") {
            let p = ProjectorPlacement.shared
            p.refresh()
            p.show(on: p.preferredScreen, open: { openWindow(id: "projector") })
        }
        .keyboardShortcut("p", modifiers: [.command, .shift])
        Button("Exit Projector Full Screen") { ProjectorPlacement.shared.exitFullScreen() }
    }
}
#endif
