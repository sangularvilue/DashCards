#if os(macOS)
import AppKit
import SwiftUI
import os
import DashCardsCore

private let placementLog = Logger(subsystem: "com.dashcards", category: "projector")

/// Puts the projector window on a display, full screen, in one step, and follows
/// displays as they come and go: plug in a projector while the window is open and
/// it moves there.
///
/// "Full screen" here is never macOS's own full screen (`toggleFullScreen`). That moves the
/// window into a new full-screen Space on its display, and on a TV added as an AirPlay
/// extended display that Space never became the visible one: the window sat on the TV,
/// off screen, and the TV kept showing the desktop (build 33). So, like Keynote's Play,
/// the class view is a borderless window covering the display's whole frame (its menu bar
/// area too), above the menu bar, in every Space, ordered front without taking the keyboard
/// from the teacher's window. "In a window" is an ordinary titled window again.
@MainActor @Observable
final class ProjectorPlacement {
    static let shared = ProjectorPlacement()

    /// Displays other than the one with the main window, i.e. projectors and TVs.
    private(set) var otherScreens: [NSScreen] = []
    /// Whether the projector window is open.
    private(set) var isOpen = false
    /// The open projector window covers its whole display.
    private(set) var isFullScreen = false
    /// The display the open projector window is on, when it isn't the teacher's own screen.
    private(set) var projectingOn: String?

    /// Where the window should go once it opens (nil = this screen).
    @ObservationIgnored private var pending: (screen: NSScreen?, fullScreen: Bool)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The display the window is covering, by name (screens are re-created when displays change).
    @ObservationIgnored private var coveredScreen: String?
    /// Esc leaves full screen when the class view covers the teacher's own screen.
    @ObservationIgnored private var escMonitor: Any?
    /// The display it covered went away (a TV asleep, AirPlay dropped): the window is hidden,
    /// to come back when a display does.
    @ObservationIgnored private weak var hiddenWindow: NSWindow?
    @ObservationIgnored private var hiddenFrom: String?

    /// Above the menu bar, so it covers that display's menu bar too.
    private static let coverLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    private static let windowedStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]

    private init() {
        refresh()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ProjectorPlacement.shared.screensChanged() }
        })
        // Anything that changes where (or whether) the class view shows, read once the event has
        // settled: a closing window is still visible while it's being closed.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorPlacement.shared.refresh() } }
            })
        }
    }

    var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("projector") == true && $0.isVisible } }
    private var teacherWindow: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible } }
    private var teacherScreen: NSScreen? { teacherWindow?.screen ?? NSScreen.main }
    /// The display the projector should use when nothing says otherwise.
    /// The one chosen in Settings ▸ Projector when it's connected (and isn't the teacher's), else the first other.
    var preferredScreen: NSScreen? {
        let name = UserDefaults.standard.string(forKey: AppSettings.Key.preferredDisplay)
        return otherScreens.first { $0.localizedName == name } ?? otherScreens.first
    }

    func refresh() {
        let teacher = teacherScreen
        otherScreens = NSScreen.screens.filter { $0 != teacher }
        let w = window
        isOpen = w != nil
        isFullScreen = w.map { w in w.styleMask.contains(.fullScreen) || (coveredScreen != nil && w.screen.map { w.frame == $0.frame } == true) } ?? false
        projectingOn = w.flatMap { $0.screen != nil && $0.screen != teacher ? $0.screen?.localizedName : nil }
        if w == nil { coveredScreen = nil; stopEsc() }
    }

    /// A session or lesson is starting (like Keynote's Play): with another display connected,
    /// the class view goes there full screen, unless it's already showing there. With only the
    /// teacher's screen, nothing is taken over; the status says "Not projecting".
    func showForSession(open: @escaping () -> Void) {
        refresh()
        guard case .cover(let name) = ProjectorRules.forSession(displays: NSScreen.screens.map(\.localizedName), teacher: teacherScreen?.localizedName,
                                                                    preferred: UserDefaults.standard.string(forKey: AppSettings.Key.preferredDisplay)),
              let screen = NSScreen.screens.first(where: { $0.localizedName == name }) else { return }
        // Always re-applied: it may look like it's there but have been swiped away or covered.
        show(on: screen, fullScreen: true, open: open)
    }

    /// One line for the teacher: where the class view is showing, if anywhere.
    var statusText: String {
        guard isOpen else { return "Not projecting" }
        if let on = projectingOn { return isFullScreen ? "Projecting on \(on) (full screen)" : "Projecting on \(on) (in a window)" }
        return isFullScreen ? "Projector full screen on this screen" : "Projector window open on this screen"
    }

    /// Show the projector on `screen` (nil = the teacher's own screen), full screen or as a window.
    /// Opens the window first if it isn't open.
    func show(on screen: NSScreen?, fullScreen: Bool = true, open: @escaping () -> Void) {
        if let w = window ?? hiddenWindow {
            hiddenWindow = nil
            hiddenFrom = nil
            place(w, on: screen ?? teacherScreen, fullScreen: fullScreen)
        } else {
            pending = (screen, fullScreen)
            open()
            // A window SwiftUI kept from before comes back without building its view again, so
            // `windowAppeared` isn't called: place it here instead.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let p = ProjectorPlacement.shared
                    guard let request = p.pending, let w = p.window else { return }
                    p.pending = nil
                    p.place(w, on: request.screen ?? p.teacherScreen, fullScreen: request.fullScreen)
                }
            }
        }
    }

    /// The projector window just appeared: put it where it was asked to go, or on the other display.
    func windowAppeared(_ w: NSWindow) {
        let request = pending ?? (preferredScreen, preferredScreen != nil)
        pending = nil
        refresh()
        place(w, on: request.screen ?? teacherScreen, fullScreen: request.fullScreen)
    }

    /// Back to an ordinary window on the same display.
    func exitFullScreen() {
        guard let w = window else { return }
        if w.styleMask.contains(.fullScreen) {
            w.toggleFullScreen(nil)
        } else if coveredScreen != nil {
            place(w, on: w.screen ?? teacherScreen, fullScreen: false)
        }
    }

    func close() {
        window?.close()
        hiddenWindow?.close()
        hiddenWindow = nil
        hiddenFrom = nil
        coveredScreen = nil
        stopEsc()
        refresh()
    }

    /// Moves the window to a screen, covering it (full screen) or as an ordinary window.
    private func place(_ w: NSWindow, on screen: NSScreen?, fullScreen: Bool) {
        guard let screen else { return }
        // Left in macOS's own full screen (an older build, or ⌃⌘F): come out of it first.
        if w.styleMask.contains(.fullScreen) {
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                MainActor.assumeIsolated { ProjectorPlacement.shared.place(w, on: screen, fullScreen: fullScreen) }
            }
            w.toggleFullScreen(nil)
            return
        }
        if fullScreen { cover(w, screen) } else { makeWindow(w, on: screen) }
        refresh()
    }

    /// The class view as a borderless window over the whole display, above its menu bar, in every Space.
    private func cover(_ w: NSWindow, _ screen: NSScreen) {
        let mine = screen == teacherScreen
        w.styleMask = [.borderless]
        w.hasShadow = false
        w.level = Self.coverLevel
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.hidesOnDeactivate = false
        w.isMovable = false
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        coveredScreen = screen.localizedName
        // The teacher's window keeps the keyboard, so → and Space (and a clicker) still drive the session.
        if let t = teacherWindow, t.screen != screen || !mine { t.makeKey() }
        if mine { startEsc() } else { stopEsc() }
        placementLog.info("projector: covering \(screen.localizedName, privacy: .public) at \(NSStringFromRect(screen.frame), privacy: .public)")
        verify(w, on: screen)
    }

    /// An ordinary titled window, centred on the display.
    private func makeWindow(_ w: NSWindow, on screen: NSScreen) {
        coveredScreen = nil
        stopEsc()
        w.styleMask = Self.windowedStyle
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.hasShadow = true
        w.level = .normal
        w.collectionBehavior = [.managed, .fullScreenNone]
        w.isMovable = true
        w.isMovableByWindowBackground = true
        let size = CGSize(width: min(1280, screen.visibleFrame.width * 0.8), height: min(720, screen.visibleFrame.height * 0.8))
        let origin = CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2)
        w.setFrame(CGRect(origin: origin, size: size), display: true)
        if screen == teacherScreen {
            w.makeKeyAndOrderFront(nil)
        } else {
            w.orderFrontRegardless()
            teacherWindow?.makeKey()
        }
    }

    /// Checks, a moment later, that the class view really is showing where it was sent.
    private func verify(_ w: NSWindow, on screen: NSScreen) {
        let name = screen.localizedName
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                let visible = w.isVisible && w.occlusionState.contains(.visible)
                let there = w.screen?.localizedName == name
                if visible && there {
                    placementLog.info("projector: showing on \(name, privacy: .public)")
                } else {
                    placementLog.error("projector: not showing on \(name, privacy: .public) (visible \(w.isVisible), unoccluded \(w.occlusionState.contains(.visible)), on \(w.screen?.localizedName ?? "no screen", privacy: .public)); ordering front again")
                    w.orderFrontRegardless()
                }
                ProjectorPlacement.shared.refresh()
            }
        }
    }

    private func startEsc() {
        guard escMonitor == nil else { return }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event } // Esc
            let handled = MainActor.assumeIsolated { () -> Bool in
                let p = ProjectorPlacement.shared
                guard p.coveredScreen != nil, let w = p.window, w.screen == p.teacherScreen else { return false }
                p.exitFullScreen()
                return true
            }
            return handled ? nil : event
        }
    }

    private func stopEsc() {
        if let m = escMonitor { NSEvent.removeMonitor(m) }
        escMonitor = nil
    }

    /// A display was plugged in, removed or rearranged (a TV going to sleep, AirPlay reconnecting).
    private func screensChanged() {
        let before = otherScreens.map(\.localizedName) + [teacherScreen?.localizedName].compactMap { $0 }
        refresh()
        let w = window
        guard w != nil || hiddenWindow != nil else { return }
        let now = NSScreen.screens.map(\.localizedName)
        let action = ProjectorRules.displaysChanged(
            covering: w == nil ? nil : coveredScreen,
            windowOn: w != nil && coveredScreen == nil ? w?.screen?.localizedName : nil,
            hiddenFrom: hiddenFrom, before: before, now: now, teacher: teacherScreen?.localizedName)
        placementLog.info("projector: displays changed to \(now, privacy: .public): \(String(describing: action), privacy: .public)")
        switch action {
        case .cover(let name):
            guard let screen = NSScreen.screens.first(where: { $0.localizedName == name }), let target = w ?? hiddenWindow else { return }
            hiddenWindow = nil
            hiddenFrom = nil
            place(target, on: screen, fullScreen: true)
        case .window(let name):
            guard let screen = NSScreen.screens.first(where: { $0.localizedName == name }), let target = w ?? hiddenWindow else { return }
            place(target, on: screen, fullScreen: false)
        case .hide:
            // Never onto the teacher's screen by surprise: off screen until a display comes back.
            hiddenFrom = coveredScreen
            hiddenWindow = w
            w?.orderOut(nil)
            coveredScreen = nil
            refresh()
        case .keep:
            break
        }
    }
}

/// "Show on Epson Projector" with a menu of other places to put the class view.
struct ProjectorControls: View {
    @Environment(\.openWindow) private var openWindow
    @State private var placement = ProjectorPlacement.shared
    /// Only the menu (the status beside it already says where the class view is).
    var compact = false
    /// The "Show on …" button in teal (setup screens); secondary where another button is the main one.
    var prominent = true

    var body: some View {
        let open = { openWindow(id: "projector") }
        HStack(spacing: 8) {
            if compact {
                EmptyView()
            } else if let screen = placement.preferredScreen {
                let button = Button { placement.show(on: screen, open: open) } label: {
                    Label("Show on \(screen.localizedName)", systemImage: "tv").lineLimit(1)
                }
                Group {
                    if prominent { button.buttonStyle(PrimaryButtonStyle(compact: true)) } else { button.buttonStyle(SecondaryButtonStyle()) }
                }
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
                    Button("Close the projector") { placement.close() }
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
        Divider()
        // The pairing code, any time: a new phone, or the same one again, even mid-session.
        Button("Pair a Phone…") { PairingMenu.shared.showing = true }
            .keyboardShortcut("k", modifiers: [.command, .shift])
    }
}
#endif
