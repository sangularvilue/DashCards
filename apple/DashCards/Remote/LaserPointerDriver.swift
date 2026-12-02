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
/// Motion is read at 60 Hz; updates go out at most 20 times a second (plus one every half
/// second while held still, so the projector knows it's still held), and the release at once.
/// Without motion sensors (or with "Point by touch"), dragging on the button moves the dot.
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

    /// Where the dot is, 0…1 across and down the projector. Kept between presses.
    private(set) var position = CGPoint(x: 0.5, y: 0.5)
    private(set) var pointing = false
    var sensitivity: Sensitivity = .normal
    /// Sends one update over the link.
    @ObservationIgnored var send: ((LaserPoint) -> Void)?

    /// The projector's shape, so a turn and a tilt of the same angle move the dot as far.
    static let aspect = 16.0 / 9.0
    static let sendInterval: TimeInterval = 0.05
    static let keepAlive: TimeInterval = 0.5

    @ObservationIgnored private var raw = CGPoint(x: 0.5, y: 0.5)
    @ObservationIgnored private var lastSent: (at: TimeInterval, point: CGPoint)?
    @ObservationIgnored private var lastTouch: CGSize = .zero
    @ObservationIgnored private var usingMotion = false
    @ObservationIgnored private var keepAliveTask: Task<Void, Never>?
    #if os(iOS)
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var lastMotionAt: TimeInterval?
    #endif

    var motionAvailable: Bool {
        #if os(iOS)
        motion.isDeviceMotionAvailable
        #else
        false
        #endif
    }

    /// Back to the middle of the projector (a new session, a new host).
    func recenter() {
        position = CGPoint(x: 0.5, y: 0.5)
        raw = position
    }

    /// The button went down. With motion, the phone's attitude now is the zero.
    func begin(useMotion: Bool) {
        guard !pointing else { return }
        pointing = true
        raw = position
        lastTouch = .zero
        lastSent = nil
        usingMotion = false
        emit(force: true)
        // Held still (or a finger resting on the button): still tell the projector now and then.
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.keepAlive))
                guard let self, self.pointing, !Task.isCancelled else { return }
                self.emit(force: false)
            }
        }
        #if os(iOS)
        guard useMotion, motion.isDeviceMotionAvailable else { return }
        usingMotion = true
        lastMotionAt = nil
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated { self?.apply(m) }
        }
        #endif
    }

    /// A drag on the button (touch mode): the finger's travel since the press.
    func drag(_ translation: CGSize) {
        guard pointing else { return }
        let d = CGSize(width: translation.width - lastTouch.width, height: translation.height - lastTouch.height)
        lastTouch = translation
        // About a third of the screen's width of finger travel crosses the projector at "Normal".
        let k = 40 * .pi / 180 / sensitivity.span
        move(dx: Double(d.width) / 130 * k, dy: Double(d.height) / 130 * k * Self.aspect)
    }

    /// The button came up: the dot goes, and stays where it was for next time.
    func end() {
        guard pointing else { return }
        pointing = false
        keepAliveTask?.cancel()
        #if os(iOS)
        motion.stopDeviceMotionUpdates()
        #endif
        send?(LaserPoint.off(at: position.x, position.y))
        lastSent = nil
    }

    #if os(iOS)
    /// Turning about the room's vertical axis moves the dot across; tilting the phone's top up or
    /// down moves it up or down. Works whether the phone is held flat like a remote or upright.
    private func apply(_ m: CMDeviceMotion) {
        guard pointing else { return }
        defer { lastMotionAt = m.timestamp }
        guard let last = lastMotionAt else { return }
        let dt = min(0.1, max(0, m.timestamp - last))
        let r = m.rotationRate, g = m.gravity
        let gl = max(0.01, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        // Rate about "up" (−gravity): positive is a turn to the left.
        let left = -(r.x * g.x + r.y * g.y + r.z * g.z) / gl
        move(dx: -left * dt / sensitivity.span, dy: -r.x * dt / sensitivity.span * Self.aspect)
    }
    #endif

    private func move(dx: Double, dy: Double) {
        // Clamp every step, so backing off an edge moves the dot at once.
        raw.x = min(1, max(0, raw.x + dx))
        raw.y = min(1, max(0, raw.y + dy))
        // Light smoothing against hand tremor (a finger on glass needs none).
        let k = usingMotion ? 0.55 : 1
        position.x += (raw.x - position.x) * k
        position.y += (raw.y - position.y) * k
        emit(force: false)
    }

    private func emit(force: Bool) {
        let now = Date.timeIntervalSinceReferenceDate
        if !force, let last = lastSent {
            let moved = abs(last.point.x - position.x) + abs(last.point.y - position.y) > 0.0005
            guard now - last.at >= (moved ? Self.sendInterval : Self.keepAlive) else { return }
        }
        lastSent = (now, position)
        send?(LaserPoint(x: position.x, y: position.y))
    }
}
