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

    var body: some View {
        let status = client.status
        ZStack(alignment: .top) {
            CameraPreview(scanner: scanner, counted: client.state == .connected && status.active ? status.counted : nil)
                .ignoresSafeArea()
            VStack(spacing: 8) {
                banner
                Spacer()
                if client.state == .connected, !status.button.isEmpty {
                    // Drives the session on the Mac or iPad, like a presentation clicker.
                    Button { client.sendControl(.advance) } label: {
                        Text(status.button).font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                HStack {
                    Spacer()
                    if client.code != nil {
                        Menu {
                            if client.state == .connected && status.inSession {
                                Button("End the session", role: .destructive) { client.sendControl(.endSession) }
                            }
                            Button("Pair with a different Mac or iPad", role: .destructive) { client.forget() }
                            Button("Use this phone on its own") { accessoryMode = false }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.title2)
                        }
                    } else {
                        Button("Use this phone on its own") { accessoryMode = false }.buttonStyle(.bordered)
                    }
                }
            }
            .padding()
        }
        .background {
            // The volume buttons are the clicker, so the teacher can keep their eyes on the class.
            if client.state == .connected { HardwareButtons { client.sendControl(.advance) }.frame(width: 1, height: 1) }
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
        VStack(spacing: 4) {
            switch client.state {
            case .unpaired:
                Text("Point at the QR code").font(.headline)
                Text("On the Mac or iPad, open DashCards → Run. It shows a code; this phone connects as soon as it sees it, and your courses, quizzes and results sync both ways.")
                    .font(.callout).multilineTextAlignment(.center)
            case .unavailable(let why):
                Label(why, systemImage: "exclamationmark.triangle").font(.headline)
            case .searching:
                Text("Looking for your Mac or iPad…").font(.headline)
                Text("Open DashCards → Run on it. Or point at its QR code.").font(.callout)
                if !client.detail.isEmpty { Text(client.detail).font(.caption).foregroundStyle(.secondary) }
            case .connecting:
                Text("Connecting…").font(.headline)
                Text(client.detail).font(.caption).foregroundStyle(.secondary)
            case .connected:
                if !status.caption.isEmpty { Text(status.caption).font(.subheadline.weight(.semibold)).lineLimit(2) }
                if status.active {
                    Text("\(status.answered) of \(status.expected) answered").font(.title2.bold()).monospacedDigit()
                    Text("Sweep slowly across the room. Green cards have counted; yellow ones need another look.").font(.callout).multilineTextAlignment(.center)
                } else {
                    Label("Connected", systemImage: "checkmark.circle.fill").font(.headline)
                    Text(status.inSession ? "\(scanner.detections.count) cards in view." : "Ready. \(scanner.detections.count) cards in view.").font(.callout)
                }
            }
            if client.state == .connected, let sync = client.sync.summary {
                Label(sync, systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
            }
            if let err = scanner.errorMessage { Text(err).font(.callout).foregroundStyle(.red) }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
#endif

#if os(iOS)
/// Turns the volume buttons into a clicker while the camera runs (iOS 17.2+).
private struct HardwareButtons: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        if #available(iOS 17.2, *) {
            let i = AVCaptureEventInteraction { event in
                if event.phase == .ended { context.coordinator.action() }
            }
            v.addInteraction(i)
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.action = action }
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
    }
}
#endif
