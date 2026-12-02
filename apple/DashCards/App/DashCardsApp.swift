import SwiftUI
import DashCardsCore
#if os(macOS)
import Sparkle
#endif
#if os(iOS)
import AVFoundation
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
        AppSettings.shared.attach(store)
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView()
                #if os(macOS)
                .modifier(AutoShowProjector())
                #endif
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

        // DashCards ▸ Settings… (⌘,): the teacher's defaults.
        Settings {
            MacSettingsView(checkForUpdates: { updater.checkForUpdates(nil) })
                .environment(store)
                .environment(scanner)
                .environment(remoteHost)
                .environment(remoteClient)
                .environment(runner)
        }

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
///
/// iOS gives an app its own content on a connected display only through a scene with the
/// role `windowExternalDisplayNonInteractive`, and only once the app puts a window in that
/// scene; until then iOS mirrors the iPad. Three routes lead to `ProjectorScreens.attach`, so
/// the window appears however iOS and SwiftUI hand the scene over:
/// 1. Info.plist's UIApplicationSceneManifest names `DashCardsProjectorSceneDelegate` for that
///    role (project.yml). Builds up to 1.0 (31) had no scene manifest at all.
/// 2. This app delegate returns the same delegate class when UIKit asks for a configuration.
/// 3. `UIScene.willConnectNotification`, plus a sweep of the scenes already connected at
///    launch (Screen Mirroring was on before DashCards opened).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { ProjectorScreens.shared.start() }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive {
            let config = UISceneConfiguration(name: ProjectorScreens.configurationName, sessionRole: session.role)
            config.delegateClass = ProjectorSceneDelegate.self
            return config
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

/// The scene delegate for the class view on a TV or projector. Its Objective-C name is fixed
/// because Info.plist refers to it by name.
@objc(DashCardsProjectorSceneDelegate)
final class ProjectorSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        window = MainActor.assumeIsolated { ProjectorScreens.shared.attach(ws) }
    }
    func sceneDidDisconnect(_ scene: UIScene) {
        MainActor.assumeIsolated { ProjectorScreens.shared.detach(scene) }
        window = nil
    }
}

/// The class-view windows on connected displays, one per external-display scene.
@MainActor
final class ProjectorScreens {
    static let shared = ProjectorScreens()
    static let configurationName = "Projector"
    private var windows = [ObjectIdentifier: UIWindow]()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { note in
            guard let ws = note.object as? UIWindowScene else { return }
            MainActor.assumeIsolated { _ = ProjectorScreens.shared.attach(ws) }
        }
        nc.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { note in
            guard let scene = note.object as? UIScene else { return }
            MainActor.assumeIsolated { ProjectorScreens.shared.detach(scene) }
        }
        sweep()
        // Scenes can finish connecting just after the app delegate returns.
        DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorScreens.shared.sweep() } }
    }

    /// Puts the class view on every external display already connected.
    func sweep() {
        for case let ws as UIWindowScene in UIApplication.shared.connectedScenes { attach(ws) }
    }

    /// Shows the class view full screen in an external-display scene. Ignores the teacher's
    /// own scenes, and reuses the window if this scene already has one.
    @discardableResult
    func attach(_ scene: UIWindowScene) -> UIWindow? {
        guard scene.session.role == .windowExternalDisplayNonInteractive else { return nil }
        let key = ObjectIdentifier(scene)
        if let w = windows[key] { return w }
        let w = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: ExternalProjectorRoot())
        host.view.backgroundColor = .white
        w.rootViewController = host
        w.backgroundColor = .white
        w.isHidden = false
        windows[key] = w
        ExternalDisplay.shared.connected = true
        return w
    }

    func detach(_ scene: UIScene) {
        guard let w = windows.removeValue(forKey: ObjectIdentifier(scene)) else { return }
        w.isHidden = true
        w.rootViewController = nil
        ExternalDisplay.shared.connected = !windows.isEmpty
    }
}

/// The projector view on a TV. TVs (AirPlay ones especially) can overscan and crop the
/// edges, so on top of the screen's safe area the class view keeps a margin, in the colour
/// of what is shown (the theme's page, or its letterbox behind slides).
private struct ExternalProjectorRoot: View {
    @State private var feed = ProjectorFeed.shared
    var body: some View {
        let theme = ProjectorTheme(id: feed.state.themeId ?? AppSettings.shared.quizThemeId)
        GeometryReader { geo in
            ProjectorView()
                .padding(min(geo.size.width, geo.size.height) * 0.04)
        }
        .background((feed.state.phase == .slide ? theme.letterbox : theme.backgroundEnd).ignoresSafeArea())
    }
}
#endif

/// Whether the class view is showing on a connected TV or projector (iPad and iPhone).
@MainActor @Observable
final class ExternalDisplay {
    static let shared = ExternalDisplay()
    var connected = false {
        didSet {
            #if os(iOS)
            name = connected ? Self.routeName() : nil
            #endif
        }
    }
    /// The TV's name when iOS says it ("Living Room", "65\" The Frame"): the AirPlay or HDMI
    /// audio route goes to the same screen. nil when unknown.
    private(set) var name: String?

    #if os(iOS)
    private static func routeName() -> String? {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .first { $0.portType == .airPlay || $0.portType == .HDMI }?.portName
    }
    #endif
}

#if os(macOS)
/// Starting a session or a lesson puts the class view on the other display, full screen, like
/// Keynote's Play. It runs in the main window, so the projector window opens from a window that
/// stays (the Present sheet has already gone by the time the session starts).
private struct AutoShowProjector: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(SessionRunner.self) private var runner

    func body(content: Content) -> some View {
        content.onChange(of: runner.controller?.session.id) { _, id in
            // Settings ▸ Projector can turn this off: then the teacher puts it up themselves (⇧⌘P).
            guard id != nil, UserDefaults.standard.bool(forKey: AppSettings.Key.autoShowProjector) else { return }
            ProjectorPlacement.shared.showForSession { openWindow(id: "projector") }
        }
    }
}
#endif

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
        // No macOS full screen (its own Space can be swiped away, and on an AirPlay display never shows):
        // ProjectorPlacement covers the display with the window instead.
        w.collectionBehavior = [.managed, .fullScreenNone]
        // Where it was asked to go (Show on …), or full screen on the other display if there is one.
        ProjectorPlacement.shared.windowAppeared(w)
    }
}
#endif
