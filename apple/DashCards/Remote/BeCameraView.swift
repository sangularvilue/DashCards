import SwiftUI
import DashCardsCore

#if os(iOS)
import AVKit

/// The phone as an accessory to a Mac or iPad: its camera and its clicker.
/// The Mac or iPad is the hub; this screen only reads cards and moves the
/// session on. Pairs with the first DashCards QR code it sees, with no other step.
/// Once connected it's the companion screen (CompanionScreen): the camera picture can hide
/// while the camera keeps reading, the phone is a laser pointer, and it can blank the projector.
struct BeCameraView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraClient.self) private var client
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("accessoryMode") private var accessoryMode = false
    @State private var scanningTests = false
    /// The compact teacher view under the camera (counts, call on); the teacher can hide it.
    @AppStorage("phoneTeacherView") private var showTeacherView = true
    /// The camera picture is hidden (the camera keeps reading); remembered.
    @AppStorage("companion.hideCamera") private var cameraHidden = false
    @AppStorage("companion.pointerSensitivity") private var sensitivity = LaserPointerDriver.Sensitivity.normal.rawValue
    @AppStorage(AppSettings.Key.pointerSteadiness) private var steadiness = PointerSteadiness.normal.rawValue
    /// Move the dot by dragging on the Laser button instead of moving the phone.
    @AppStorage("companion.pointerByTouch") private var pointerByTouch = false
    @State private var pointer = LaserPointerDriver()
    /// The screen's brightness before it was dimmed for a hidden camera.
    @State private var brightnessBefore: CGFloat?

    private var connected: Bool { client.state == .connected }
    private var touchPointer: Bool { pointerByTouch || !pointer.motionAvailable }

    var body: some View {
        Group {
            if connected {
                CompanionScreen(status: client.status, cardsInView: scanner.detections.count, syncSummary: client.sync.summary,
                                cameraHidden: $cameraHidden, showTeacherView: showTeacherView,
                                pointing: pointer.pointing, touchPointer: touchPointer, actions: actions) {
                    CameraPreview(scanner: scanner, counted: client.status.active ? client.status.counted : nil)
                } menu: {
                    menuItems
                }
            } else {
                pairing
            }
        }
        .sheet(isPresented: $scanningTests, onDismiss: { Task { await scanner.start() } }) { PhoneTestScanPicker() }
        .background {
            // The volume buttons are the clicker, so the teacher can keep their eyes on the class.
            // In a lesson, one volume button goes on and the other goes back; otherwise both go on.
            if connected {
                HardwareButtons(action: { client.sendControl(.advance) },
                                secondary: { client.sendControl(client.status.canGoBack ? .back : .advance) })
                    .frame(width: 1, height: 1)
            }
        }
        .task {
            scanner.onQRCode = { [weak client] text in
                guard let client, client.state != .connected else { return }
                client.pair(text: text)
            }
            scanner.onReads = { [weak client, weak scanner] reads, _ in client?.send(reads, fps: scanner?.fps ?? 0) }
            client.onStatus = { [weak scanner] s in
                scanner?.setRoster(s.accepted && !s.roster.isEmpty ? Set(s.roster) : nil)
                scanner?.setActive(s.accepted && s.active)
            }
            pointer.send = { [weak client] p in client?.sendPointer(p) }
            scanner.setRoster(nil)
            scanner.setActive(false)
            client.start()
            await scanner.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: client.state, initial: true) { _, state in
            scanner.lookForQRCodes = state != .connected
            // A new or returning host: the pointer starts in the middle, and nothing is held.
            if state != .connected { pointer.end(); pointer.recenter() }
        }
        .onChange(of: client.status.inSession) { _, now in if now { pointer.recenter() } }
        .onChange(of: sensitivity, initial: true) { _, s in pointer.sensitivity = .init(rawValue: s) ?? .normal }
        .onChange(of: steadiness, initial: true) { _, s in pointer.steadiness = .init(rawValue: s) ?? .normal }
        // Dim while the camera is hidden; back to full brightness when it shows, or when leaving.
        .onChange(of: cameraHidden && connected, initial: true) { _, dim in setDimmed(dim && scenePhase == .active) }
        .onChange(of: scenePhase) { _, phase in setDimmed(phase == .active && cameraHidden && connected) }
        .onDisappear {
            pointer.end()
            setDimmed(false)
            scanner.stop()
            scanner.onReads = nil
            scanner.onQRCode = nil
            scanner.lookForQRCodes = false
            client.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var actions: CompanionActions {
        CompanionActions(
            advance: { client.sendControl(.advance) },
            back: { client.sendControl(.back) },
            callOn: { client.sendControl(.callOn) },
            setBlank: { client.sendControl($0 ? .blankOn : .blankOff) },
            pointerDown: { pointer.begin(useMotion: !touchPointer) },
            pointerDrag: { if touchPointer { pointer.drag($0) } },
            pointerUp: { pointer.end() })
    }

    @ViewBuilder private var menuItems: some View {
        let status = client.status
        if status.inSession {
            Button("End the session", role: .destructive) { client.sendControl(.endSession) }
        }
        if status.teacher != nil {
            Toggle("Show the teacher view", isOn: $showTeacherView)
        }
        Toggle("Hide the camera picture", isOn: $cameraHidden)
        if status.companion?.features.contains(.pointer) == true {
            Section("Laser pointer") {
                Picker("Pointer speed", selection: $sensitivity) {
                    ForEach(LaserPointerDriver.Sensitivity.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Steadiness", selection: $steadiness) {
                    ForEach(PointerSteadiness.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if pointer.motionAvailable {
                    Toggle("Point by dragging instead", isOn: $pointerByTouch)
                }
                Button("Put the dot in the middle") { pointer.recenter() }
            }
        }
        Section {
            Button("Scan paper tests…") { scanningTests = true }
            Button("Pair with a different Mac or iPad", role: .destructive) { client.forget() }
            Button("Use this phone on its own") { accessoryMode = false }
        }
    }

    /// Dims the screen to save the battery while the camera picture is hidden.
    private func setDimmed(_ dim: Bool) {
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        guard let screen = scene?.screen else { return }
        // Settings ▸ Companion phone: dimming can be turned off.
        if dim, UserDefaults.standard.bool(forKey: AppSettings.Key.dimWhenHidden) {
            guard brightnessBefore == nil else { return }
            brightnessBefore = screen.brightness
            screen.brightness = max(0.08, screen.brightness * 0.4)
        } else if let before = brightnessBefore {
            screen.brightness = before
            brightnessBefore = nil
        }
    }

    // MARK: Pairing (before the host connects)

    private var pairing: some View {
        ZStack(alignment: .top) {
            CameraPreview(scanner: scanner, counted: nil)
                .ignoresSafeArea()
            VStack(spacing: 8) {
                banner
                Spacer()
                HStack {
                    Spacer()
                    if client.code != nil {
                        Menu {
                            Button("Scan paper tests…") { scanningTests = true }
                            Button("Pair with a different Mac or iPad", role: .destructive) { client.forget() }
                            Button("Use this phone on its own") { accessoryMode = false }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                                .frame(width: 44, height: 44).background(Circle().fill(Theme.window))
                        }
                        .accessibilityLabel("More")
                    } else {
                        Button("Use this phone on its own") { accessoryMode = false }.buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .padding()
        }
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                DashCardsMark(size: 20)
                Text(headline).font(.system(size: 16, weight: .semibold))
            }
            if let detail = detailText { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textMuted) }
            if let err = scanner.errorMessage { Text(err).font(.system(size: 13)).foregroundStyle(Theme.wrong) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
    }

    private var headline: String {
        switch client.state {
        case .unpaired: "Point at the QR code"
        case .unavailable(let why): why
        case .searching: "Looking for your Mac or iPad…"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        }
    }

    private var detailText: String? {
        switch client.state {
        case .unpaired: "On the Mac, click the phone at the bottom of the sidebar to show the code. This phone connects as soon as it sees it, and your courses, quizzes and results sync both ways."
        case .unavailable: nil
        case .searching: "Open DashCards on it, or point at its QR code." + (client.detail.isEmpty ? "" : "\n" + client.detail)
        case .connecting: client.detail
        case .connected: client.status.caption.isEmpty ? "\(scanner.detections.count) cards in view." : client.status.caption
        }
    }
}
#endif

#if os(iOS)
/// From the phone's camera screen: pick a course (synced from the Mac), then scan a stack of
/// any of its tests, any class. Scans stay on the phone and move to the Mac the next time they connect.
private struct PhoneTestScanPicker: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var path = [UUID]()
    @State private var openedOnlyCourse = false

    var body: some View {
        let lib = store.library
        let courses = lib.courses.filter { !lib.tests(in: $0.id).isEmpty }
        NavigationStack(path: $path) {
            List {
                if courses.isEmpty {
                    Text("No tests yet. Make one on the Mac (a course's Tests), and it arrives here the next time the phone connects.")
                        .foregroundStyle(Theme.textMuted)
                }
                ForEach(courses) { c in
                    let tests = lib.tests(in: c.id)
                    let scanned = tests.reduce(0) { $0 + lib.submissions(for: $1.id).filter { !$0.pagesScanned.isEmpty }.count }
                    NavigationLink(value: c.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).fontWeight(.medium)
                            Text("\(tests.count) test\(tests.count == 1 ? "" : "s") · \(lib.classes(in: c.id).count) classes · \(scanned) copies scanned")
                                .font(.footnote).foregroundStyle(Theme.textFaint).monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("Scan paper tests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: UUID.self) { id in TestScanView(courseId: id).toolbar(.hidden, for: .navigationBar) }
            .safeAreaInset(edge: .bottom) {
                Text("Point at the stack and turn the pages: any test, any class in the course. Scans stay on this phone and go to your Mac the next time they connect.")
                    .font(.footnote).foregroundStyle(Theme.textFaint).padding()
            }
        }
        .onAppear {
            // With one course there's nothing to pick: go straight to the camera.
            if courses.count == 1, !openedOnlyCourse { openedOnlyCourse = true; path = [courses[0].id] }
        }
    }
}

/// Turns the volume buttons into a clicker while the camera runs (iOS 17.2+).
private struct HardwareButtons: UIViewRepresentable {
    let action: () -> Void
    var secondary: (() -> Void)?

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        if #available(iOS 17.2, *) {
            let c = context.coordinator
            let i = AVCaptureEventInteraction(primary: { event in
                if event.phase == .ended { c.action() }
            }, secondary: { event in
                if event.phase == .ended { (c.secondary ?? c.action)() }
            })
            v.addInteraction(i)
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.action = action
        context.coordinator.secondary = secondary
    }
    func makeCoordinator() -> Coordinator { Coordinator(action: action, secondary: secondary) }

    final class Coordinator {
        var action: () -> Void
        var secondary: (() -> Void)?
        init(action: @escaping () -> Void, secondary: (() -> Void)?) {
            self.action = action
            self.secondary = secondary
        }
    }
}
#endif
