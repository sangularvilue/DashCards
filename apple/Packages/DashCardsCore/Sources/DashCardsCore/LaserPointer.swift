// The laser pointer's motion, end to end, as pure code:
//
// - Phone: `LaserAim` turns the phone's attitude into steps of the dot (0…1 across and down the
//   projector), and `PointerSmoother` steadies the dot (a One Euro filter plus a tiny rubber-band
//   dead zone), tuned by `PointerSteadiness`.
// - Host: `PointerPlayout` plays the timestamped updates back at a steady pace, a few tens of ms
//   behind the phone, so updates that arrive bunched up or late over Bluetooth still draw as one
//   continuous movement instead of glide-and-stop.

import Foundation

/// How hard the phone steadies the dot (Settings ▸ Companion phone, per device).
public enum PointerSteadiness: String, CaseIterable, Identifiable, Sendable {
    case low, normal, high
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .low: "Low"
        case .normal: "Normal"
        case .high: "High"
        }
    }

    /// One Euro filter settings, in projector widths (0…1) and seconds. The cutoff opens up with
    /// speed (`beta`), so a sweep has little lag while a held dot is smoothed hard.
    public var filter: OneEuroFilter.Parameters {
        switch self {
        case .low: .init(minCutoff: 2.5, beta: 40, dCutoff: 1)
        case .normal: .init(minCutoff: 1.5, beta: 30, dCutoff: 1)
        case .high: .init(minCutoff: 0.9, beta: 20, dCutoff: 1)
        }
    }

    /// The dot stays put until the filtered aim moves more than this (projector widths; 0.001 is
    /// about 2 px on a 1920-wide picture), then trails it by that much: no shimmer when held still.
    public var deadZone: Double {
        switch self {
        case .low: 0.0004
        case .normal: 0.0008
        case .high: 0.0015
        }
    }
}

/// The One Euro filter (Casiez, Roussel & Vogel, CHI 2012) for one value: a low-pass filter whose
/// cutoff rises with the value's speed. Deterministic; time comes from the caller.
public struct OneEuroFilter: Sendable {
    public struct Parameters: Equatable, Sendable {
        /// Cutoff (Hz) when still: lower is steadier but laggier on slow moves.
        public var minCutoff: Double
        /// How much the cutoff rises per unit/s of speed: higher means less lag on fast moves.
        public var beta: Double
        /// Cutoff (Hz) for the speed estimate.
        public var dCutoff: Double
        public init(minCutoff: Double, beta: Double, dCutoff: Double = 1) {
            self.minCutoff = minCutoff
            self.beta = beta
            self.dCutoff = dCutoff
        }
    }

    public var parameters: Parameters
    public private(set) var value: Double?
    public private(set) var speed: Double = 0
    private var lastRaw = 0.0
    private var lastT = 0.0

    public init(_ parameters: Parameters) { self.parameters = parameters }

    static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1 / (2 * .pi * max(1e-6, cutoff))
        return 1 / (1 + tau / dt)
    }

    /// Starts over at `x` (no smoothing from an old value).
    public mutating func reset(to x: Double? = nil, at t: Double = 0) {
        value = x
        lastRaw = x ?? 0
        lastT = t
        speed = 0
    }

    /// Feeds a sample taken at time `t` (seconds); returns the filtered value.
    public mutating func filter(_ x: Double, at t: Double) -> Double {
        guard let v = value else {
            reset(to: x, at: t)
            return x
        }
        let dt = t - lastT
        guard dt > 0 else { return v }
        let raw = (x - lastRaw) / dt
        speed += Self.alpha(cutoff: parameters.dCutoff, dt: dt) * (raw - speed)
        let cutoff = parameters.minCutoff + parameters.beta * abs(speed)
        let out = v + Self.alpha(cutoff: cutoff, dt: dt) * (x - v)
        value = out
        lastRaw = x
        lastT = t
        return out
    }
}

/// Steadies the dot on the phone: a 2-D One Euro filter (one cutoff for both axes, from the
/// dot's speed in any direction, so a diagonal sweep isn't bent), then a tiny rubber-band dead
/// zone. Positions are 0…1 across and down the projector.
public struct PointerSmoother: Sendable {
    public var steadiness: PointerSteadiness
    public private(set) var output: (x: Double, y: Double)?
    private var filtered: (x: Double, y: Double)?
    private var last: (x: Double, y: Double, t: Double)?
    private var speed: (x: Double, y: Double) = (0, 0)

    public init(steadiness: PointerSteadiness = .normal) { self.steadiness = steadiness }

    /// Starts over at `p`: a press continues from where the dot was, with nothing smoothed in from before.
    public mutating func reset(to p: (x: Double, y: Double)? = nil, at t: Double = 0) {
        output = p
        filtered = p
        last = p.map { ($0.x, $0.y, t) }
        speed = (0, 0)
    }

    /// Feeds the raw aim at time `t` (seconds); returns where to put the dot.
    @discardableResult
    public mutating func update(x: Double, y: Double, at t: Double) -> (x: Double, y: Double) {
        guard let l = last, var f = filtered, var o = output else {
            reset(to: (x, y), at: t)
            return (x, y)
        }
        let dt = t - l.t
        guard dt > 0 else { return o }
        let p = steadiness.filter
        let ad = OneEuroFilter.alpha(cutoff: p.dCutoff, dt: dt)
        speed.x += ad * ((x - l.x) / dt - speed.x)
        speed.y += ad * ((y - l.y) / dt - speed.y)
        let cutoff = p.minCutoff + p.beta * (speed.x * speed.x + speed.y * speed.y).squareRoot()
        let a = OneEuroFilter.alpha(cutoff: cutoff, dt: dt)
        f.x += a * (x - f.x)
        f.y += a * (y - f.y)
        // Rubber band: the dot moves only once the aim pulls further than the dead zone.
        let dx = f.x - o.x, dy = f.y - o.y, d = (dx * dx + dy * dy).squareRoot(), r = steadiness.deadZone
        if d > r {
            o.x = f.x - dx / d * r
            o.y = f.y - dy / d * r
        }
        filtered = f
        output = o
        last = (x, y, t)
        return o
    }
}

/// Turning the phone into steps of the dot.
public enum LaserAim {
    public struct Quaternion: Equatable, Sendable {
        public var w, x, y, z: Double
        public init(w: Double, x: Double, y: Double, z: Double) {
            self.w = w; self.x = x; self.y = y; self.z = z
        }
        public var conjugate: Quaternion { Quaternion(w: w, x: -x, y: -y, z: -z) }
        public static func * (a: Quaternion, b: Quaternion) -> Quaternion {
            Quaternion(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
                       x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                       y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                       z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
        }
        /// A turn of `angle` radians about the unit `axis`.
        public static func rotation(axis: (Double, Double, Double), angle: Double) -> Quaternion {
            let s = sin(angle / 2)
            return Quaternion(w: cos(angle / 2), x: axis.0 * s, y: axis.1 * s, z: axis.2 * s)
        }
    }

    /// How the phone turned from attitude `a` to attitude `b` (each mapping the phone's axes to
    /// the room's), as a rotation vector in the phone's own axes (radians), like the gyro's rate
    /// times the time between them. Exact however far apart the samples are, so a late or missed
    /// motion sample never loses movement.
    public static func turn(from a: Quaternion, to b: Quaternion) -> (x: Double, y: Double, z: Double) {
        var d = a.conjugate * b
        if d.w < 0 { d = Quaternion(w: -d.w, x: -d.x, y: -d.y, z: -d.z) }
        let s = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        guard s > 1e-12 else { return (0, 0, 0) }
        let angle = 2 * atan2(s, d.w)
        return (d.x / s * angle, d.y / s * angle, d.z / s * angle)
    }

    /// The dot's step for a turn `r` (phone axes, radians) with gravity `g` (phone axes). Turning
    /// about the room's vertical moves the dot across; tilting the phone's top up or down moves it
    /// up or down, held flat like a remote or upright. `span` is the turn that crosses the whole
    /// projector side to side; `aspect` its width over height.
    public static func step(turn r: (x: Double, y: Double, z: Double), gravity g: (x: Double, y: Double, z: Double),
                            span: Double, aspect: Double) -> (dx: Double, dy: Double) {
        let gl = max(0.01, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        // About "up" (−gravity): positive is a turn to the left.
        let left = -(r.x * g.x + r.y * g.y + r.z * g.z) / gl
        return (-left / span, -r.x / span * aspect)
    }
}

/// The phone's clock on pointer updates: milliseconds, wrapping every 65.536 s, plus a sequence
/// number that wraps at 256.
public enum PointerClock {
    public static func stamp(_ seconds: Double) -> UInt16 {
        UInt16(truncatingIfNeeded: Int64((seconds * 1000).rounded(.down)))
    }

    /// `seq` comes after `last` (allowing for wrap-around).
    public static func isNewer(_ seq: UInt8, than last: UInt8) -> Bool { Int8(bitPattern: seq &- last) > 0 }
}

/// Host side: plays timestamped pointer updates back a little behind the phone, so the dot moves
/// continuously however the updates arrive. Keeps the last few samples; estimates the phone's
/// clock against this one from the quickest recent arrivals; draws the dot at (phone time now −
/// a short delay, adapted to how late updates arrive) between the two samples either side. If it
/// runs past the newest sample (an update is late), it carries on briefly, slowing to a stop. The
/// drawn dot follows that path through a critically damped spring fed the path's speed: exactly
/// on a smooth path, eased over any jump. Out-of-order updates are dropped.
public struct PointerPlayout: Sendable {
    public struct Sample: Equatable, Sendable {
        /// Phone time (seconds, unwrapped).
        public var t: Double
        public var x: Double
        public var y: Double
    }

    /// Shortest and longest playback delay; it adapts between them to how late updates arrive.
    public var minDelay = 0.045
    public var maxDelay = 0.11
    /// Springiness of the drawn dot (rad/s) when chasing a jump (the start of a move after a
    /// pause, an update that arrived too late): about 1/ω to settle.
    public var springRate = 35.0
    /// The phone's time between updates while the button is held (it sends steadily, still or not).
    public var spacing = 0.025
    /// How long past the newest sample the dot may carry on (slowing to a stop) when updates are late.
    public var maxExtrapolation = 0.08

    public private(set) var samples: [Sample] = []
    /// Host clock − phone clock, from the quickest arrival in the window.
    public private(set) var offset: Double?
    public private(set) var delay: Double
    public private(set) var underruns = 0

    private var lastSeq: UInt8?
    private var lastStamp: (phone: Double, host: Double)?
    private var deltas: [Double] = []
    private var lateness: [Double] = []
    private var out: (x: Double, y: Double) = (0.5, 0.5)
    private var vel: (x: Double, y: Double) = (0, 0)
    private var lastRender: Double?
    private static let window = 48
    private static let keep = 24

    public init() { delay = 0.07 }

    public var isEmpty: Bool { samples.isEmpty }
    public var newest: Sample? { samples.last }

    /// A new press: forget the samples (the clock estimate stays; it doesn't change between presses).
    public mutating func startOver() {
        samples = []
        lastRender = nil
        vel = (0, 0)
    }

    /// An update from the phone, heard at host time `now` (seconds). Returns false if dropped
    /// (older than one already heard).
    @discardableResult
    public mutating func receive(x: Double, y: Double, stamp: UInt16, seq: UInt8, at now: Double) -> Bool {
        if let l = lastSeq, !PointerClock.isNewer(seq, than: l), let s = lastStamp, now - s.host < 2 { return false }
        // Unwrap the 16-bit ms clock, using this clock's elapsed time to pick the right lap.
        let base = Double(stamp) / 1000, lap = 65.536
        var t = base
        if let s = lastStamp {
            let guess = s.phone + (now - s.host)
            t = base + ((guess - base) / lap).rounded() * lap
        }
        if let newest = samples.last, t <= newest.t {
            // Not newer after all (a stray from a lost lap): start the clock again.
            if newest.t - t < 1 { return false }
            samples = []
            deltas = []
        }
        lastSeq = seq
        lastStamp = (t, now)
        let d = now - t
        // A phone that restarted (a new clock) or a long silence: the old offset means nothing.
        if let o = offset, abs(d - o) > 1 { deltas = []; lateness = [] }
        deltas.append(d)
        if deltas.count > Self.window { deltas.removeFirst(deltas.count - Self.window) }
        offset = deltas.min()
        let late = d - (offset ?? d)
        lateness.append(late)
        if lateness.count > Self.window { lateness.removeFirst(lateness.count - Self.window) }
        // Wait long enough for about 9 updates in 10 to have arrived in time.
        let sorted = lateness.sorted()
        let p90 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        let want = min(maxDelay, max(minDelay, p90 + spacing))
        // Change the delay a little at a time, so playback never visibly speeds up or slows down.
        delay += max(-0.004, min(0.004, want - delay))
        let s = Sample(t: t, x: x, y: y)
        if samples.isEmpty {
            out = (x, y)
            vel = (0, 0)
        }
        samples.append(s)
        if samples.count > Self.keep { samples.removeFirst(samples.count - Self.keep) }
        return true
    }

    /// Where the path is at phone time `t`, and how fast it's moving; `ahead` if `t` is past the newest sample.
    func path(at t: Double) -> (x: Double, y: Double, vx: Double, vy: Double, ahead: Bool)? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if t >= last.t {
            // Run out of samples (a late update): carry on the way the dot was going for a moment,
            // then stop and wait.
            guard t > last.t, maxExtrapolation > 0, let prior = samples.last(where: { $0.t <= last.t - 0.035 }) ?? samples.dropLast().last,
                  last.t - prior.t < 0.15 else { return (last.x, last.y, 0, 0, t > last.t) }
            let span = last.t - prior.t
            let vx = (last.x - prior.x) / span, vy = (last.y - prior.y) / span
            // Slowing evenly to a stop at `maxExtrapolation`: it goes half as far as at full speed, and never lurches.
            let big = maxExtrapolation, e = min(t - last.t, big), k = e - e * e / (2 * big), slow = 1 - e / big
            return (min(1, max(0, last.x + vx * k)), min(1, max(0, last.y + vy * k)), vx * slow, vy * slow, true)
        }
        if t <= first.t { return (first.x, first.y, 0, 0, false) }
        var i = samples.count - 2
        while i > 0, samples[i].t > t { i -= 1 }
        let a = samples[i], b = samples[i + 1]
        let span = b.t - a.t, f = (t - a.t) / span
        return (a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, (b.x - a.x) / span, (b.y - a.y) / span, false)
    }

    /// Where to draw the dot at host time `now` (seconds). Call once a frame (more is fine).
    public mutating func position(at now: Double) -> (x: Double, y: Double) {
        guard let offset, let p = path(at: now - offset - delay) else { return out }
        guard let last = lastRender, now > last else {
            if lastRender == nil {
                out = (p.x, p.y)
                vel = (p.vx, p.vy)
                lastRender = now
            }
            return out
        }
        lastRender = now
        var dt = now - last
        if dt > 0.25 {
            out = (p.x, p.y)
            vel = (p.vx, p.vy)
            return out
        }
        if p.ahead { underruns += 1 }
        // Follow the path: a critically damped spring on the gap, fed the path's own speed, so on a
        // smooth path the dot sits exactly on it, and a jump (or running out of samples) is eased.
        let w = springRate
        while dt > 0 {
            let h = min(dt, 0.004)
            let ax = w * w * (p.x - out.x) + 2 * w * (p.vx - vel.x)
            let ay = w * w * (p.y - out.y) + 2 * w * (p.vy - vel.y)
            vel.x += ax * h
            vel.y += ay * h
            out.x += vel.x * h
            out.y += vel.y * h
            dt -= h
        }
        out = (min(1, max(0, out.x)), min(1, max(0, out.y)))
        return out
    }
}
