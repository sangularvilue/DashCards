import AVFoundation
import CoreImage
import ImageIO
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

    /// Also take full-resolution still photos (`capturePhoto`), for reading paper tests. Set before `start`.
    /// The camera then runs in the mode with the biggest stills that still streams 1080p or better video.
    var capturesStills = false
    /// Size of the stills `capturePhoto` takes; nil when this camera takes none.
    private(set) var photoSize: PixelSize?
    /// Size of the live video frames.
    private(set) var videoSize: PixelSize?
    /// The camera's stills have more detail than its video frames (so taking one is worth the moment it takes).
    var takesBiggerStills: Bool {
        guard let photoSize, let videoSize else { return false }
        return photoSize.pixels > videoSize.pixels
    }
    private var photoOutput: AVCapturePhotoOutput?
    private var photoInFlight: PhotoCatcher?

    /// Turn the card reader off (for paper tests, which read whole frames instead).
    func setReadsCards(_ on: Bool) { worker.setReadsCards(on) }

    /// Keep the newest full-resolution frame so `latestFrameImage()` can hand it out.
    func setKeepsLatestFrame(_ on: Bool) { worker.setKeepsLatestFrame(on) }

    /// The newest full-resolution frame as an upright CGImage (needs `setKeepsLatestFrame(true)`).
    /// Safe to call off the main actor; the frame stays on this device.
    nonisolated func latestFrameImage() -> CGImage? { worker.latestFrameImage() }

    /// Starting right now (between the tap and the first frame).
    private(set) var isStarting = false

    func start(camera: AVCaptureDevice? = nil) async {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        errorMessage = nil
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            #if os(macOS)
            errorMessage = "Camera access is off for DashCards. Turn it on in System Settings → Privacy & Security → Camera."
            #else
            errorMessage = "Camera access is off. Turn it on for DashCards in Settings."
            #endif
            return
        }
        cameras = Self.availableCameras()
        // A camera unplugged since last time (a USB webcam, a Continuity Camera iPhone) is skipped.
        let remembered = currentCamera.flatMap { cur in cameras.contains(cur) ? cur : nil }
        guard let device = camera ?? remembered ?? Self.defaultCamera(from: cameras) else {
            errorMessage = "No camera found on this device."
            return
        }
        configure(device)
        if session.inputs.isEmpty {
            errorMessage = errorMessage ?? "Couldn't open the camera."
            return
        }
        let session = self.session
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                if !session.isRunning { session.startRunning() }
                c.resume()
            }
        }
        isRunning = session.isRunning
        if !isRunning {
            errorMessage = "The camera didn't start. Another app may be using it."
        }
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
        photoOutput = nil
        photoSize = nil
        if capturesStills { addStills(device) }
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        videoSize = PixelSize(width: Int(dims.width), height: Int(dims.height))
        #if os(iOS)
        // Pages are held close: keep the focus searching near the camera while scanning them.
        if device.isAutoFocusRangeRestrictionSupported, (try? device.lockForConfiguration()) != nil {
            device.autoFocusRangeRestriction = capturesStills ? .near : .none
            device.unlockForConfiguration()
        }
        #endif
        #if os(iOS)
        // Keep frames upright however the device is held: the answer depends on
        // which edge of the card points up.
        rotationObservers = []
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotation = coordinator
        let apply = { [weak self, weak output] in
            guard let self, let output else { return }
            for conn in [output.connection(with: .video), self.photoOutput?.connection(with: .video)].compactMap({ $0 })
            where conn.isVideoRotationAngleSupported(coordinator.videoRotationAngleForHorizonLevelCapture) {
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

    /// Adds a photo output and switches the camera to the mode with the biggest useful stills
    /// (CameraChoice): on a recent iPhone 24 MP (or 12 MP) stills beside 1440p–4K video; on a Mac,
    /// the biggest the camera has (a Continuity Camera iPhone takes 12 MP and more).
    private func addStills(_ device: AVCaptureDevice) {
        let photo = AVCapturePhotoOutput()
        guard session.canAddOutput(photo) else { return }
        session.addOutput(photo)
        let formats = device.formats
        let options = formats.map { f -> CameraChoice.Format in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return CameraChoice.Format(video: PixelSize(width: Int(d.width), height: Int(d.height)),
                                       maxFrameRate: f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                                       photoSizes: f.supportedMaxPhotoDimensions.map { PixelSize(width: Int($0.width), height: Int($0.height)) })
        }
        if let best = CameraChoice.bestFormatForStills(options), (try? device.lockForConfiguration()) != nil {
            device.activeFormat = formats[best]
            device.unlockForConfiguration()
        }
        // The still size must be one the camera's current mode lists.
        let sizes = device.activeFormat.supportedMaxPhotoDimensions
        if let size = CameraChoice.largestPhoto(sizes.map { PixelSize(width: Int($0.width), height: Int($0.height)) }),
           let dims = sizes.first(where: { Int($0.width) == size.width && Int($0.height) == size.height }) {
            photo.maxPhotoDimensions = dims
            photoSize = size
        }
        photo.maxPhotoQualityPrioritization = .quality
        photoOutput = photo
    }

    /// Takes a still at full resolution (no flash) and returns it upright, or nil if the camera
    /// takes none or it fails. It stays on this device, like the video frames.
    func capturePhoto() async -> CGImage? {
        guard let output = photoOutput, isRunning, output.connection(with: .video)?.isActive == true else { return nil }
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        // Balanced: sharp and clean, without the second-long wait of the best quality.
        settings.photoQualityPrioritization = output.maxPhotoQualityPrioritization.rawValue >= AVCapturePhotoOutput.QualityPrioritization.balanced.rawValue
            ? .balanced : output.maxPhotoQualityPrioritization
        if output.supportedFlashModes.contains(.off) { settings.flashMode = .off }
        let catcher = PhotoCatcher()
        // The photo output doesn't keep its delegate alive; this does, until the still is in.
        photoInFlight = catcher
        defer { photoInFlight = nil }
        return await withCheckedContinuation { (c: CheckedContinuation<CGImage?, Never>) in
            catcher.finish = { c.resume(returning: $0) }
            output.capturePhoto(with: settings, delegate: catcher)
            // Never wait on a camera that doesn't answer: the video frame is read instead.
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { catcher.done(nil) }
        }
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
        // Settings ▸ Camera & reading: the camera chosen there, when it's connected.
        if let id = UserDefaults.standard.string(forKey: AppSettings.Key.camera), let chosen = list.first(where: { $0.uniqueID == id }) {
            return chosen
        }
        #if os(iOS)
        return list.first { $0.position == .back && $0.deviceType == .builtInWideAngleCamera } ?? list.first
        #else
        return AVCaptureDevice.default(for: .video) ?? list.first
        #endif
    }
}

/// Receives one still and decodes it upright (the photo's orientation applied to its pixels).
private final class PhotoCatcher: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    var finish: ((CGImage?) -> Void)?
    private let lock = NSLock()

    /// Hands back the result once (the photo, or nil on an error or timeout, whichever comes first).
    func done(_ image: CGImage?) {
        lock.lock()
        let f = finish
        finish = nil
        lock.unlock()
        f?(image)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return done(nil) }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let long = max(props?[kCGImagePropertyPixelWidth] as? Int ?? 0, props?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(long, 1),
        ]
        done(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if error != nil { done(nil) }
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
    /// Longest side the card reader works on; bigger frames are thinned out to this. Cards are read
    /// at 1080p (iOS asks for 1080p video): measured on synthetic classrooms (36 cards, clutter; core
    /// CardReadingResolutionBench, release build, M5 Pro), the reader takes per frame
    ///   1920x1080 34–68 ms · 2560x1440 49–99 ms · 3200x1800 67–124 ms · 3840x2160 93–157 ms,
    /// about in proportion to the pixels. 1080p reads every card whose code is 14 px or more across
    /// (cards at the back of a room are 20–30 px); 1440p and 4K only add codes of about 12 px, smaller
    /// than any real back row. A15+ iPhones and M-series iPads are in the same ballpark (a phone a little slower), so a bigger frame would
    /// cost each student's read 40–130% more time for no card that's actually in a classroom.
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
