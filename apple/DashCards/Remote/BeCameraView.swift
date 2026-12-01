import SwiftUI
import DashCardsCore

#if os(iOS)
/// The phone as the camera for a Mac or iPad running the session. Pairs with
/// the first DashCards QR code it sees, with no other step.
struct BeCameraView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var client = RemoteCameraClient()

    var body: some View {
        let status = client.status
        ZStack(alignment: .top) {
            CameraPreview(scanner: scanner, counted: client.state == .connected && status.active ? status.counted : nil)
                .ignoresSafeArea()
            VStack(spacing: 8) {
                banner
                Spacer()
                HStack {
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    if client.code != nil {
                        Menu {
                            Button("Pair with a different Mac or iPad", role: .destructive) { client.forget() }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.title2)
                        }
                    }
                }
            }
            .padding()
        }
        .task {
            client.attach(store)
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
                if status.active {
                    Text("\(status.answered) of \(status.expected) answered").font(.title2.bold()).monospacedDigit()
                    Text("Sweep slowly across the room. Green cards have counted; yellow ones need another look.").font(.callout).multilineTextAlignment(.center)
                } else {
                    Label("Connected", systemImage: "checkmark.circle.fill").font(.headline)
                    Text("Waiting for the next question. \(scanner.detections.count) cards in view.").font(.callout)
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
