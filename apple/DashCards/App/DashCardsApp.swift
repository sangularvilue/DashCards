import SwiftUI
import DashCardsCore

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
        #endif
        #if os(macOS)
        // On a Mac the projector view is its own window: drag it to the projector and make it full screen.
        Window("Projector", id: "projector") {
            ProjectorView().modifier(ReopenMainWindow())
        }
        .defaultSize(width: 1280, height: 720)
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
