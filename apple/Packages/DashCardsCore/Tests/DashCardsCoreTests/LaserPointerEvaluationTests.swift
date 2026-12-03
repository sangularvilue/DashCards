import XCTest
@testable import DashCardsCore

/// An offline check of the whole laser pointer path, old against new: a simulated hand (a slow
/// sweep, 8–12 Hz tremor, gyro noise) → the phone (filtering, sending) → a bursty Bluetooth link
/// (10–60 ms delays, connection events, a few stalls a second, newest-only on the phone) → the
/// host's drawing at 60 frames a second. Prints a table; asserts the new path is better.
final class LaserPointerEvaluationTests: XCTestCase {
    /// Pixels across a 1920-wide projector.
    static let px = 1920.0

    struct Hand {
        var still: Bool
        /// Where the teacher means to point at time t.
        func intended(_ t: Double) -> (x: Double, y: Double) {
            if still { return (0.42, 0.55) }
            return (0.5 + 0.3 * sin(2 * .pi * 0.3 * t), 0.5 + 0.12 * sin(2 * .pi * 0.17 * t))
        }
        /// Tremor: about 4 px, its frequency wandering between 8 and 12 Hz.
        func tremor(_ t: Double) -> (x: Double, y: Double) {
            let phase = 2 * .pi * (10 * t - 2 / (2 * .pi * 0.3) * cos(2 * .pi * 0.3 * t))
            return (0.002 * sin(phase), 0.002 * cos(phase * 1.07 + 1))
        }
    }

    struct Message { var sent: Double; var x: Double; var y: Double; var stamp: UInt16?; var seq: UInt8 }

    struct Link {
        var rng: SeededRandom
        /// Connection interval (s): notifications go out at connection events.
        var interval: Double
        /// Stall windows (start, end): nothing gets through; the phone keeps only the newest update.
        var stalls: [(Double, Double)] = []

        init(seed: UInt64, interval: Double, duration: Double, stalling: Bool) {
            rng = SeededRandom(seed)
            self.interval = interval
            guard stalling else { return }
            // About three stalls a second, 60–160 ms each.
            var t = 0.2
            var r = SeededRandom(seed &+ 99)
            while t < duration {
                t += r.uniform(0.15, 0.5)
                let len = r.uniform(0.06, 0.16)
                stalls.append((t, t + len))
                t += len
            }
        }

        /// When each message reaches the host (host clock = phone clock), in order; nil = replaced.
        mutating func deliver(_ msgs: [Message]) -> [(Message, Double)] {
            var out = [(Message, Double)]()
            var lastArrival = 0.0
            var i = 0
            while i < msgs.count {
                let m = msgs[i]
                if let s = stalls.first(where: { m.sent >= $0.0 && m.sent < $0.1 }) {
                    // Newest-only: of everything sent during the stall, only the last goes, at its end.
                    var j = i
                    while j + 1 < msgs.count, msgs[j + 1].sent < s.1 { j += 1 }
                    let arrival = max(lastArrival, ceil(s.1 / interval) * interval + rng.uniform(0.005, 0.015))
                    out.append((msgs[j], arrival))
                    lastArrival = arrival
                    i = j + 1
                    continue
                }
                let d = rng.uniform(0.010, 0.060)
                let arrival = max(lastArrival, ceil((m.sent + d) / interval) * interval)
                out.append((m, arrival))
                lastArrival = arrival
                i += 1
            }
            return out
        }
    }

    /// The phone: integrate the gyro (with noise) and send. `new`: 100 Hz motion, One Euro +
    /// dead zone, a steady 40 Hz timer, timestamps. Old: 60 Hz, light smoothing, ≤20 Hz when moved.
    static func phone(hand: Hand, new: Bool, duration: Double, seed: UInt64, steadiness: PointerSteadiness = .normal) -> [Message] {
        var rng = SeededRandom(seed)
        let rate = new ? 100.0 : 60.0
        let dt = 1 / rate
        // Gyro noise density 0.007 °/s/√Hz (a phone's MEMS gyro), in projector widths for the Normal span (40°).
        let span = 40 * Double.pi / 180
        let noise = 0.007 * .pi / 180 * rate.squareRoot() / span
        var raw = hand.intended(0)
        var pos = raw
        var smoother = PointerSmoother(steadiness: steadiness)
        smoother.reset(to: raw, at: 0)
        var msgs = [Message]()
        var lastSent: (at: Double, x: Double, y: Double)?
        var nextTick = 0.0
        var seq: UInt8 = 0
        var prevTrue = hand.intended(0)
        var t = 0.0
        while t < duration {
            t += dt
            let i = hand.intended(t), tr = hand.tremor(t)
            let truth = (x: i.x + tr.x, y: i.y + tr.y)
            raw.x = min(1, max(0, raw.x + (truth.x - prevTrue.x) + noise * dt * rng.gaussian()))
            raw.y = min(1, max(0, raw.y + (truth.y - prevTrue.y) + noise * dt * rng.gaussian()))
            prevTrue = truth
            if new {
                let o = smoother.update(x: raw.x, y: raw.y, at: t)
                pos = (o.x, o.y)
                // The timer fires every 25 ms (±1 ms) and sends the newest pose, stamped with its time.
                while nextTick <= t {
                    let fire = t + rng.uniform(0, 0.001)
                    msgs.append(Message(sent: fire, x: pos.x, y: pos.y, stamp: PointerClock.stamp(t), seq: seq))
                    seq &+= 1
                    nextTick += 0.025
                }
            } else {
                pos.x += (raw.x - pos.x) * 0.55
                pos.y += (raw.y - pos.y) * 0.55
                // Motion on the main thread: a little late now and then.
                let now = t + rng.uniform(0, 0.004)
                if let l = lastSent {
                    let moved = abs(l.x - pos.x) + abs(l.y - pos.y) > 0.0005
                    guard now - l.at >= (moved ? 0.05 : 0.5) else { continue }
                }
                lastSent = (now, pos.x, pos.y)
                msgs.append(Message(sent: now, x: pos.x, y: pos.y, stamp: nil, seq: 0))
            }
        }
        return msgs
    }

    /// The old host: glide (ease-out) from where the dot is drawn to each new point over about the last interval.
    struct OldHost {
        var from = (x: 0.5, y: 0.5), to = (x: 0.5, y: 0.5), toAt = 0.0, interval = 0.06, on = false
        mutating func point(_ x: Double, _ y: Double, at t: Double) {
            if on {
                from = position(t)
                interval = min(0.12, max(0.03, t - toAt))
            } else {
                from = (x, y)
                interval = 0.06
            }
            to = (x, y)
            toAt = t
            on = true
        }
        func position(_ t: Double) -> (x: Double, y: Double) {
            let f = min(1, max(0, (t - toAt) / interval))
            let e = 1 - (1 - f) * (1 - f)
            return (from.x + (to.x - from.x) * e, from.y + (to.y - from.y) * e)
        }
    }

    struct Result {
        var name: String
        var jitter = 0.0, hfJitter = 0.0, stillHF = 0.0, latency = 0.0, stillJitter = 0.0, maxJump = 0.0, frozen = 0.0, stutter = 0.0, maxGap = 0.0, rate = 0.0
    }

    /// Runs one path; returns the drawn positions at 60 fps from 1 s on.
    static func render(new: Bool, hand: Hand, duration: Double, seed: UInt64, interval: Double, stalling: Bool) -> (frames: [(t: Double, x: Double, y: Double)], arrivals: [Double]) {
        let msgs = phone(hand: hand, new: new, duration: duration, seed: seed)
        var link = Link(seed: seed &+ 1, interval: interval, duration: duration, stalling: stalling)
        let delivered = link.deliver(msgs)
        let hostOffset = 1000.0 // host clock − phone clock
        var old = OldHost()
        var playout = PointerPlayout()
        var frames = [(t: Double, x: Double, y: Double)]()
        var k = 0
        var t = 0.0
        while t < duration {
            t += 1.0 / 60
            while k < delivered.count, delivered[k].1 <= t {
                let (m, at) = delivered[k]
                if let s = m.stamp {
                    playout.receive(x: m.x, y: m.y, stamp: s, seq: m.seq, at: at + hostOffset)
                } else {
                    old.point(m.x, m.y, at: at)
                }
                k += 1
            }
            guard t > 1 else { continue }
            let p = new ? playout.position(at: t + hostOffset) : old.position(t)
            frames.append((t, p.x, p.y))
        }
        return (frames, delivered.map(\.1).filter { $0 > 1 })
    }

    static func evaluate(new: Bool, seed: UInt64, interval: Double, stalling: Bool) -> Result {
        var r = Result(name: new ? "new" : "old")
        let duration = 20.0
        let sweep = Hand(still: false)
        let (frames, arrivals) = render(new: new, hand: sweep, duration: duration, seed: seed, interval: interval, stalling: stalling)
        // Latency: the lag that best lines the drawn dot up with where the teacher meant to point.
        var best = (lag: 0.0, rms: Double.infinity)
        for lagMs in stride(from: 0, through: 250, by: 2) {
            let lag = Double(lagMs) / 1000
            var s = 0.0
            for f in frames {
                let i = sweep.intended(f.t - lag)
                s += (f.x - i.x) * (f.x - i.x) + (f.y - i.y) * (f.y - i.y)
            }
            let rms = (s / Double(frames.count)).squareRoot()
            if rms < best.rms { best = (lag, rms) }
        }
        r.latency = best.lag * 1000
        r.jitter = best.rms * px
        r.hfJitter = Self.highPassRMS(frames.map { f in
            let i = sweep.intended(f.t - best.lag)
            return (f.x - i.x, f.y - i.y)
        }) * px
        // Frame to frame: the biggest jump, frames where the dot stands still mid-sweep, and stutter
        // (RMS change of per-frame movement: smooth motion has almost none).
        var frozen = 0, moving = 0
        var steps = [(Double, Double)]()
        for (a, b) in zip(frames, frames.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            r.maxJump = max(r.maxJump, (dx * dx + dy * dy).squareRoot() * px)
            steps.append((dx, dy))
            let i0 = sweep.intended(b.t - 0.02), i1 = sweep.intended(b.t)
            let speed = ((i1.x - i0.x) * (i1.x - i0.x) + (i1.y - i0.y) * (i1.y - i0.y)).squareRoot() / 0.02
            if speed > 0.15 {
                moving += 1
                if (dx * dx + dy * dy).squareRoot() * px < 0.25 { frozen += 1 }
            }
        }
        r.frozen = Double(frozen) / Double(max(1, moving)) * 100
        var acc = 0.0
        for (a, b) in zip(steps, steps.dropFirst()) { acc += (b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1) }
        r.stutter = (acc / Double(max(1, steps.count - 1))).squareRoot() * px
        r.maxGap = zip(arrivals, arrivals.dropFirst()).map { ($1 - $0) * 1000 }.max() ?? 0
        r.rate = Double(arrivals.count) / (duration - 1)
        // Held still: how much the drawn dot wanders around its average.
        let still = render(new: new, hand: Hand(still: true), duration: 8, seed: seed &+ 7, interval: interval, stalling: stalling).frames
        let mx = still.map(\.x).reduce(0, +) / Double(still.count), my = still.map(\.y).reduce(0, +) / Double(still.count)
        r.stillJitter = (still.map { ($0.x - mx) * ($0.x - mx) + ($0.y - my) * ($0.y - my) }.reduce(0, +) / Double(still.count)).squareRoot() * px
        r.stillHF = Self.highPassRMS(still.map { ($0.x, $0.y) }) * px
        return r
    }

    /// RMS of what's left after taking away a ±1/4 s moving average: the shake, not the slow drift.
    static func highPassRMS(_ v: [(Double, Double)]) -> Double {
        let h = 15
        guard v.count > 2 * h else { return 0 }
        var s = 0.0
        for i in h..<(v.count - h) {
            var mx = 0.0, my = 0.0
            for j in (i - h)...(i + h) { mx += v[j].0; my += v[j].1 }
            mx /= Double(2 * h + 1); my /= Double(2 * h + 1)
            s += (v[i].0 - mx) * (v[i].0 - mx) + (v[i].1 - my) * (v[i].1 - my)
        }
        return (s / Double(v.count - 2 * h)).squareRoot()
    }

    func testOfflineEvaluation() {
        var all = ""
        for stalling in [true, false] {
            var olds = [Result](), news = [Result]()
            for seed in UInt64(1)...5 {
                // Before: the central's own interval (30 ms). After: low latency asked for (15 ms).
                olds.append(Self.evaluate(new: false, seed: seed, interval: 0.030, stalling: stalling))
                news.append(Self.evaluate(new: true, seed: seed, interval: 0.015, stalling: stalling))
            }
            all += table(olds, news, title: stalling ? "bursty link: 10–60 ms delays, ~3 stalls/s of 60–160 ms" : "steady link: 10–60 ms delays, no stalls")
            XCTAssertLessThan(mean(news, \.frozen), mean(olds, \.frozen) / 3)
            XCTAssertLessThan(mean(news, \.stutter), mean(olds, \.stutter) / 2)
            XCTAssertLessThan(mean(news, \.stillHF), mean(olds, \.stillHF))
            XCTAssertLessThan(mean(news, \.hfJitter), mean(olds, \.hfJitter))
            XCTAssertLessThan(mean(news, \.latency), 160)
        }
        print(all)
    }

    private func mean(_ rs: [Result], _ k: KeyPath<Result, Double>) -> Double { rs.map { $0[keyPath: k] }.reduce(0, +) / Double(rs.count) }

    private func table(_ olds: [Result], _ news: [Result], title: String) -> String {
        func worst(_ rs: [Result], _ k: KeyPath<Result, Double>) -> Double { rs.map { $0[keyPath: k] }.max() ?? 0 }
        let rows: [(String, KeyPath<Result, Double>, String)] = [
            ("updates heard / s", \.rate, "%.1f"),
            ("longest gap between arrivals (ms)", \.maxGap, "%.0f"),
            ("sweep: RMS off the intended path at best lag (px)", \.jitter, "%.1f"),
            ("sweep: shake, high-passed residual (px)", \.hfJitter, "%.2f"),
            ("sweep: latency, best-fit lag (ms)", \.latency, "%.0f"),
            ("sweep: biggest frame-to-frame jump (px)", \.maxJump, "%.1f"),
            ("sweep: frames where the dot stood still (%)", \.frozen, "%.1f"),
            ("sweep: stutter, RMS change of per-frame step (px)", \.stutter, "%.2f"),
            ("held still: RMS wander incl. gyro drift (px)", \.stillJitter, "%.2f"),
            ("held still: shake, high-passed (px)", \.stillHF, "%.2f"),
        ]
        func pad(_ s: String, _ n: Int, left: Bool = false) -> String {
            let fill = String(repeating: " ", count: max(0, n - s.count))
            return left ? fill + s : s + fill
        }
        var table = "\nLaser pointer, \(title) (5 seeds × 20 s, 1920 px wide, 60 fps)\n"
        table += pad("", 52) + pad("old", 10, left: true) + pad("new", 10, left: true) + "\n"
        for (name, k, f) in rows {
            table += pad(name, 52) + pad(String(format: f, mean(olds, k)), 10, left: true) + pad(String(format: f, mean(news, k)), 10, left: true) + "\n"
        }
        table += String(format: "worst seed, biggest jump: old %.1f px, new %.1f px (a sweep's own step peaks at ~18 px/frame)\n", worst(olds, \.maxJump), worst(news, \.maxJump))
        return table
    }
}
