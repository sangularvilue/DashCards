import SwiftUI
import Observation
import DashCardsCore

/// What the phone adds on top of the projector picture: the laser pointer's dot, and the
/// blank (black) screen. Fed by RemoteCameraHost; drawn by ProjectorOverlay over every
/// ProjectorView (the projector window or TV, and the small preview on the teacher's screen).
@MainActor @Observable
final class ProjectorOverlayFeed {
    static let shared = ProjectorOverlayFeed()

    /// The projector is blacked out from the phone.
    private(set) var blanked = false
    /// The dot is showing or fading out (the drawing runs only then).
    private(set) var laserLive = false

    // Phones that time their updates: played back evenly a few tens of ms behind the phone
    // (PointerPlayout), so updates that arrive bunched up or late still draw as one movement.
    @ObservationIgnored private var playout = PointerPlayout()
    @ObservationIgnored private var timed = false
    @ObservationIgnored private var stats = ArrivalStats()
    // Older phones (no timing): the dot glides from where it was drawn to the newest point over
    // about one update interval.
    @ObservationIgnored private var from = CGPoint(x: 0.5, y: 0.5)
    @ObservationIgnored private var to = CGPoint(x: 0.5, y: 0.5)
    @ObservationIgnored private var toAt: TimeInterval = 0
    @ObservationIgnored private var interval: TimeInterval = 0.06
    @ObservationIgnored private(set) var on = false
    @ObservationIgnored private var offAt: TimeInterval?
    @ObservationIgnored private var lastHeard: TimeInterval = 0
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    /// How long the dot takes to fade after the teacher lets go.
    static let fade: TimeInterval = 0.35
    /// Nothing from a phone that's holding the dot for this long: it's let go (a lost "off").
    static let stale: TimeInterval = 1.5

    nonisolated static func clock() -> TimeInterval { Date.timeIntervalSinceReferenceDate }

    /// Told when the blank screen turns on or off, so the phone hears about it.
    @ObservationIgnored var onBlankChanged: (() -> Void)?
    /// Told when the dot has gone (syncing waits while it shows).
    @ObservationIgnored var onLaserGone: (() -> Void)?

    func setBlanked(_ b: Bool) {
        guard b != blanked else { return }
        blanked = b
        onBlankChanged?()
    }

    /// A pointer update from the phone.
    func point(_ p: LaserPoint, at t: TimeInterval = clock()) {
        let new = CGPoint(x: p.x, y: p.y)
        let quiet = t - lastHeard > Self.stale
        lastHeard = t
        if p.on {
            if let stamp = p.stamp, let seq = p.seq {
                if !on || !timed || quiet {
                    // A new press (or one after a lost release): appears where the phone says, no glide from an old spot.
                    playout.startOver()
                    stats = ArrivalStats()
                }
                timed = true
                if playout.receive(x: p.x, y: p.y, stamp: stamp, seq: seq, at: t) { stats.heard(at: t) } else { stats.dropped += 1 }
            } else if on {
                from = position(at: t)
                interval = min(0.12, max(0.03, t - toAt))
            } else {
                // Appears where the phone says, no glide from an old spot.
                from = new
                interval = 0.06
            }
            if p.stamp == nil { timed = false }
            to = new
            toAt = t
            on = true
            offAt = nil
            laserLive = true
            watch()
        } else if on {
            // Stops where it's drawn now, and fades.
            from = position(at: t)
            to = from
            toAt = t
            if timed { stats.log(playout) }
            timed = false
            on = false
            offAt = t
            watch()
        }
    }

    /// The phone went away, or the session ended: no dot, no black screen.
    func reset() {
        setBlanked(false)
        if on { point(.off(), at: Self.clock()) }
    }

    /// Where to draw the dot at time `t`, and how strongly (0 = gone).
    func sample(at t: TimeInterval) -> (point: CGPoint, opacity: Double) {
        var released = offAt
        if on, t - lastHeard > Self.stale { released = lastHeard + Self.stale }
        let p = position(at: t)
        guard let released else { return (p, 1) }
        return (p, max(0, 1 - (t - released) / Self.fade))
    }

    private func position(at t: TimeInterval) -> CGPoint {
        if timed, on {
            let p = playout.position(at: t)
            return CGPoint(x: p.x, y: p.y)
        }
        let f = min(1, max(0, (t - toAt) / interval))
        // Ease out, so the dot settles rather than stopping dead at each update.
        let e = 1 - (1 - f) * (1 - f)
        return CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e)
    }

    /// Stops the drawing once the dot has faded (after a release, or when the phone goes quiet).
    private func watch() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let t = Self.clock()
                if self.sample(at: t).opacity <= 0 {
                    if self.on, self.timed { self.stats.log(self.playout) }
                    self.on = false
                    self.timed = false
                    self.laserLive = false
                    self.onLaserGone?()
                    return
                }
            }
        }
    }
}

/// Drawn over the whole projector picture: black when the phone blanks it, and the laser dot.
/// On the small preview (the teacher's screen), a blank shows a label and a way back.
struct ProjectorOverlay: View {
    @State private var feed = ProjectorOverlayFeed.shared

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if feed.blanked {
                    Color.black
                    if size.width < 900 {
                        // A preview, not the projector itself: say why it's black.
                        VStack(spacing: 6) {
                            Text("Projector blanked from the phone").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            Button("Show it again") { feed.setBlanked(false) }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: 0x5FC4C2))
                        }
                        .padding(8)
                    }
                }
                if feed.laserLive {
                    // Every display refresh (60 or 120 Hz). The dot only moves (an offset, drawn
                    // by the compositor), so nothing is laid out again frame to frame.
                    let d = max(6, min(size.width, size.height) * 0.04)
                    TimelineView(.animation(minimumInterval: nil, paused: !feed.laserLive)) { ctx in
                        let s = feed.sample(at: ctx.date.timeIntervalSinceReferenceDate)
                        LaserDot(diameter: d)
                            .offset(x: s.point.x * size.width - d * 1.1, y: s.point.y * size.height - d * 1.1)
                            .opacity(s.opacity)
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(feed.blanked)
        .accessibilityHidden(!feed.blanked)
    }
}

/// A laser pointer's dot: bright red with a white rim and a soft glow, so it shows on white
/// question pages and on dark slides alike.
struct LaserDot: View {
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xFF2D2D).opacity(0.28)).frame(width: diameter * 2.1, height: diameter * 2.1).blur(radius: diameter * 0.35)
            Circle().fill(Color(hex: 0xFF2D2D)).frame(width: diameter, height: diameter)
                .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: max(1, diameter * 0.09)))
            Circle().fill(.white.opacity(0.85)).frame(width: diameter * 0.28, height: diameter * 0.28)
        }
        .frame(width: diameter * 2.2, height: diameter * 2.2)
    }
}

/// How the pointer's updates arrived during one press, for the log ("laser: ..."): the gaps
/// show whether the link stalled, and the playout how often it ran ahead of the updates.
private struct ArrivalStats {
    var count = 0
    var dropped = 0
    var first: TimeInterval?
    var last: TimeInterval?
    var longestGap = 0.0
    /// Gaps over 60 ms (more than two updates' worth): the stalls a viewer would notice.
    var stalls = 0

    mutating func heard(at t: TimeInterval) {
        if let l = last {
            longestGap = max(longestGap, t - l)
            if t - l > 0.06 { stalls += 1 }
        }
        if first == nil { first = t }
        last = t
        count += 1
    }

    func log(_ p: PointerPlayout) {
        guard let first, let last, last > first else { return }
        let rate = Double(count - 1) / (last - first)
        linkLog.info("laser: host heard \(count, privacy: .public) updates (\(rate, format: .fixed(precision: 1), privacy: .public)/s), longest gap \(Int(longestGap * 1000), privacy: .public) ms, \(stalls, privacy: .public) gaps over 60 ms, \(dropped, privacy: .public) out of order; playing \(Int(p.delay * 1000), privacy: .public) ms behind, ran ahead \(p.underruns, privacy: .public) frames")
    }
}
