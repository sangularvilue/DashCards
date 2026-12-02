import SwiftUI
import DashCardsCore
#if os(macOS)
import Sparkle
#endif

@main
struct DashCardsApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var store: LibraryStore
    @State private var scanner: CameraScanner
    @State private var remoteHost: RemoteCameraHost
    /// This device as the camera and clicker for another (normally a phone for a Mac).
    @State private var remoteClient = RemoteCameraClient()
    @State private var runner: SessionRunner
    #if os(macOS)
    /// Checks for new versions in the background and installs them (Sparkle).
    private let updater: SPUStandardUpdaterController = {
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        // Sparkle normally skips the first launch and waits a day; check now so new versions show up straight away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { c.updater.checkForUpdatesInBackground() }
        return c
    }()
    #endif

    init() {
        let store = LibraryStore(), scanner = CameraScanner(), host = RemoteCameraHost()
        _store = State(initialValue: store)
        _scanner = State(initialValue: scanner)
        _remoteHost = State(initialValue: host)
        _runner = State(initialValue: SessionRunner(store: store, scanner: scanner, remoteHost: host))
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView()
                .environment(store)
                .environment(scanner)
                .environment(remoteHost)
                .environment(remoteClient)
                .environment(runner)
                .onChange(of: remoteHost.isConnected) { _, connected in runner.phoneConnectionChanged(connected) }
                .onAppear {
                    remoteHost.attach(store)
                    remoteClient.attach(store)
                }
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
                Divider()
                Button("Save Backup…") { BackupMenu.shared.saving = true }
                Button("Restore Backup…") { BackupMenu.shared.restoring = true }
            }
            CommandGroup(after: .importExport) { ImportScansCommand() }
            CommandGroup(after: .toolbar) { ProjectorCommand() }
        }
        #endif
        #if os(macOS)
        // On a Mac the projector view is its own window: drag it to the projector and make it full screen.
        Window("Projector", id: "projector") {
            ProjectorView()
                .modifier(ReopenMainWindow())
                .background(ProjectorWindowSetup())
                .ignoresSafeArea()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)

        // File ▸ Import Scans…: read a stack of scanned test pages from PDFs or pictures.
        Window("Import Scans", id: "import-scans") {
            ScanImportView(courseId: nil, inWindow: true).environment(store)
        }
        .defaultSize(width: 640, height: 620)
        #endif
    }
}

#if os(iOS)
/// When a projector or TV is connected (HDMI adapter, or AirPlay screen mirroring),
/// show the projector view there as a separate screen instead of mirroring.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowExternalDisplayNonInteractive {
            config.delegateClass = ProjectorSceneDelegate.self
        }
        return config
    }
}

final class ProjectorSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = UIHostingController(rootView: ProjectorView())
        w.isHidden = false
        window = w
        Task { @MainActor in ExternalDisplay.shared.connected = true }
    }
    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        Task { @MainActor in ExternalDisplay.shared.connected = false }
    }
}
#endif

@MainActor @Observable
final class ExternalDisplay {
    static let shared = ExternalDisplay()
    var connected = false
}

#if os(macOS)
private struct ImportScansCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Import Scans…") { openWindow(id: "import-scans") }
            .keyboardShortcut("i", modifiers: [.command, .shift])
    }
}

/// macOS can bring back only the projector window after a relaunch; the main window always comes too.
private struct ReopenMainWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear {
            let hasMain = NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }
            if !hasMain { openWindow(id: "main") }
        }
    }
}
#endif

#if os(macOS)
/// The close/minimise/zoom buttons of the projector window: hidden, so the class sees only
/// the class view, but they appear while the mouse is near the top of the window. In full
/// screen they ride in the title bar macOS slides down when the mouse reaches the top.
@MainActor
final class ProjectorWindowButtons {
    static let shared = ProjectorWindowButtons()
    private weak var window: NSWindow?
    private var monitor: Any?

    func attach(_ w: NSWindow) {
        window = w
        w.acceptsMouseMovedEvents = true
        setVisible(false)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) { event in
            MainActor.assumeIsolated { ProjectorWindowButtons.shared.track(event) }
            return event
        }
    }

    private func track(_ event: NSEvent) {
        guard let w = window, event.window === w else { return }
        if w.styleMask.contains(.fullScreen) { setVisible(true); return }
        let fromTop = w.frame.height - event.locationInWindow.y
        setVisible(event.type == .mouseMoved && fromTop < 44)
    }

    private func setVisible(_ visible: Bool) {
        guard let w = window else { return }
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = w.standardWindowButton(b), button.isHidden == visible else { continue }
            button.isHidden = !visible
        }
    }
}

/// The projector window shows nothing but the class view: no title bar or window
/// buttons. With a second display connected it moves there and goes full screen.
private struct ProjectorWindowSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { configure(v.window) }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private func configure(_ w: NSWindow?) {
        guard let w else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.styleMask.insert(.fullSizeContentView)
        ProjectorWindowButtons.shared.attach(w)
        w.backgroundColor = .white
        w.collectionBehavior.insert(.fullScreenPrimary)
        // Where it was asked to go (Show on …), or full screen on the other display if there is one.
        ProjectorPlacement.shared.windowAppeared(w)
    }
}
#endif
