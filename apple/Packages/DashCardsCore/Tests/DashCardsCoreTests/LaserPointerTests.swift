import XCTest
@testable import DashCardsCore

/// A seeded random source, so every run sees the same "hand" and the same link.
struct SeededRandom {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
    mutating func uniform(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
    /// Normal, mean 0, standard deviation 1.
    mutating func gaussian() -> Double {
        let u = max(1e-12, next()), v = next()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

final class LaserPointerTests: XCTestCase {
    // MARK: One Euro filter

    private func std(_ v: [Double]) -> Double {
        let m = v.reduce(0, +) / Double(v.count)
        return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot()
    }

    func testOneEuroStillnessRemovesMostJitter() {
        var rng = SeededRandom(1)
        var f = OneEuroFilter(PointerSteadiness.normal.filter)
        var input = [Double](), output = [Double]()
        for i in 0..<400 {
            let x = 0.5 + 0.003 * rng.gaussian()
            let y = f.filter(x, at: Double(i) / 100)
            if i >= 100 { input.append(x); output.append(y) }
        }
        XCTAssertLessThan(std(output), std(input) * 0.3, "a still hand should barely move the dot")
    }

    func testOneEuroStepResponseLagIsBounded() {
        for s in PointerSteadiness.allCases {
            var f = OneEuroFilter(s.filter)
            for i in 0..<50 { _ = f.filter(0.2, at: Double(i) / 100) }
            // The aim jumps 0.3 of the screen; the dot should be 90% of the way there quickly.
            var reached: Double?
            for i in 50..<200 {
                let t = Double(i) / 100
                if f.filter(0.5, at: t) >= 0.47, reached == nil { reached = t - 0.5 }
            }
            XCTAssertNotNil(reached)
            XCTAssertLessThanOrEqual(reached ?? 1, 0.06, "\(s) steadiness lags a fast move too much")
        }
    }

    func testOneEuroIsDeterministicAndIgnoresRepeatedTimes() {
        func run() -> [Double] {
            var rng = SeededRandom(7)
            var f = OneEuroFilter(.init(minCutoff: 1, beta: 10))
            return (0..<100).map { f.filter(rng.next(), at: Double($0) / 60) }
        }
        XCTAssertEqual(run(), run())
        var f = OneEuroFilter(.init(minCutoff: 1, beta: 10))
        _ = f.filter(0.1, at: 1)
        XCTAssertEqual(f.filter(0.9, at: 1), 0.1, "no time passed: nothing changes (and no division by zero)")
    }

    // MARK: Smoother (2-D, with the dead zone)

    func testSmootherHoldsStillAndFollowsASweep() {
        var rng = SeededRandom(3)
        var s = PointerSmoother(steadiness: .normal)
        s.reset(to: (0.4, 0.6), at: 0)
        // Tremor smaller than the dead zone after filtering: the dot doesn't move at all.
        var outs = [(x: Double, y: Double)]()
        for i in 1...300 {
            outs.append(s.update(x: 0.4 + 0.0015 * rng.gaussian(), y: 0.6 + 0.0015 * rng.gaussian(), at: Double(i) / 100))
        }
        let late = outs.suffix(200)
        let spread = late.map { abs($0.x - late.first!.x) + abs($0.y - late.first!.y) }.max() ?? 1
        XCTAssertLessThan(spread, 0.002, "a held dot shouldn't shimmer")
        // A steady sweep at a screen a second: the dot keeps up within a few px.
        s.reset(to: (0.1, 0.5), at: 0)
        var last = (x: 0.1, y: 0.5)
        for i in 1...50 { last = s.update(x: 0.1 + Double(i) / 100, y: 0.5, at: Double(i) / 100) }
        XCTAssertEqual(last.x, 0.6, accuracy: 0.02)
        XCTAssertEqual(last.y, 0.5, accuracy: 1e-9)
    }

    func testSteadinessOrdersFromLightToHeavy() {
        func stillJitter(_ st: PointerSteadiness) -> Double {
            var rng = SeededRandom(11)
            var s = PointerSmoother(steadiness: st)
            var xs = [Double]()
            for i in 0..<500 {
                let o = s.update(x: 0.5 + 0.004 * rng.gaussian(), y: 0.5, at: Double(i) / 100)
                if i > 100 { xs.append(o.x) }
            }
            return std(xs)
        }
        XCTAssertGreaterThan(stillJitter(.low), stillJitter(.normal))
        XCTAssertGreaterThan(stillJitter(.normal), stillJitter(.high))
    }

    // MARK: Aim

    func testTurnBetweenAttitudes() {
        let a = LaserAim.Quaternion.rotation(axis: (0, 1, 0), angle: 0.7)
        // A further small turn about the phone's own z axis shows up as a turn about z.
        let b = a * LaserAim.Quaternion.rotation(axis: (0, 0, 1), angle: 0.05)
        let r = LaserAim.turn(from: a, to: b)
        XCTAssertEqual(r.x, 0, accuracy: 1e-9)
        XCTAssertEqual(r.y, 0, accuracy: 1e-9)
        XCTAssertEqual(r.z, 0.05, accuracy: 1e-9)
        let none = LaserAim.turn(from: a, to: a)
        XCTAssertEqual(none.x + none.y + none.z, 0)
    }

    func testStepMatchesTheGyroMapping() {
        // Phone flat, screen up (gravity along −z): turning left (positive about +z) moves the dot left.
        let span = 40 * Double.pi / 180
        let left = LaserAim.step(turn: (0, 0, 0.01), gravity: (0, 0, -1), span: span, aspect: 16.0 / 9.0)
        XCTAssertLessThan(left.dx, 0)
        XCTAssertEqual(left.dy, 0)
        // Tipping the top up (positive about +x) moves the dot up.
        let up = LaserAim.step(turn: (0.01, 0, 0), gravity: (0, 0, -1), span: span, aspect: 16.0 / 9.0)
        XCTAssertLessThan(up.dy, 0)
        XCTAssertEqual(up.dy, -0.01 / span * 16 / 9, accuracy: 1e-12)
    }

    // MARK: Messages

    /// What hosts before the timing do with a pointer message: the first 5 bytes after the type.
    private func oldHostDecode(_ d: Data) -> (on: Bool, x: Double, y: Double)? {
        let b = [UInt8](d)
        guard b.first == 4, b.count >= 6 else { return nil }
        return (b[1] & 1 != 0, Double(UInt16(b[2]) << 8 | UInt16(b[3])) / 65535, Double(UInt16(b[4]) << 8 | UInt16(b[5])) / 65535)
    }

    func testTimedPointerRoundTripAndOldHosts() {
        let timed = LaserPoint(x: 0.31, y: 0.77, stamp: 65_500, seq: 255)
        let data = CameraMessage.pointer(timed).encoded()
        XCTAssertEqual(data.count, 1 + LaserPoint.timedLength)
        XCTAssertEqual(CameraMessage(data), .pointer(timed.quantized))
        guard case let .pointer(back)? = CameraMessage(data) else { return XCTFail() }
        XCTAssertEqual(back.stamp, 65_500)
        XCTAssertEqual(back.seq, 255)
        // An old host sees the same dot, on.
        let old = oldHostDecode(data)
        XCTAssertEqual(old?.on, true)
        XCTAssertEqual(old?.x ?? 0, 0.31, accuracy: 1.0 / 65535)
        XCTAssertEqual(old?.y ?? 0, 0.77, accuracy: 1.0 / 65535)
        // ...and off stays off.
        var off = LaserPoint.off(at: 0.2, 0.2)
        off.stamp = 9
        off.seq = 1
        XCTAssertEqual(oldHostDecode(CameraMessage.pointer(off).encoded())?.on, false)
        XCTAssertEqual(CameraMessage(CameraMessage.pointer(off).encoded()), .pointer(off.quantized))
        // Untimed (older phones): no timing read; later additions after the timing are skipped.
        let plain = LaserPoint(x: 0.5, y: 0.5)
        guard case let .pointer(p)? = CameraMessage(CameraMessage.pointer(plain).encoded()) else { return XCTFail() }
        XCTAssertNil(p.stamp)
        XCTAssertNil(p.seq)
        XCTAssertEqual(CameraMessage(data + Data([1, 2, 3])), .pointer(timed.quantized))
        // Flagged as timed but cut short: the dot still reads, without timing.
        guard case let .pointer(cut)? = CameraMessage(data.prefix(7)) else { return XCTFail() }
        XCTAssertNil(cut.stamp)
        // A timing needs both halves.
        XCTAssertNil(LaserPoint(x: 0, y: 0, stamp: 3).stamp)
    }

    func testTimedPointerFitsOneBluetoothPacket() {
        // Sealed (+28) and with the packet header (+1): one packet on any link that has
        // agreed on a bigger MTU than the 23-byte minimum (Apple devices agree 185+).
        let code = PairingCode.random()
        let sealed = code.seal(CameraMessage.pointer(LaserPoint(x: 0.1, y: 0.2, stamp: 1, seq: 1)).encoded())
        XCTAssertEqual(sealed.count + 1, 38)
        XCTAssertEqual(Packets.split(sealed, maxLength: 64).count, 1)
        XCTAssertEqual(Packets.split(sealed, maxLength: 182).count, 1)
    }

    func testPointerClock() {
        XCTAssertEqual(PointerClock.stamp(1.2345), 1234)
        XCTAssertEqual(PointerClock.stamp(65.537), 1)
        XCTAssertTrue(PointerClock.isNewer(0, than: 255))
        XCTAssertTrue(PointerClock.isNewer(5, than: 4))
        XCTAssertFalse(PointerClock.isNewer(4, than: 4))
        XCTAssertFalse(PointerClock.isNewer(3, than: 4))
    }

    // MARK: Host playout

    /// Phone clock 100 s behind the host; one-way delay `lag`.
    private func feed(_ p: inout PointerPlayout, t: Double, x: Double, seq: UInt8, lag: Double = 0.02) {
        p.receive(x: x, y: 0.5, stamp: PointerClock.stamp(t), seq: seq, at: t + 100 + lag)
    }

    func testPlayoutInterpolatesBehindThePhone() {
        var p = PointerPlayout()
        // A steady sweep, 40 updates a second, constant delay: the offset is found exactly.
        var seq: UInt8 = 0
        for i in 0..<40 {
            feed(&p, t: Double(i) * 0.025, x: 0.1 + Double(i) * 0.01, seq: seq)
            seq &+= 1
        }
        XCTAssertEqual(p.offset ?? 0, 100.02, accuracy: 0.0011)
        // Drawn `delay` behind the phone, on the line between the samples.
        let host = 100.02 + 0.9
        var x = 0.0
        for k in 0...30 { x = p.position(at: host - 0.3 + Double(k) * 0.01).x }
        let phoneT = host - (p.offset ?? 0) - p.delay
        XCTAssertEqual(x, 0.1 + phoneT / 0.025 * 0.01, accuracy: 0.003)
    }

    func testPlayoutDropsOutOfOrderAndDuplicates() {
        var p = PointerPlayout()
        feed(&p, t: 1.000, x: 0.1, seq: 10)
        feed(&p, t: 1.050, x: 0.3, seq: 12)
        XCTAssertFalse(p.receive(x: 0.9, y: 0.5, stamp: PointerClock.stamp(1.025), seq: 11, at: 101.08))
        XCTAssertFalse(p.receive(x: 0.9, y: 0.5, stamp: PointerClock.stamp(1.050), seq: 12, at: 101.09))
        XCTAssertEqual(p.samples.map(\.x), [0.1, 0.3])
        // Sequence numbers wrap.
        XCTAssertTrue(p.receive(x: 0.4, y: 0.5, stamp: PointerClock.stamp(1.075), seq: 13, at: 101.1))
    }

    func testPlayoutClockOffsetTakesTheQuickestArrival() {
        var p = PointerPlayout()
        var rng = SeededRandom(5)
        for i in 0..<48 {
            let t = Double(i) * 0.025
            feed(&p, t: t, x: 0.5, seq: UInt8(i), lag: i == 17 ? 0.008 : rng.uniform(0.015, 0.06))
        }
        XCTAssertEqual(p.offset ?? 0, 100.008, accuracy: 0.0011)
        XCTAssertGreaterThanOrEqual(p.delay, p.minDelay)
        XCTAssertLessThanOrEqual(p.delay, p.maxDelay)
    }

    func testPlayoutUnwrapsTheSixteenBitClock() {
        var p = PointerPlayout()
        // Across the 65.536 s wrap.
        for (i, t) in [65.48, 65.505, 65.53, 65.555, 65.58].enumerated() {
            feed(&p, t: t, x: 0.1 * Double(i + 1), seq: UInt8(i))
        }
        XCTAssertEqual(p.samples.count, 5)
        let ts = p.samples.map(\.t)
        XCTAssertEqual(zip(ts.dropFirst(), ts).map { $0 - $1 }.max() ?? 0, 0.025, accuracy: 0.0015)
        // After a long quiet spell (a few minutes between presses) it still finds its place.
        p.startOver()
        feed(&p, t: 65.58 + 200, x: 0.7, seq: 5)
        XCTAssertEqual(p.samples.count, 1)
        XCTAssertEqual(p.offset ?? 0, 100.02, accuracy: 0.0011)
    }

    func testPlayoutUnderrunEasesToTheNewestAndRecovers() {
        var p = PointerPlayout()
        for i in 0..<20 { feed(&p, t: Double(i) * 0.025, x: 0.2 + Double(i) * 0.01, seq: UInt8(i)) }
        // The updates stop: the dot carries on, slowing from its speed (0.4/s) to a stop over `maxExtrapolation`,
        // then comes to rest there, without flying further.
        var maxX = 0.0, x = 0.0
        for k in 0..<60 {
            x = p.position(at: 100.02 + 0.3 + Double(k) / 60).x
            maxX = max(maxX, x)
        }
        let rest = 0.39 + 0.4 * p.maxExtrapolation / 2
        XCTAssertEqual(x, rest, accuracy: 0.001)
        XCTAssertLessThan(maxX, rest + 0.005)
        XCTAssertGreaterThan(p.underruns, 0)
        // With no carrying on, it rests on the newest sample.
        var q = PointerPlayout()
        q.maxExtrapolation = 0
        for i in 0..<20 { feed(&q, t: Double(i) * 0.025, x: 0.2 + Double(i) * 0.01, seq: UInt8(i)) }
        var qx = 0.0
        for k in 0..<60 { qx = q.position(at: 100.02 + 0.3 + Double(k) / 60).x }
        XCTAssertEqual(qx, 0.39, accuracy: 0.001)
        // A gap, then updates again: the dot moves on smoothly (no jump bigger than the move per frame).
        var prev = x
        var biggest = 0.0
        var next = 20
        for k in 0..<60 {
            let now = 100.02 + 1.5 + Double(k) / 60
            // Updates arrive as they would: each 20 ms after the phone sent it.
            while next < 60, 100.02 + 1.5 + Double(next - 20) * 0.025 <= now {
                feed(&p, t: 1.5 + Double(next - 20) * 0.025, x: 0.39 + Double(next - 20) * 0.005, seq: UInt8(next))
                next += 1
            }
            let nx = p.position(at: now).x
            biggest = max(biggest, abs(nx - prev))
            prev = nx
        }
        XCTAssertLessThan(biggest, 0.02)
        XCTAssertTrue(prev.isFinite)
    }

    func testPlayoutFirstSampleShowsAtOnce() {
        var p = PointerPlayout()
        feed(&p, t: 3, x: 0.8, seq: 0)
        XCTAssertEqual(p.position(at: 103.02).x, 0.8)
        XCTAssertEqual(p.position(at: 103.04).x, 0.8)
    }
}
