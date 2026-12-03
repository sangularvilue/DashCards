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
                #if os(iOS)
                // iOS 27: asks the system for the TV or projector (the class view goes there).
                .background(ProjectorAccessoryRegistrar().frame(width: 0, height: 0).allowsHitTesting(false))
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
        #if os(iOS)
        // iPad: the class view in a window of its own ("Open class view window"). With Stage
        // Manager or windowed apps the TV is a second screen rather than a mirror, and the teacher
        // moves this window there. One window at most: opening it again brings it forward.
        WindowGroup("Class View", id: "projector", for: String.self) { _ in
            ClassViewWindowRoot()
        }
        #endif
    }
}

#if os(iOS)
/// When a projector or TV is connected (HDMI adapter, or AirPlay screen mirroring),
/// show the projector view there as a separate screen instead of mirroring.
///
/// iOS gives an app its own content on a connected display only through a scene with the
/// role `windowExternalDisplayNonInteractive`, and only once the app puts a window in that
/// scene; until then iOS mirrors the iPad or iPhone.
///
/// How the app gets that scene depends on the iOS version it runs on, because DashCards is
/// built with the iOS 27 SDK:
/// - iOS 27 and later: the system offers the scene only to an app that has registered a scene
///   accessory (`UIViewController.registerSceneAccessory` with
///   `UISceneAccessory.externalNonInteractive`). The Info.plist manifest and the app delegate
///   below are no longer enough (iOS & iPadOS 27 release notes, 177015874), which is why builds
///   up to 1.0 (49) still mirrored. Every teacher window carries a `ProjectorAccessoryRegistrar`;
///   the first one on screen registers.
/// - iOS 17 to 26: the system offers the scene by itself. Info.plist's UIApplicationSceneManifest
///   names `DashCardsProjectorSceneDelegate` for that role (project.yml), and this app delegate
///   returns the same delegate class when UIKit asks.
/// Either way the scene lands in `ProjectorScreens.attach`, also reached from
/// `UIScene.willConnectNotification` and a sweep of the scenes connected at launch.
///
/// On an iPad with Stage Manager or windowed apps the TV can instead be a second screen of its
/// own (extended display). There is no external-display scene then: the teacher opens the class
/// view as a window ("Open class view window", the `projector` WindowGroup) and moves it there.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { ProjectorScreens.shared.start() }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive {
            return MainActor.assumeIsolated { ProjectorScreens.sceneConfiguration() }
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

/// The class-view windows on connected displays, one per external-display scene, and what the
/// teacher's status line says about the TV.
@MainActor
final class ProjectorScreens {
    static let shared = ProjectorScreens()
    static let configurationName = "Projector"
    private var windows = [ObjectIdentifier: UIWindow]()
    private var started = false
    private var timer: Timer?

    /// The teacher's windows (one registrar each). The first one on screen holds the iOS 27
    /// scene accessory registration; when its window closes, the next one takes over.
    private var registrars = [WeakController]()
    private weak var accessoryOwner: UIViewController?
    private var accessoryRegistration: AnyObject?
    /// The iPad's class view window scenes (the `projector` WindowGroup), wherever they are.
    private var classWindowScenes = [WeakScene]()

    static func sceneConfiguration() -> UISceneConfiguration {
        let config = UISceneConfiguration(name: configurationName, sessionRole: .windowExternalDisplayNonInteractive)
        config.delegateClass = ProjectorSceneDelegate.self
        return config
    }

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
        for name in [UIApplication.didBecomeActiveNotification, AVAudioSession.routeChangeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorScreens.shared.refresh() } }
            }
        }
        sweep()
        // Scenes can finish connecting just after the app delegate returns.
        DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorScreens.shared.sweep() } }
        // A mirrored TV has no scene and no notification that isn't deprecated: look every two
        // seconds, so the teacher's status is never stale for long.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { ProjectorScreens.shared.refresh() }
        }
    }

    /// Puts the class view on every external display already connected.
    func sweep() {
        for case let ws as UIWindowScene in UIApplication.shared.connectedScenes { attach(ws) }
        refresh()
    }

    /// Shows the class view full screen in an external-display scene. Ignores the teacher's
    /// own scenes (and the iPad's class view window), and reuses the window if this scene
    /// already has one.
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
        refresh()
        return w
    }

    func detach(_ scene: UIScene) {
        classWindowScenes.removeAll { $0.scene == nil || $0.scene === scene }
        if let w = windows.removeValue(forKey: ObjectIdentifier(scene)) {
            w.isHidden = true
            w.rootViewController = nil
            ExternalDisplay.shared.connected = !windows.isEmpty
        }
        refresh()
    }

    // MARK: iOS 27 scene accessory

    /// A teacher window appeared: it may hold the external-display registration.
    func registrarAppeared(_ vc: UIViewController) {
        registrars.removeAll { $0.vc == nil }
        if !registrars.contains(where: { $0.vc === vc }) { registrars.append(WeakController(vc: vc)) }
        registerAccessoryIfNeeded()
        refresh()
    }

    /// Whether any teacher window is open (a class view window restored on its own brings one back).
    var hasTeacherWindow: Bool {
        registrars.contains { $0.vc?.viewIfLoaded?.window != nil }
    }

    private func registerAccessoryIfNeeded() {
        guard #available(iOS 27.0, *) else { return }
        if let owner = accessoryOwner, owner.viewIfLoaded?.window != nil, accessoryRegistration != nil { return }
        if let owner = accessoryOwner, let old = accessoryRegistration as? UISceneAccessoryRegistration {
            owner.unregisterSceneAccessory(old)
        }
        accessoryOwner = nil
        accessoryRegistration = nil
        guard let vc = registrars.first(where: { $0.vc?.viewIfLoaded?.window != nil })?.vc else { return }
        let registration = vc.registerSceneAccessory(.externalNonInteractive(sceneConfiguration: Self.sceneConfiguration()))
        registration.isEnabled = true
        accessoryOwner = vc
        accessoryRegistration = registration
        vc.setNeedsUpdateProperties()  // so its updateProperties observes availability from now on
    }

    /// iOS 27: the system says a TV or projector is there for the class view.
    var accessoryAvailable: Bool {
        guard #available(iOS 27.0, *) else { return false }
        return (accessoryRegistration as? UISceneAccessoryRegistration)?.isAvailable ?? false
    }

    // MARK: Class view window (iPad)

    func classWindowMoved(_ scene: UIWindowScene?) {
        classWindowScenes.removeAll { $0.scene == nil }
        if let scene, scene.session.role != .windowExternalDisplayNonInteractive,
           !classWindowScenes.contains(where: { $0.scene === scene }) {
            classWindowScenes.append(WeakScene(scene: scene))
        }
        refresh()
    }

    // MARK: Status

    /// Works out what the TV shows, for the teacher's status line.
    func refresh() {
        registrars.removeAll { $0.vc == nil }
        if accessoryOwner?.viewIfLoaded?.window == nil { registerAccessoryIfNeeded() }
        classWindowScenes.removeAll { $0.scene == nil || $0.scene?.activationState == .unattached }

        let teacherScreen = (accessoryOwner ?? registrars.first?.vc)?.viewIfLoaded?.window?.windowScene?.screen
        let others = UIScreen.attached.filter { $0 !== teacherScreen }
        let classScenes = classWindowScenes.compactMap(\.scene)

        let d = ExternalDisplay.shared
        let open = !classScenes.isEmpty
        let onTV = teacherScreen != nil && classScenes.contains { $0.screen !== teacherScreen }
        let mirroring = others.contains { $0.mirrored != nil }
        let tv = !others.isEmpty || accessoryAvailable || ExternalDisplay.routePort() == .HDMI
        if d.classWindowOpen != open { d.classWindowOpen = open }
        if d.classWindowOnTV != onTV { d.classWindowOnTV = onTV }
        if d.mirroring != mirroring { d.mirroring = mirroring }
        if d.tvDetected != tv { d.tvDetected = tv }
        d.refreshName()
    }

    private struct WeakController { weak var vc: UIViewController? }
    private struct WeakScene { weak var scene: UIWindowScene? }
}

private protocol AttachedScreens { static var attached: [UIScreen] { get } }
extension UIScreen: AttachedScreens {
    /// Every screen attached, the device's own included. `UIScreen.screens` is deprecated, but
    /// it is still the only way to see a TV that mirrors the device (that TV has no scene).
    @available(iOS, deprecated: 16.0)
    static var attached: [UIScreen] { screens }
}

/// Lives (invisibly) in each teacher window. On iOS 27 the system offers a TV or projector to
/// an app only through a scene accessory registered from a view controller on screen.
struct ProjectorAccessoryRegistrar: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { RegistrarController() }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    private final class RegistrarController: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            ProjectorScreens.shared.registrarAppeared(self)
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorScreens.shared.refresh() } }
        }
        @available(iOS 26.0, *)
        override func updateProperties() {
            super.updateProperties()
            // UIKit tracks this read and calls again when the TV comes or goes.
            _ = ProjectorScreens.shared.accessoryAvailable
            DispatchQueue.main.async { MainActor.assumeIsolated { ProjectorScreens.shared.refresh() } }
        }
    }
}

/// The iPad's class view window: the class view and nothing else, for the teacher to move to
/// the TV when the TV is a second screen (Stage Manager or windowed apps).
private struct ClassViewWindowRoot: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ExternalProjectorRoot()
            .background(SceneProbe().allowsHitTesting(false))
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .onAppear {
                // iPadOS can bring back only this window after a relaunch: the teacher's comes too.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if !ProjectorScreens.shared.hasTeacherWindow { openWindow(id: "main") }
                }
            }
    }
}

/// Reports which screen the class view window is on (it moves between the iPad and the TV).
private struct SceneProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { ProbeView() }
    func updateUIView(_ uiView: UIView, context: Context) {}

    private final class ProbeView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            ProjectorScreens.shared.classWindowMoved(window?.windowScene)
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            ProjectorScreens.shared.classWindowMoved(window?.windowScene)
        }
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
    /// The class view fills a TV or projector (its external-display scene).
    var connected = false {
        didSet {
            #if os(iOS)
            refreshName()
            #endif
        }
    }
    /// The TV's name when iOS says it ("Living Room", "65\" The Frame"): the AirPlay or HDMI
    /// audio route goes to the same screen. nil when unknown.
    private(set) var name: String?

    /// iPad: the class view window is open (on the iPad or on the TV).
    var classWindowOpen = false
    /// iPad: the class view window is on another screen than the teacher's (the TV).
    var classWindowOnTV = false
    /// A TV or projector is attached in some way.
    var tvDetected = false
    /// iOS says a screen is mirroring this iPad or iPhone.
    var mirroring = false

    /// What the class sees.
    enum State { case noTV, showing, classWindowOnTV, classWindowHere, tvWithoutClassView }
    var state: State {
        if connected { return .showing }
        if classWindowOnTV { return .classWindowOnTV }
        if classWindowOpen { return .classWindowHere }
        if tvDetected || mirroring { return .tvWithoutClassView }
        return .noTV
    }
    /// The class can see the class view.
    var isShowing: Bool { connected || classWindowOnTV }

    #if os(iOS)
    func refreshName() {
        let n = (connected || classWindowOnTV || tvDetected || mirroring) ? Self.routeName() : nil
        if n != name { name = n }
    }

    static func routePort() -> AVAudioSession.Port? { routeOutput()?.portType }

    private static func routeName() -> String? { routeOutput()?.portName }

    private static func routeOutput() -> AVAudioSessionPortDescription? {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .first { $0.portType == .airPlay || $0.portType == .HDMI }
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
