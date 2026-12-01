import AVFoundation
import SwiftUI
import DashCardsCore

/// Live camera picture with an outline and "card letter" label on every card read.
struct CameraPreview: View {
    let scanner: CameraScanner
    var showOverlay = true
    /// When set, these cards are outlined green and the rest yellow (still need a look).
    var counted: Set<Int>? = nil

    var body: some View {
        ZStack {
            PreviewLayerView(layer: scanner.previewLayer)
            if showOverlay {
                Canvas { ctx, size in
                    let fs = scanner.frameSize
                    guard fs.width > 0, fs.height > 0 else { return }
                    let scale = min(size.width / fs.width, size.height / fs.height)
                    let ox = (size.width - fs.width * scale) / 2, oy = (size.height - fs.height * scale) / 2
                    for d in scanner.detections {
                        var p = Path()
                        for (i, c) in d.corners.enumerated() {
                            let pt = CGPoint(x: ox + c.x * scale, y: oy + c.y * scale)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        p.closeSubpath()
                        ctx.stroke(p, with: .color(counted.map { $0.contains(d.card) ? .green : .yellow } ?? .green), lineWidth: 3)
                        let cx = d.corners.map(\.x).reduce(0, +) / 4, cy = d.corners.map(\.y).reduce(0, +) / 4
                        let label = Text("\(d.card) \(["A", "B", "C", "D"][d.answer])").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        let at = CGPoint(x: ox + cx * scale, y: oy + cy * scale)
                        ctx.fill(Path(roundedRect: CGRect(x: at.x - 24, y: at.y - 11, width: 48, height: 22), cornerRadius: 5), with: .color(.black.opacity(0.7)))
                        ctx.draw(label, at: at)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .background(Color.black)
    }
}

#if os(iOS)
private struct PreviewLayerView: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    func makeUIView(context: Context) -> LayerHost { LayerHost(previewLayer: layer) }
    func updateUIView(_ view: LayerHost, context: Context) {}
    final class LayerHost: UIView {
        let previewLayer: AVCaptureVideoPreviewLayer
        init(previewLayer: AVCaptureVideoPreviewLayer) {
            self.previewLayer = previewLayer
            super.init(frame: .zero)
            layer.addSublayer(previewLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer.frame = bounds
        }
    }
}
#else
private struct PreviewLayerView: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    func makeNSView(context: Context) -> LayerHost { LayerHost(previewLayer: layer) }
    func updateNSView(_ view: LayerHost, context: Context) {}
    final class LayerHost: NSView {
        let previewLayer: AVCaptureVideoPreviewLayer
        init(previewLayer: AVCaptureVideoPreviewLayer) {
            self.previewLayer = previewLayer
            super.init(frame: .zero)
            wantsLayer = true
            layer = CALayer()
            layer?.addSublayer(previewLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            previewLayer.frame = bounds
        }
    }
}
#endif
