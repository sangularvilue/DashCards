import CoreGraphics
import XCTest
import DashCardsCore

/// How long the card reader takes, and how many cards it finds, at the sizes a 4K camera frame could be
/// shrunk to. A classroom: clutter, and 4 rows of 9 cards from the back of the room (small) to the front.
/// Run it with `DASHCARDS_BENCH=1 swift test -c release --filter CardReadingResolutionBench`
/// (BENCH_BASE / BENCH_STEP: code side of the back row and the step per row, in 4K pixels;
/// BENCH_CLUTTER: how many clutter boxes). The results are written up at FrameWorker.maxSide in the app.
final class CardReadingResolutionBench: XCTestCase {
    /// A classroom at 4K: clutter, and cards from the front row (big) to the back (small).
    static func classroom4K(cards: Int = 36, seed: UInt64 = 7) -> (GrayImage, [Int]) {
        let W = 3840, H = 2160
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        var rng = seed
        func rnd() -> CGFloat { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((rng >> 33) % 1_000_000) / 1_000_000 }
        ctx.setFillColor(gray: 0.45, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for _ in 0..<Int(ProcessInfo.processInfo.environment["BENCH_CLUTTER"] ?? "400")! {
            ctx.setFillColor(gray: rnd(), alpha: 1)
            ctx.fill(CGRect(x: rnd() * CGFloat(W), y: rnd() * CGFloat(H), width: 10 + rnd() * 200, height: 10 + rnd() * 200))
        }
        var nums = [Int]()
        let cols = 9, rows = cards / cols
        for r in 0..<rows { for c in 0..<cols {
            let n = r * cols + c + 1
            nums.append(n)
            // Row 0 = back of the room (top of the frame, small), last row = front.
            let side = CGFloat(Int(ProcessInfo.processInfo.environment["BENCH_BASE"] ?? "44")! + r * Int(ProcessInfo.processInfo.environment["BENCH_STEP"] ?? "60")!)
            let cx = (CGFloat(c) + 0.5) * CGFloat(W) / CGFloat(cols), cy = CGFloat(H) - (CGFloat(r) + 0.5) * CGFloat(H) / CGFloat(rows)
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: (rnd() - 0.5) * 0.4)
            let cell = side / CGFloat(CodeFamily.standard.size)
            ctx.setFillColor(gray: 0.97, alpha: 1)
            ctx.fill(CGRect(x: -side / 2 - 1.5 * cell, y: -side / 2 - 1.5 * cell, width: side + 3 * cell, height: side + 3 * cell))
            ctx.translateBy(x: -side / 2, y: side / 2)
            ctx.scaleBy(x: cell, y: -cell)
            ctx.setFillColor(gray: 0.1, alpha: 1)
            ctx.addPath(CardArt.codePath(card: n))
            ctx.fillPath(using: .winding)
            ctx.restoreGState()
        } }
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        // Sensor-ish blur: 3x3 box.
        var px = [UInt8](repeating: 0, count: W * H)
        for y in 1..<(H - 1) { for x in 1..<(W - 1) {
            var s = 0
            for dy in -1...1 { for dx in -1...1 { s += Int(data[(y + dy) * W + x + dx]) } }
            px[y * W + x] = UInt8(s / 9)
        } }
        return (GrayImage(width: W, height: H, pixels: px), nums)
    }

    /// Nearest-neighbour shrink to `maxSide` on the long side (what the camera code does, by whole steps).
    static func resample(_ g: GrayImage, maxSide: Int) -> GrayImage {
        let k = Double(max(g.width, g.height)) / Double(maxSide)
        if k <= 1 { return g }
        let ow = Int(Double(g.width) / k), oh = Int(Double(g.height) / k)
        var px = [UInt8](repeating: 0, count: ow * oh)
        for y in 0..<oh { let sy = Int(Double(y) * k) * g.width; for x in 0..<ow { px[y * ow + x] = g.pixels[sy + Int(Double(x) * k)] } }
        return GrayImage(width: ow, height: oh, pixels: px)
    }

    func testBench() throws {
        guard ProcessInfo.processInfo.environment["DASHCARDS_BENCH"] != nil else { throw XCTSkip("benchmark: set DASHCARDS_BENCH=1") }
        let (full, nums) = Self.classroom4K()
        let d = CardDetector()
        for side in [1920, 2560, 3200, 3840] {
            let img = Self.resample(full, maxSide: side)
            _ = d.detect(img)
            var times = [Double]()
            var found = 0
            for _ in 0..<7 {
                let t0 = ContinuousClock.now
                let dets = d.detect(img)
                let dt = ContinuousClock.now - t0
                times.append(Double(dt.components.attoseconds) / 1e15 + Double(dt.components.seconds) * 1000)
                found = Set(dets.map(\.card)).intersection(nums).count
            }
            times.sort()
            print("BENCH \(img.width)x\(img.height): \(found)/\(nums.count) cards, median \(String(format: "%.1f", times[3])) ms, min \(String(format: "%.1f", times[0]))")
        }
    }
}
