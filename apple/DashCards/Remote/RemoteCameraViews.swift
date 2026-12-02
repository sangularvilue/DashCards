import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import DashCardsCore

/// A crisp QR code for a string.
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.image(text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
        }
    }

    static func image(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

/// On the host: the QR code to pair a phone, and how the phone is doing.
struct RemoteCameraPanel: View {
    let host: RemoteCameraHost
    /// The big version, in its own window: the code on top, the words under it.
    var large = false
    @State private var confirmNewCode = false

    var body: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .center, spacing: 20)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            QRCodeView(text: host.code.text)
                .frame(width: large ? 280 : 140, height: large ? 280 : 140)
                .padding(large ? 24 : 18) // quiet zone, so phones find it easily
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 8) {
                switch host.state {
                case .off:
                    Text("Starting Bluetooth…").foregroundStyle(.secondary)
                case .unavailable(let why):
                    Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .waiting:
                    Text("Use an iPhone as the camera").font(.headline)
                    Text("Scan this code with the iPhone's Camera app. The iPhone becomes this device's camera and clicker, reconnects by itself next time, and syncs your courses, quizzes and results both ways.")
                        .font(.callout).foregroundStyle(.secondary)
                case .connected(let name):
                    Label("\(name) is the camera", systemImage: "iphone.gen3.radiowaves.left.and.right").font(.headline).foregroundStyle(.green)
                    Text("The phone reads the cards and sends only card numbers and answers. No video comes to this device.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let sync = host.sync.summary {
                        Label(sync, systemImage: "arrow.triangle.2.circlepath").font(.callout)
                    }
                }
                Button("New code…") { confirmNewCode = true }.font(.caption)
            }
        }
        .confirmationDialog("Make a new pairing code?", isPresented: $confirmNewCode, titleVisibility: .visible) {
            Button("New code", role: .destructive) { host.newCode() }
        } message: {
            Text("Phones paired with the current code will need to scan the new one.")
        }
    }
}

/// The pairing code in its own window, big enough to scan from across a desk.
struct PairingSheet: View {
    let host: RemoteCameraHost
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                RemoteCameraPanel(host: host, large: true).padding(24)
            }
            .navigationTitle("Pair a phone")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 460)
        #endif
    }
}

/// On the host during a session: stands in for the camera picture when a phone is the camera.
struct RemoteCameraStatus: View {
    let host: RemoteCameraHost

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let fresh = host.lastFrameAt.map { ctx.date.timeIntervalSince($0) < 2 } ?? false
            VStack(spacing: 8) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.system(size: 40))
                if case .connected(let name) = host.state {
                    Text(name).font(.headline)
                    Text(fresh ? "\(host.cardsInView) cards in view · \(host.fps) fps" : "Waiting for the phone's camera…")
                        .monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("The phone disconnected").font(.headline)
                    Text("Open DashCards on the phone and tap “Connect to a Mac or iPad”. It reconnects by itself.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background(Color.black)
        }
    }
}
