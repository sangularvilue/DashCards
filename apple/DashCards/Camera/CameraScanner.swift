import AVFoundation
import CoreImage
import Observation
import Vision
import DashCardsCore

/// Runs the camera and the card reader. Frames are read and thrown away on
/// this device; only card numbers and answers come out.
@MainActor @Observable
final class CameraScanner {
    let session = AVCaptureSession()
    let previewLayer: AVCaptureVideoPreviewLayer
    private(set) var isRunning = false
    private(set) var detections: [Detection] = []
    /// Size of the frames the reader sees (detection corners use this).
    private(set) var frameSize: CGSize = .zero
    private(set) var fps: Double = 0
    private(set) var errorMessage: String?
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var currentCamera: AVCaptureDevice?

    /// Called on the main actor with each frame's reads and its time (SessionController.now() clock).
    var onReads: (([(card: Int, answer: Int)], Double) -> Void)?
    /// Called on the main actor with the text of each QR code seen while `lookForQRCodes` is on.
    var onQRCode: ((String) -> Void)?
    /// Also look for QR codes (for pairing with a Mac or iPad).
    var lookForQRCodes = false { didSet { worker.setLookForQR(lookForQRCodes) } }

    private let worker = FrameWorker()
    private let queue = DispatchQueue(label: "dashcards.camera", qos: .userInitiated)
    #if os(iOS)
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservers: [NSKeyValueObservation] = []
    #endif

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspect
        worker.deliver = { [weak self] dets, size, t, fps in
            Task { @MainActor in
                guard let self else { return }
                self.detections = dets
                self.frameSize = size
                self.fps = fps
                self.onReads?(dets.map { (card: $0.card, answer: $0.answer) }, t)
            }
        }
        worker.deliverQR = { [weak self] texts in
            Task { @MainActor in
                guard let self, self.lookForQRCodes else { return }
                texts.forEach { self.onQRCode?($0) }
            }
        }
    }

    /// Only these cards are matched (the class roster); nil = all cards.
    func setRoster(_ cards: Set<Int>?) { worker.setAllowed(cards) }

    /// While no question is open, read fewer frames to save battery.
    func setActive(_ active: Bool) { worker.setActive(active) }

    /// Session presets to try first, best first (e.g. 4K for reading paper tests). Set before `start`.
    var preferredPresets: [AVCaptureSession.Preset] = []

    /// Turn the card reader off (for paper tests, which read whole frames instead).
    func setReadsCards(_ on: Bool) { worker.setReadsCards(on) }

    /// Keep the newest full-resolution frame so `latestFrameImage()` can hand it out.
    func setKeepsLatestFrame(_ on: Bool) { worker.setKeepsLatestFrame(on) }

    /// The newest full-resolution frame as an upright CGImage (needs `setKeepsLatestFrame(true)`).
    /// Safe to call off the main actor; the frame stays on this device.
    nonisolated func latestFrameImage() -> CGImage? { worker.latestFrameImage() }

    func start(camera: AVCaptureDevice? = nil) async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            errorMessage = "Camera access is off. Turn it on for DashCards in Settings."
            return
        }
        cameras = Self.availableCameras()
        guard let device = camera ?? currentCamera ?? Self.defaultCamera(from: cameras) else {
            errorMessage = "No camera found."
            return
        }
        configure(device)
        let session = self.session
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                if !session.isRunning { session.startRunning() }
                c.resume()
            }
        }
        isRunning = session.isRunning
    }

    func stop() {
        let session = self.session
        queue.async { session.stopRunning() }
        isRunning = false
        detections = []
    }

    private func configure(_ device: AVCaptureDevice) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        if let preferred = preferredPresets.first(where: { session.canSetSessionPreset($0) }) {
            session.sessionPreset = preferred
        } else {
            #if os(iOS)
            session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
            #else
            session.sessionPreset = .high
            #endif
        }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            errorMessage = "Couldn't open the camera."
            return
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(worker, queue: queue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        currentCamera = device
        errorMessage = nil
        #if os(iOS)
        // Keep frames upright however the device is held: the answer depends on
        // which edge of the card points up.
        rotationObservers = []
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotation = coordinator
        let apply = { [weak self, weak output] in
            guard let self, let output else { return }
            if let conn = output.connection(with: .video), conn.isVideoRotationAngleSupported(coordinator.videoRotationAngleForHorizonLevelCapture) {
                conn.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelCapture
            }
            if let conn = self.previewLayer.connection, conn.isVideoRotationAngleSupported(coordinator.videoRotationAngleForHorizonLevelPreview) {
                conn.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview
            }
        }
        apply()
        rotationObservers = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { _, _ in Task { @MainActor in apply() } },
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { _, _ in Task { @MainActor in apply() } },
        ]
        #endif
    }

    static func availableCameras() -> [AVCaptureDevice] {
        #if os(iOS)
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTelephotoCamera, .builtInUltraWideCamera]
        #else
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .continuityCamera, .external]
        #endif
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    static func defaultCamera(from list: [AVCaptureDevice]) -> AVCaptureDevice? {
        #if os(iOS)
        return list.first { $0.position == .back && $0.deviceType == .builtInWideAngleCamera } ?? list.first
        #else
        return AVCaptureDevice.default(for: .video) ?? list.first
        #endif
    }
}

/// Receives camera frames on a background queue and runs the reader.
final class FrameWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var deliver: (([Detection], CGSize, Double, Double) -> Void)?
    var deliverQR: (([String]) -> Void)?
    private let detector = CardDetector()
    private let lock = NSLock()
    private var allowed: Set<Int>?
    private var active = false
    private var lookForQR = false
    private var frameCount = 0
    private var lastDone = 0.0
    private var fps = 0.0
    /// Longest side the reader works on; bigger frames are thinned out to this.
    private let maxSide = 1920

    func setAllowed(_ a: Set<Int>?) { lock.lock(); allowed = a; lock.unlock() }
    func setActive(_ a: Bool) { lock.lock(); active = a; lock.unlock() }
    func setLookForQR(_ a: Bool) { lock.lock(); lookForQR = a; lock.unlock() }

    private var readsCards = true
    private var keepsLatestFrame = false
    private var latestFrame: CVPixelBuffer?
    private lazy var frameContext = CIContext(options: [.cacheIntermediates: false])

    func setReadsCards(_ a: Bool) { lock.lock(); readsCards = a; lock.unlock() }
    func setKeepsLatestFrame(_ a: Bool) { lock.lock(); keepsLatestFrame = a; if !a { latestFrame = nil }; lock.unlock() }

    func latestFrameImage() -> CGImage? {
        lock.lock()
        let pb = latestFrame
        let context = frameContext
        lock.unlock()
        guard let pb else { return nil }
        let image = CIImage(cvPixelBuffer: pb)
        return context.createCGImage(image, from: image.extent)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock()
        let allowed = self.allowed, active = self.active, lookForQR = self.lookForQR, readsCards = self.readsCards
        if keepsLatestFrame { latestFrame = CMSampleBufferGetImageBuffer(sampleBuffer) }
        lock.unlock()
        frameCount += 1
        if lookForQR && frameCount % 3 == 0, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try? VNImageRequestHandler(cvPixelBuffer: pb).perform([request])
            let texts = (request.results ?? []).compactMap(\.payloadStringValue)
            if !texts.isEmpty { deliverQR?(texts) }
        }
        if !readsCards { return }
        // Between questions, read about one frame in four (enough for the preview outlines).
        if !active && frameCount % 4 != 0 { return }
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let t = SessionTime.nowMs()
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let planar = CVPixelBufferIsPlanar(pb)
        let w = planar ? CVPixelBufferGetWidthOfPlane(pb, 0) : CVPixelBufferGetWidth(pb)
        let h = planar ? CVPixelBufferGetHeightOfPlane(pb, 0) : CVPixelBufferGetHeight(pb)
        let bpr = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb)
        guard let raw = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb) else { return }
        let base = raw.assumingMemoryBound(to: UInt8.self)
        let step = max(1, Int((Double(max(w, h)) / Double(maxSide)).rounded(.up)))
        let ow = w / step, oh = h / step
        var px = [UInt8](repeating: 0, count: ow * oh)
        px.withUnsafeMutableBufferPointer { out in
            for y in 0..<oh {
                let row = base + y * step * bpr
                let o = y * ow
                if step == 1 {
                    (out.baseAddress! + o).update(from: row, count: ow)
                } else {
                    for x in 0..<ow { out[o + x] = row[x * step] }
                }
            }
        }
        let dets = detector.detect(GrayImage(width: ow, height: oh, pixels: px), allowed: allowed)
        let done = SessionTime.nowMs()
        if lastDone > 0 {
            let inst = 1000 / max(1, done - lastDone)
            fps = fps == 0 ? inst : fps * 0.8 + inst * 0.2
        }
        lastDone = done
        deliver?(dets, CGSize(width: ow, height: oh), t, fps)
    }
}

enum SessionTime {
    /// Milliseconds on a steady clock (same as SessionController.now()).
    static func nowMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
}
