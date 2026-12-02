import SwiftUI
import DashCardsCore

#if os(iOS)
import AVKit

/// The phone as an accessory to a Mac or iPad: its camera and its clicker.
/// The Mac or iPad is the hub; this screen only reads cards and moves the
/// session on. Pairs with the first DashCards QR code it sees, with no other step.
struct BeCameraView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraClient.self) private var client
    @AppStorage("accessoryMode") private var accessoryMode = false
    @State private var scanningTests = false
    /// The compact teacher view under the camera (counts, call on); the teacher can hide it.
    @AppStorage("phoneTeacherView") private var showTeacherView = true

    var body: some View {
        let status = client.status
        ZStack(alignment: .top) {
            CameraPreview(scanner: scanner, counted: client.state == .connected && status.active ? status.counted : nil)
                .ignoresSafeArea()
            VStack(spacing: 8) {
                banner
                Spacer()
                if client.state == .connected, status.inSession, showTeacherView, let t = status.teacher, t.phase != .slide, t.phase != .ready {
                    // The Mac or iPad drives the slides; the phone keeps the teacher's view in hand.
                    PhoneTeacherPanel(view: t, answered: status.answered, expected: status.expected) { client.sendControl(.callOn) }
                }
                if client.state == .connected, !status.button.isEmpty {
                    // Drives the session on the Mac or iPad, like a presentation clicker.
                    VStack(spacing: 6) {
                        // In a lesson, Back sits beside it (the volume buttons still go on and back too).
                        PhoneClickerButtons(title: status.button, canGoBack: status.canGoBack,
                                            onAdvance: { client.sendControl(.advance) }, onBack: { client.sendControl(.back) })
                        Text(client.status.canGoBack ? "or press a volume button (one goes on, the other goes back)" : "or press a volume button").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 3)
                    }
                }
                HStack {
                    Spacer()
                    if client.code != nil {
                        Menu {
                            if client.state == .connected && status.inSession {
                                Button("End the session", role: .destructive) { client.sendControl(.endSession) }
                            }
                            if client.state == .connected && status.teacher != nil {
                                Toggle("Show the teacher view", isOn: $showTeacherView)
                            }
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
        .sheet(isPresented: $scanningTests, onDismiss: { Task { await scanner.start() } }) { PhoneTestScanPicker() }
        .background {
            // The volume buttons are the clicker, so the teacher can keep their eyes on the class.
            // In a lesson, one volume button goes on and the other goes back; otherwise both go on.
            if client.state == .connected {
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
            scanner.setRoster(nil)
            scanner.setActive(false)
            client.start()
            await scanner.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: client.state, initial: true) { _, state in
            scanner.lookForQRCodes = state != .connected
        }
        .onDisappear {
            scanner.stop()
            scanner.onReads = nil
            scanner.onQRCode = nil
            scanner.lookForQRCodes = false
            client.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    @ViewBuilder private var banner: some View {
        let status = client.status
        if client.state == .connected && status.inSession {
            // The same black Answered card as on the Mac.
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    DashCardsMark(size: 18, inverted: true)
                    Text(status.caption).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkLine).lineLimit(2)
                    Spacer()
                }
                if status.active || status.answered > 0 {
                    (Text("\(status.answered)").foregroundStyle(.white) + Text("/\(status.expected)").foregroundStyle(Theme.inkMuted))
                        .font(Theme.display(56)).monospacedDigit()
                        .accessibilityLabel("\(status.answered) of \(status.expected) answered")
                }
                Text(status.active ? "Sweep slowly across the room. Green cards have counted; yellow ones need another look."
                                   : "\(scanner.detections.count) cards in view.")
                    .font(.system(size: 13)).foregroundStyle(Theme.inkLine)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.ink))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    DashCardsMark(size: 20)
                    Text(headline).font(.system(size: 16, weight: .semibold))
                }
                if let detail = detailText { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textMuted) }
                if client.state == .connected, let sync = client.sync.summary {
                    Label(sync, systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                if let err = scanner.errorMessage { Text(err).font(.system(size: 13)).foregroundStyle(Theme.wrong) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        }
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
