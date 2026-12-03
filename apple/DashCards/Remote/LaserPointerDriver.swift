import Foundation
import Observation
import DashCardsCore
#if os(iOS)
import CoreMotion
#endif

/// The phone's laser pointer. Hold the Laser button and turn or tilt the phone: the dot on the
/// projector follows. Each press takes the phone's attitude at that moment as the zero and moves
/// the dot from wherever it last was, so drift never builds up between presses. Clamped at the
/// edges, with no hidden overshoot: turning back off an edge moves the dot straight away.
///
/// The work happens off the main thread (`PointerEngine`): motion is read at 100 Hz and steadied
/// (One Euro filter + a tiny dead zone, per Steadiness), and a timer sends the newest dot a steady
/// 40 times a second while the button is held, each stamped with the phone's clock, so the
/// projector can play the movement back evenly however Bluetooth bunches it up. The release
/// goes at once. Without motion sensors (or with "Point by touch"), dragging on the button moves the dot.
@MainActor @Observable
final class LaserPointerDriver {
    enum Sensitivity: String, CaseIterable, Identifiable {
        case gentle, normal, quick
        var id: String { rawValue }
        var title: String {
            switch self {
            case .gentle: "Gentle"
            case .normal: "Normal"
            case .quick: "Quick"
            }
        }
        /// How far the phone turns to cross the whole projector, side to side (radians).
        var span: Double {
            switch self {
            case .gentle: 60 * .pi / 180 // ±30°
            case .normal: 40 * .pi / 180 // ±20°
            case .quick: 24 * .pi / 180 // ±12°
            }
        }
    }

    private(set) var pointing = false
    var sensitivity: Sensitivity = .normal { didSet { engine.set(span: sensitivity.span) } }
    var steadiness: PointerSteadiness = .normal { didSet { engine.set(steadiness: steadiness) } }
    /// Sends one update over the link (on the main thread).
    @ObservationIgnored var send: ((LaserPoint) -> Void)?

    @ObservationIgnored private let engine = PointerEngine()
    @ObservationIgnored private var lastTouch: CGSize = .zero

    init() {
        engine.deliver = { [weak self] p in
            // FIFO onto the main thread, where the Bluetooth link lives.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.send?(p) } }
        }
    }

    var motionAvailable: Bool { engine.motionAvailable }

    /// Back to the middle of the projector (a new session, a new host).
    func recenter() { engine.recenter() }

    /// The button went down. With motion, the phone's attitude now is the zero.
    func begin(useMotion: Bool) {
        guard !pointing else { return }
        pointing = true
        lastTouch = .zero
        engine.begin(useMotion: useMotion)
    }

    /// A drag on the button (touch mode): the finger's travel since the press.
    func drag(_ translation: CGSize) {
        guard pointing else { return }
        let d = CGSize(width: translation.width - lastTouch.width, height: translation.height - lastTouch.height)
        lastTouch = translation
        // About a third of the screen's width of finger travel crosses the projector at "Normal".
        let k = 40 * .pi / 180 / sensitivity.span
        engine.nudge(dx: Double(d.width) / 130 * k, dy: Double(d.height) / 130 * k * PointerEngine.aspect)
    }

    /// The button came up: the dot goes, and stays where it was for next time.
    func end() {
        guard pointing else { return }
        pointing = false
        engine.end()
    }
}

/// The pointer's motion and sending, on its own serial queue so a busy main thread (camera
/// results, SwiftUI) never delays or bunches the updates. Everything below runs on `queue`.
final class PointerEngine: @unchecked Sendable {
    /// The projector's shape, so a turn and a tilt of the same angle move the dot as far.
    static let aspect = 16.0 / 9.0
    /// A steady 40 updates a second while held.
    static let sendInterval = 0.025

    /// Set once, before the first press; called on the engine's queue.
    var deliver: ((LaserPoint) -> Void)?

    private let queue = DispatchQueue(label: "dashcards.laser", qos: .userInteractive)
    private var span = LaserPointerDriver.Sensitivity.normal.span
    private var smoother = PointerSmoother()
    private var raw = (x: 0.5, y: 0.5)
    private var position = (x: 0.5, y: 0.5)
    /// When the phone had the dot at `position` (uptime, seconds).
    private var poseAt: TimeInterval = 0
    private var pointing = false
    private var usingMotion = false
    private var timer: DispatchSourceTimer?
    private var seq: UInt8 = 0
    private var lastStampAt: TimeInterval = 0
    private var sent = 0
    private var pressedAt: TimeInterval = 0
    #if os(iOS)
    private let motion = CMMotionManager()
    private lazy var motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.underlyingQueue = queue
        return q
    }()
    private var lastAttitude: LaserAim.Quaternion?
    private var lastMotionAt: TimeInterval?
    /// Which way round CoreMotion's attitude quaternion is, learned from the gyro on the first
    /// turns (0 = not yet: use the gyro), then the same for the life of the app.
    private static var attitudeForm = 0
    private static var evidence = (a: 0.0, b: 0.0, gyro: 0.0)
    #endif

    var motionAvailable: Bool {
        #if os(iOS)
        motion.isDeviceMotionAvailable
        #else
        false
        #endif
    }

    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    func set(span: Double) { queue.async { self.span = span } }
    func set(steadiness: PointerSteadiness) { queue.async { self.smoother.steadiness = steadiness } }

    func recenter() {
        queue.async {
            self.position = (0.5, 0.5)
            self.raw = self.position
            self.smoother.reset(to: self.position, at: Self.now())
        }
    }

    func begin(useMotion: Bool) {
        queue.async { [self] in
            guard !pointing else { return }
            pointing = true
            let t = Self.now()
            pressedAt = t
            sent = 0
            raw = position
            poseAt = t
            smoother.reset(to: position, at: t)
            usingMotion = false
            emit(at: t)
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now() + Self.sendInterval, repeating: Self.sendInterval, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.emit(at: Self.now()) }
            timer.resume()
            self.timer = timer
            #if os(iOS)
            guard useMotion, motion.isDeviceMotionAvailable else { return }
            usingMotion = true
            lastAttitude = nil
            lastMotionAt = nil
            motion.deviceMotionUpdateInterval = 1 / 100
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] m, _ in
                guard let m else { return }
                self?.apply(m)
            }
            #endif
        }
    }

    func nudge(dx: Double, dy: Double) {
        queue.async { [self] in
            guard pointing else { return }
            move(dx: dx, dy: dy, at: Self.now())
        }
    }

    func end() {
        queue.async { [self] in
            guard pointing else { return }
            pointing = false
            timer?.cancel()
            timer = nil
            #if os(iOS)
            motion.stopDeviceMotionUpdates()
            #endif
            let t = Self.now()
            var off = LaserPoint.off(at: position.x, position.y)
            stamp(&off, at: t)
            deliver?(off)
            let held = t - pressedAt
            linkLog.info("laser: phone sent \(self.sent, privacy: .public) updates in \(Int(held * 1000), privacy: .public) ms (\(held > 0 ? Double(self.sent) / held : 0, format: .fixed(precision: 1), privacy: .public)/s)")
        }
    }

    #if os(iOS)
    private func apply(_ m: CMDeviceMotion) {
        guard pointing else { return }
        let q = m.attitude.quaternion
        let att = LaserAim.Quaternion(w: q.w, x: q.x, y: q.y, z: q.z)
        defer {
            lastAttitude = att
            lastMotionAt = m.timestamp
        }
        guard let prev = lastAttitude, let last = lastMotionAt else { return }
        let dt = min(0.1, max(0, m.timestamp - last))
        let r = m.rotationRate, g = m.gravity
        let gyro = (x: r.x * dt, y: r.y * dt, z: r.z * dt)
        // The turn between attitudes (exact even if a sample was late or missed). Its form
        // depends on which way round the quaternion maps; the gyro settles that once.
        let a = LaserAim.turn(from: prev, to: att)
        let b = LaserAim.turn(from: prev.conjugate, to: att.conjugate)
        var turn = gyro
        switch Self.attitudeForm {
        case 1: turn = a
        case 2: turn = b
        default:
            let gg = gyro.x * gyro.x + gyro.y * gyro.y + gyro.z * gyro.z
            Self.evidence.a += a.x * gyro.x + a.y * gyro.y + a.z * gyro.z
            Self.evidence.b += b.x * gyro.x + b.y * gyro.y + b.z * gyro.z
            Self.evidence.gyro += gg
            // About 10° of turning in all: whichever form tracks the gyro closely wins.
            if Self.evidence.gyro > 0.03 {
                if Self.evidence.a > 0.9 * Self.evidence.gyro { Self.attitudeForm = 1 } else if Self.evidence.b > 0.9 * Self.evidence.gyro { Self.attitudeForm = 2 }
                if Self.attitudeForm != 0 { linkLog.info("laser: attitude form \(Self.attitudeForm, privacy: .public)") }
            }
        }
        let step = LaserAim.step(turn: turn, gravity: (g.x, g.y, g.z), span: span, aspect: Self.aspect)
        move(dx: step.dx, dy: step.dy, at: m.timestamp)
    }
    #endif

    private func move(dx: Double, dy: Double, at t: TimeInterval) {
        // Clamp every step, so backing off an edge moves the dot at once.
        raw.x = min(1, max(0, raw.x + dx))
        raw.y = min(1, max(0, raw.y + dy))
        // Steadied against hand tremor; a finger on glass needs none.
        position = usingMotion ? smoother.update(x: raw.x, y: raw.y, at: t) : raw
        poseAt = t
    }

    private func stamp(_ p: inout LaserPoint, at now: TimeInterval) {
        // The pose's own time when it's new; otherwise now (the dot is still there). Always forward.
        let t = max(poseAt > lastStampAt ? poseAt : now, lastStampAt + 0.001)
        lastStampAt = t
        p.stamp = PointerClock.stamp(t)
        p.seq = seq
        seq &+= 1
    }

    private func emit(at now: TimeInterval) {
        guard pointing else { return }
        var p = LaserPoint(x: position.x, y: position.y)
        stamp(&p, at: now)
        sent += 1
        deliver?(p)
    }
}
