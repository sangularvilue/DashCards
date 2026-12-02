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

    // The dot glides from where it was drawn to the newest point over about one update
    // interval, so 15–20 updates a second look smooth at 60 frames a second.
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

    func setBlanked(_ b: Bool) {
        guard b != blanked else { return }
        blanked = b
        onBlankChanged?()
    }

    /// A pointer update from the phone.
    func point(_ p: LaserPoint, at t: TimeInterval = clock()) {
        let new = CGPoint(x: p.x, y: p.y)
        lastHeard = t
        if p.on {
            if on {
                from = position(at: t)
                interval = min(0.12, max(0.03, t - toAt))
            } else {
                // Appears where the phone says, no glide from an old spot.
                from = new
                interval = 0.06
            }
            to = new
            toAt = t
            on = true
            offAt = nil
            laserLive = true
            watch()
        } else if on {
            from = position(at: t)
            to = from
            toAt = t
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
                    self.on = false
                    self.laserLive = false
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
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: !feed.laserLive)) { ctx in
                        let s = feed.sample(at: ctx.date.timeIntervalSinceReferenceDate)
                        LaserDot(diameter: max(6, min(size.width, size.height) * 0.04))
                            .position(x: s.point.x * size.width, y: s.point.y * size.height)
                            .opacity(s.opacity)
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
