// Reads a photographed page of a paper test: finds the four corner codes,
// straightens the page, reads the bubbles and cuts out the written answers.
// Everything happens on this device. Only the written-answer boxes (and
// bubbled questions the teacher has to check) are kept as pictures, never the whole page.

import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// What the scanner made of one bubbled item.
public struct BubbleRead: Hashable, Sendable {
    /// The filled option, or nil if none (or too many) were filled.
    public var choice: Int?
    /// Two strong marks, or only a faint one: the teacher should look.
    public var needsReview: Bool
    public init(choice: Int?, needsReview: Bool) {
        self.choice = choice
        self.needsReview = needsReview
    }
}

/// One page, read.
public struct TestPageRead: Sendable {
    /// What the corner codes say.
    public var id: TestPageID
    /// The test of the layout the page was read with.
    public var testId: UUID
    public var choices: [UUID: BubbleRead]
    /// How dark each bubble was, 0 (paper) to 1 (ink), by item, in option order.
    public var darkness: [UUID: [Double]]
    /// Written answers cut out of the page, as JPEG, by item; and, for bubbled items the
    /// teacher has to check (two marks, a faint one), the question as the student marked it.
    public var images: [UUID: Data]
    /// Which part of a long answer each image is (essays can run over several pages).
    public var parts: [UUID: Int]
    /// Pixels per page point of the pictures in `images` (more when the photo had the detail for it).
    public var imageScale: CGFloat = PaperPageReader.scale

    public var testNumber: Int { id.testNumber }
    public var card: Int { id.card }
    public var period: Int { id.period }
    public var page: Int { id.page }

    /// Same page, same student, same bubbles: used to wait for two matching reads.
    public func sameReading(as other: TestPageRead) -> Bool {
        id == other.id && testId == other.testId && choices == other.choices
    }
}

public enum TestPageReadFailure: Error, Equatable, Sendable {
    /// No DashCards codes in view.
    case noCodes
    /// Some codes in view, but not all four corners of one page.
    case tooFewCorners(found: Int)
    /// A page this device has no layout for (another course's test, an unknown class or card…).
    case noLayout(TestPageID)
    /// The page number isn't in the test (it was edited after printing?).
    case noSuchPage(TestPageID)
}

public enum PaperPageReader {
    /// Pixels per point of the straightened page the bubbles are read from.
    public static let scale: CGFloat = 2
    /// Most pixels per point for the written-answer pictures: 3 is 216 dpi, enough for handwriting
    /// (2 is only 144 dpi). Used when the photo has that much detail (a 4K frame or a camera still);
    /// a smaller photo gets cut-outs at its own resolution, down to `scale`, as more pixels would add nothing.
    public static let maxImageScale: CGFloat = 3
    /// JPEG quality of the written-answer pictures (their paper whitened first). At 216 dpi an essay box
    /// written full (a third of a page) is about 200 KB and a short answer 60 KB: fine to sync over Bluetooth.
    public static let imageQuality: Double = 0.6
    /// Photos are shrunk to about this many pixels on the long side to look for codes (the answers are cut from the full photo).
    public static let detectionSize = 2000

    // Bubble thresholds, as darkness above the emptiest bubble of the item.
    /// A filled bubble.
    public static let strongMark = 0.22
    /// A mark worth a second look (a tick, a light fill, an erasure).
    public static let weakMark = 0.09
    /// The darkest an empty bubble (with its grey letter) can be.
    static let emptyCeiling = 0.2

    /// A DashCards code seen in a photo.
    public struct FoundCode: Sendable {
        /// The card number it shows.
        public var number: Int
        /// Its corners in image pixels (top-left origin), clockwise from its own top left as printed,
        /// so they follow the page however it's turned.
        public var corners: [CGPoint]
        public var center: CGPoint { CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4) }
        /// Which way the code's top points in the image (unit length).
        public var up: CGVector {
            let dx = (corners[0].x + corners[1].x - corners[2].x - corners[3].x) / 2
            let dy = (corners[0].y + corners[1].y - corners[2].y - corners[3].y) / 2
            let l = max(hypot(dx, dy), 1e-9)
            return CGVector(dx: dx / l, dy: dy / l)
        }
        /// Mean length of its sides, in pixels.
        public var side: CGFloat {
            (0..<4).map { hypot(corners[($0 + 1) % 4].x - corners[$0].x, corners[($0 + 1) % 4].y - corners[$0].y) }.reduce(0, +) / 4
        }
    }

    /// A page found in a photo: its four corner codes and where the page lies.
    public struct FoundPage: Sendable {
        public var id: TestPageID
        public var codes: [TestLayout.Corner: FoundCode]
        /// Page points to image pixels.
        public var toImage: PageTransform
        /// The page's corners in the image: top left, top right, bottom right, bottom left (for drawing an outline).
        public var outline: [CGPoint] {
            let s = TestLayout.pageSize
            return [CGPoint(x: 0, y: 0), CGPoint(x: s.width, y: 0), CGPoint(x: s.width, y: s.height), CGPoint(x: 0, y: s.height)].map(toImage.apply)
        }
    }

    /// Every DashCards code in an image. Large photos are searched shrunk; corners come back in the photo's pixels.
    public static func findCodes(in image: CGImage) -> [FoundCode] {
        let long = max(image.width, image.height)
        let k = long > detectionSize ? CGFloat(detectionSize) / CGFloat(long) : 1
        guard let gray = grayImage(image, scale: k) else { return [] }
        // Codes are never tiny on a page photo; skipping small shapes skips most of the printed text.
        let detector = CardDetector(minSize: max(14, Int(CGFloat(max(gray.width, gray.height)) / 90)))
        return detector.detectEveryCode(gray).map { d in
            let q = d.corners.map { CGPoint(x: ($0.x + 0.5) / k - 0.5, y: ($0.y + 0.5) / k - 0.5) }
            // The detector reports which letter edge points up; from that, which outline corner is the code's own top left.
            let turns = (topEdge(q) - d.answer + 4) % 4
            return FoundCode(number: d.card, corners: (0..<4).map { q[(turns + $0) % 4] })
        }
    }

    /// The outline edge (from corner k to k + 1) that points most nearly up in the image, as the detector decides it.
    static func topEdge(_ q: [CGPoint]) -> Int {
        let c = CGPoint(x: q.map(\.x).reduce(0, +) / 4, y: q.map(\.y).reduce(0, +) / 4)
        var best = 0, bestUp = -CGFloat.infinity
        for e in 0..<4 {
            let mx = (q[e].x + q[(e + 1) % 4].x) / 2 - c.x, my = (q[e].y + q[(e + 1) % 4].y) / 2 - c.y
            let up = -my / max(hypot(mx, my), 1e-9)
            if up > bestUp { bestUp = up; best = e }
        }
        return best
    }

    /// The page among some codes: four codes turned the same way, in the shape of the page's corners.
    /// With more than one page in view, the biggest (nearest) wins.
    public static func findPage(among codes: [FoundCode]) -> Result<FoundPage, TestPageReadFailure> {
        guard !codes.isEmpty else { return .failure(.noCodes) }
        // Only the biggest few, in case the frame is full of cards.
        let codes = Array(codes.sorted { $0.side > $1.side }.prefix(12))
        var best: (page: FoundPage, area: CGFloat)?
        var mostAlike = 1
        let n = codes.count
        for a in 0..<n {
            var alike = 1
            for b in 0..<n where b != a && dot(codes[a].up, codes[b].up) > 0.75 { alike += 1 }
            mostAlike = max(mostAlike, alike)
        }
        guard n >= 4 else { return .failure(.tooFewCorners(found: min(3, mostAlike))) }
        for a in 0..<n {
            for b in (a + 1)..<n {
                for c in (b + 1)..<n {
                    for d in (c + 1)..<n {
                        guard let page = pageFrom([codes[a], codes[b], codes[c], codes[d]]) else { continue }
                        let o = page.outline
                        let area = abs((o[2].x - o[0].x) * (o[3].y - o[1].y) - (o[3].x - o[1].x) * (o[2].y - o[0].y)) / 2
                        if best == nil || area > best!.area { best = (page, area) }
                    }
                }
            }
        }
        guard let best else { return .failure(.tooFewCorners(found: min(3, mostAlike))) }
        return .success(best.page)
    }

    /// Four codes as a page's corners, if they can be: turned the same way (within about 40°; perspective bends them a
    /// little), of roughly similar size, and placed like the corners of a page (a perspective fit through all 16 of
    /// their corners lands close: this is what rules out loose cards).
    static func pageFrom(_ four: [FoundCode]) -> FoundPage? {
        var ux: CGFloat = 0, uy: CGFloat = 0
        for f in four { ux += f.up.dx; uy += f.up.dy }
        let l = hypot(ux, uy)
        guard l > 0 else { return nil }
        let up = CGVector(dx: ux / l, dy: uy / l)
        guard four.allSatisfy({ dot($0.up, up) > 0.75 }) else { return nil }
        let sides = four.map(\.side)
        guard let small = sides.min(), let big = sides.max(), small > 0, big / small < 3.5 else { return nil }
        // Where each code sits in the page's own frame: right is up turned a quarter clockwise (y grows down).
        let right = CGVector(dx: -up.dy, dy: up.dx)
        let mid = CGPoint(x: four.map(\.center.x).reduce(0, +) / 4, y: four.map(\.center.y).reduce(0, +) / 4)
        let frame = four.map { f -> (x: CGFloat, y: CGFloat) in
            let v = CGVector(dx: f.center.x - mid.x, dy: f.center.y - mid.y)
            return (dot(v, right), -dot(v, up))
        }
        func pick(_ score: ((x: CGFloat, y: CGFloat)) -> CGFloat) -> Int { frame.indices.max { score(frame[$0]) < score(frame[$1]) }! }
        let byCorner: [TestLayout.Corner: Int] = [
            .topLeft: pick { -$0.x - $0.y }, .topRight: pick { $0.x - $0.y },
            .bottomLeft: pick { -$0.x + $0.y }, .bottomRight: pick { $0.x + $0.y },
        ]
        guard Set(byCorner.values).count == 4 else { return nil }
        let corners = TestLayout.Corner.allCases
        let src = corners.flatMap { TestLayout.codeCorners($0) }
        let dst = corners.flatMap { four[byCorner[$0]!].corners }
        guard let t = PageTransform(from: src, to: dst) else { return nil }
        // How far the fit misses the codes' corners, against the size of a code.
        var err: CGFloat = 0
        for (s, d) in zip(src, dst) {
            let p = t.apply(s)
            err += (p.x - d.x) * (p.x - d.x) + (p.y - d.y) * (p.y - d.y)
        }
        let rms = (err / CGFloat(src.count)).squareRoot()
        guard rms.isFinite, rms < 0.12 * sides.reduce(0, +) / 4 else { return nil }
        let codes = byCorner.mapValues { four[$0] }
        let id = TestPageID(numbers: codes.mapValues(\.number))
        return FoundPage(id: id, codes: codes, toImage: t)
    }

    static func dot(_ a: CGVector, _ b: CGVector) -> CGFloat { a.dx * b.dx + a.dy * b.dy }

    /// Reads a photographed page. `layout` gives the layout for a page by what its codes say (nil if it isn't
    /// being scanned): the test by number, laid out with the settings it was printed with and the style of
    /// the student with that card in that period.
    /// Set `withImages` to false to skip cutting out written answers (faster, for checking a read is steady).
    public static func read(_ image: CGImage, layout: (TestPageID) -> TestLayout?, withImages: Bool = true) -> Result<TestPageRead, TestPageReadFailure> {
        let found: FoundPage
        switch findPage(among: findCodes(in: image)) {
        case .success(let f): found = f
        case .failure(let e): return .failure(e)
        }
        guard let layout = layout(found.id) else { return .failure(.noLayout(found.id)) }
        guard let page = layout.page(found.id.page) else { return .failure(.noSuchPage(found.id)) }
        guard let straight = rectify(image, toImage: found.toImage) else { return .failure(.tooFewCorners(found: 4)) }
        // The written answers are cut from a straightened copy as detailed as the photo allows.
        let k = withImages ? imageScale(for: found.toImage) : scale
        let cutouts = k > scale ? (rectifiedColor(image, toImage: found.toImage, scale: k) ?? straight.color) : straight.color
        let kCut = CGFloat(cutouts.width) / TestLayout.pageSize.width
        func crop(_ rect: CGRect) -> Data? { Self.crop(cutouts, rect: rect, scale: kCut) }

        var read = TestPageRead(id: found.id, testId: layout.testId, choices: [:], darkness: [:], images: [:], parts: [:], imageScale: kCut)
        for region in page.regions {
            if region.kind.isBubbled {
                let (r, d) = readBubbles(region, in: straight.gray)
                read.choices[region.itemId] = r
                read.darkness[region.itemId] = d
                // A mark the teacher has to judge: keep a picture of the question as the student marked it.
                if withImages, r.needsReview, let jpeg = crop(region.frame.insetBy(dx: -8, dy: -6)) {
                    read.images[region.itemId] = jpeg
                    read.parts[region.itemId] = region.part
                }
            } else if withImages, let box = region.answerRect,
                      let jpeg = crop(box.insetBy(dx: -8, dy: -8)) {
                read.images[region.itemId] = jpeg
                read.parts[region.itemId] = region.part
            }
        }
        return .success(read)
    }

    /// An image in grey, `scale` times its size.
    static func grayImage(_ image: CGImage, scale k: CGFloat) -> GrayImage? {
        let w = max(1, Int((CGFloat(image.width) * k).rounded())), h = max(1, Int((CGFloat(image.height) * k).rounded()))
        var px = [UInt8](repeating: 255, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? GrayImage(width: w, height: h, pixels: px) : nil
    }

    // MARK: Straightening

    struct Straightened {
        var color: CGImage
        var gray: GrayImage
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Pixels per page point the photo has (where the page is nearest, so no part of it is shrunk),
    /// kept between `scale` and `maxImageScale` and rounded to a quarter.
    public static func imageScale(for t: PageTransform) -> CGFloat {
        let s = TestLayout.pageSize
        let o = [CGPoint(x: 0, y: 0), CGPoint(x: s.width, y: 0), CGPoint(x: s.width, y: s.height), CGPoint(x: 0, y: s.height)].map(t.apply)
        func ratio(_ a: Int, _ b: Int, _ points: CGFloat) -> CGFloat { hypot(o[b].x - o[a].x, o[b].y - o[a].y) / points }
        let k = max(ratio(0, 1, s.width), ratio(3, 2, s.width), ratio(0, 3, s.height), ratio(1, 2, s.height))
        guard k.isFinite else { return scale }
        return min(maxImageScale, max(scale, (k * 4).rounded(.down) / 4))
    }

    /// The page, straightened to `scale` pixels per point, in colour and grey.
    static func rectify(_ image: CGImage, toImage t: PageTransform) -> Straightened? {
        guard let color = rectifiedColor(image, toImage: t, scale: scale) else { return nil }
        let W = color.width, H = color.height
        var px = [UInt8](repeating: 255, count: W * H)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(color, in: CGRect(x: 0, y: 0, width: W, height: H))
            return true
        }
        guard ok else { return nil }
        return Straightened(color: color, gray: GrayImage(width: W, height: H, pixels: px))
    }

    /// The page, straightened to `scale` pixels per point, in colour.
    static func rectifiedColor(_ image: CGImage, toImage t: PageTransform, scale: CGFloat) -> CGImage? {
        let size = TestLayout.pageSize
        let h = CGFloat(image.height)
        // CoreImage puts the origin bottom left.
        func ci(_ p: CGPoint) -> CIVector {
            let q = t.apply(p)
            return CIVector(x: q.x, y: h - q.y)
        }
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(ci(CGPoint(x: 0, y: 0)), forKey: "inputTopLeft")
        filter.setValue(ci(CGPoint(x: size.width, y: 0)), forKey: "inputTopRight")
        filter.setValue(ci(CGPoint(x: 0, y: size.height)), forKey: "inputBottomLeft")
        filter.setValue(ci(CGPoint(x: size.width, y: size.height)), forKey: "inputBottomRight")
        guard let out = filter.outputImage, out.extent.width > 1, out.extent.height > 1, out.extent.width.isFinite else { return nil }
        let W = Int(size.width * scale), H = Int(size.height * scale)
        let scaled = out
            .transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(W) / out.extent.width, y: CGFloat(H) / out.extent.height))
            .composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: W, height: H)))
        return ciContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: W, height: H), format: .RGBA8,
                                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: Bubbles

    /// Reads the bubbles of one item from the straightened grey page.
    public static func readBubbles(_ region: TestLayout.Region, in gray: GrayImage, scale: CGFloat = PaperPageReader.scale) -> (BubbleRead, [Double]) {
        let bubbles = region.bubbles
        guard !bubbles.isEmpty else { return (BubbleRead(choice: nil, needsReview: false), []) }
        let paper = paperLevel(around: region, in: gray, scale: scale)

        // Fine alignment: slide the printed circles over the picture until they sit on the printed outlines.
        var best = (score: -Double.infinity, dx: CGFloat(0), dy: CGFloat(0))
        var dy: CGFloat = -5
        while dy <= 5 {
            var dx: CGFloat = -5
            while dx <= 5 {
                var s = 0.0
                for b in bubbles {
                    let c = CGPoint(x: b.center.x + dx, y: b.center.y + dy)
                    s += ringLevel(c, radius: b.radius * 1.5, gray, scale) - ringLevel(c, radius: b.radius, gray, scale)
                }
                // Prefer small moves when the fit is flat.
                s -= Double(abs(dx) + abs(dy)) * 0.05
                if s > best.score { best = (s, dx, dy) }
                dx += 0.5
            }
            dy += 0.5
        }

        let darkness = bubbles.map { b -> Double in
            let c = CGPoint(x: b.center.x + best.dx, y: b.center.y + best.dy)
            let mean = diskLevel(c, radius: b.radius * 0.66, gray, scale)
            return max(0, min(1, (paper - mean) / max(paper, 40)))
        }
        let strokes = bubbles.map { b in
            inkShare(CGPoint(x: b.center.x + best.dx, y: b.center.y + best.dy), radius: b.radius * 0.8, paper: paper, gray, scale)
        }
        return (classify(darkness, strokes: strokes), darkness)
    }

    /// A tick or a cross through a bubble: this share of the inside crossed by dark strokes.
    public static let strokeMark = 0.07
    /// Below this, a bubble has no strokes in it (stray dust, a pencil tip touching it).
    static let noStrokes = 0.025

    /// Decides which bubble is marked from how dark each one is and, when none is filled in, from the
    /// pen or pencil strokes in each (`strokes`, the share of the bubble crossed by dark lines): a tick
    /// or a cross in one bubble is an answer too. Ticks in several is two answers, for the teacher to check.
    public static func classify(_ darkness: [Double], strokes: [Double]) -> BubbleRead {
        let read = classify(darkness)
        // A bubble filled in wins; ticks only decide when nothing is.
        let empty = min(darkness.min() ?? 0, emptyCeiling)
        guard strokes.count == darkness.count, (darkness.max() ?? 0) - empty < strongMark else { return read }
        let ticked = strokes.indices.filter { strokes[$0] >= strokeMark }
        guard !ticked.isEmpty else { return read }
        if ticked.count > 1 { return BubbleRead(choice: nil, needsReview: true) }
        let others = strokes.indices.filter { $0 != ticked[0] }.map { strokes[$0] }.max() ?? 0
        return BubbleRead(choice: ticked[0], needsReview: others >= noStrokes)
    }

    /// The share of a disk (page points) covered by dark ink: darker than the grey letter printed in the bubble.
    static func inkShare(_ c: CGPoint, radius: CGFloat, paper: Double, _ g: GrayImage, _ scale: CGFloat) -> Double {
        let r = radius * scale, cx = c.x * scale, cy = c.y * scale
        let dark = paper * 0.5
        var inked = 0.0, n = 0.0
        var y = Int((cy - r).rounded(.down))
        while CGFloat(y) <= cy + r {
            var x = Int((cx - r).rounded(.down))
            while CGFloat(x) <= cx + r {
                let ddx = CGFloat(x) + 0.5 - cx, ddy = CGFloat(y) + 0.5 - cy
                if ddx * ddx + ddy * ddy <= r * r, x >= 0, y >= 0, x < g.width, y < g.height {
                    if Double(g.pixels[y * g.width + x]) < dark { inked += 1 }
                    n += 1
                }
                x += 1
            }
            y += 1
        }
        return n > 0 ? inked / n : 0
    }

    /// Decides which bubble is filled from how dark each one is.
    public static func classify(_ darkness: [Double]) -> BubbleRead {
        guard let lightest = darkness.min() else { return BubbleRead(choice: nil, needsReview: false) }
        let empty = min(lightest, emptyCeiling)
        let marks = darkness.map { $0 - empty }
        let order = marks.indices.sorted { marks[$0] > marks[$1] }
        let top = marks[order[0]]
        let second = order.count > 1 ? marks[order[1]] : 0
        if top < weakMark { return BubbleRead(choice: nil, needsReview: false) }          // left blank
        if second >= strongMark && second > top * 0.6 {                                      // two filled
            return BubbleRead(choice: nil, needsReview: true)
        }
        if top < strongMark { return BubbleRead(choice: order[0], needsReview: true) }      // only a faint mark
        return BubbleRead(choice: order[0], needsReview: second >= weakMark)                 // a clear winner (an erasure nearby gets a look)
    }

    /// Mean grey level along a circle (page points).
    static func ringLevel(_ c: CGPoint, radius: CGFloat, _ g: GrayImage, _ scale: CGFloat) -> Double {
        let n = 40
        var sum = 0.0
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * .pi
            sum += sample(CGPoint(x: c.x + radius * CGFloat(cos(a)), y: c.y + radius * CGFloat(sin(a))), g, scale)
        }
        return sum / Double(n)
    }

    /// Mean grey level inside a disk (page points).
    static func diskLevel(_ c: CGPoint, radius: CGFloat, _ g: GrayImage, _ scale: CGFloat) -> Double {
        let r = radius * scale, cx = c.x * scale, cy = c.y * scale
        var sum = 0.0, n = 0.0
        var y = Int((cy - r).rounded(.down))
        while CGFloat(y) <= cy + r {
            var x = Int((cx - r).rounded(.down))
            while CGFloat(x) <= cx + r {
                let ddx = CGFloat(x) + 0.5 - cx, ddy = CGFloat(y) + 0.5 - cy
                if ddx * ddx + ddy * ddy <= r * r, x >= 0, y >= 0, x < g.width, y < g.height {
                    sum += Double(g.pixels[y * g.width + x])
                    n += 1
                }
                x += 1
            }
            y += 1
        }
        return n > 0 ? sum / n : 255
    }

    static func sample(_ p: CGPoint, _ g: GrayImage, _ scale: CGFloat) -> Double {
        let x = Int(p.x * scale), y = Int(p.y * scale)
        guard x >= 0, y >= 0, x < g.width, y < g.height else { return 255 }
        return Double(g.pixels[y * g.width + x])
    }

    /// How light the paper is around an item (a high percentile, so print and pencil don't count).
    static func paperLevel(around region: TestLayout.Region, in g: GrayImage, scale: CGFloat) -> Double {
        let r = region.bubbles.map(\.rect).reduce(region.bubbles[0].rect) { $0.union($1) }.insetBy(dx: -14, dy: -8)
        var values = [UInt8]()
        let x0 = max(0, Int(r.minX * scale)), x1 = min(g.width - 1, Int(r.maxX * scale))
        let y0 = max(0, Int(r.minY * scale)), y1 = min(g.height - 1, Int(r.maxY * scale))
        guard x1 > x0, y1 > y0 else { return 255 }
        var y = y0
        while y <= y1 {
            var x = x0
            while x <= x1 { values.append(g.pixels[y * g.width + x]); x += 2 }
            y += 2
        }
        values.sort()
        return Double(values[min(values.count - 1, values.count * 9 / 10)])
    }

    // MARK: Written answers

    /// Cuts a rectangle (page points) out of a page straightened to `scale` pixels per point, as JPEG.
    static func crop(_ page: CGImage, rect: CGRect, scale: CGFloat = PaperPageReader.scale) -> Data? {
        let px = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: page.width, height: page.height))
        guard !px.isEmpty, let cut = page.cropping(to: px) else { return nil }
        return jpeg(whitenPaper(cut) ?? cut, quality: imageQuality)
    }

    /// Brightens a cut-out so its paper is plain white, the way a document scanner does: the paper's
    /// grain and the camera's noise go (they're most of a JPEG's size at this resolution), and the
    /// writing keeps its contrast (every colour is scaled by the same factor; only the paper clips).
    static func whitenPaper(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let rowBytes = ctx.bytesPerRow
        // The paper: the brightness most of the box has (answer boxes are mostly blank paper).
        var histogram = [Int](repeating: 0, count: 256)
        for y in stride(from: 0, to: h, by: 2) {
            let row = px + y * rowBytes
            for x in stride(from: 0, to: w, by: 2) {
                let i = x * 4
                histogram[(Int(row[i]) * 77 + Int(row[i + 1]) * 150 + Int(row[i + 2]) * 29) >> 8] += 1
            }
        }
        let total = histogram.reduce(0, +)
        var seen = 0, paper = 255
        for v in 0..<256 {
            seen += histogram[v]
            if seen * 10 >= total * 6 { paper = v; break }
        }
        // Too dark to be paper (a box full of ink, a shadow): leave it as it is.
        guard paper >= 80 else { return nil }
        // Anything within ~8% of the paper becomes white.
        let gain = 255 / (Double(paper) * 0.92)
        guard gain > 1.001 else { return nil }
        var lut = [UInt8](repeating: 255, count: 256)
        for v in 0..<256 { lut[v] = UInt8(min(255, (Double(v) * gain).rounded())) }
        lut.withUnsafeBufferPointer { lut in
            for y in 0..<h {
                let row = px + y * rowBytes
                for i in 0..<(w * 4) where i & 3 != 3 { row[i] = lut[Int(row[i])] }
            }
        }
        return ctx.makeImage()
    }

    public static func jpeg(_ image: CGImage, quality: Double = 0.75) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// Maps page points to image pixels: a perspective transform from 4 points, or an affine one from 3.
public struct PageTransform: Sendable {
    /// Row-major 3×3, with m[8] = 1.
    var m: [Double]

    /// 4 or more points: a perspective transform (least squares when there are more than 4). 3 points: affine.
    public init?(from src: [CGPoint], to dst: [CGPoint]) {
        guard src.count == dst.count, src.count >= 3 else { return nil }
        // Work in units near 1 so the equations stay well conditioned.
        let ks = Double(max(src.map { max(abs($0.x), abs($0.y)) }.max() ?? 1, 1))
        let kd = Double(max(dst.map { max(abs($0.x), abs($0.y)) }.max() ?? 1, 1))
        let s = src.map { (Double($0.x) / ks, Double($0.y) / ks) }, d = dst.map { (Double($0.x) / kd, Double($0.y) / kd) }
        var n: [Double]
        if src.count >= 4 {
            // u = (a x + b y + c) / (g x + h y + 1), v = (d x + e y + f) / (g x + h y + 1), solved by normal equations.
            var ata = [[Double]](repeating: [Double](repeating: 0, count: 8), count: 8)
            var atb = [Double](repeating: 0, count: 8)
            for i in s.indices {
                let (x, y) = s[i], (u, v) = d[i]
                for (row, rhs) in [([x, y, 1, 0, 0, 0, -u * x, -u * y], u), ([0, 0, 0, x, y, 1, -v * x, -v * y], v)] {
                    for r in 0..<8 {
                        atb[r] += row[r] * rhs
                        for c in 0..<8 { ata[r][c] += row[r] * row[c] }
                    }
                }
            }
            guard let h = Self.solve(ata, atb) else { return nil }
            n = h + [1]
        } else {
            let rows = s.prefix(3).map { [$0.0, $0.1, 1] }
            guard let a = Self.solve(rows, d.prefix(3).map(\.0)), let b = Self.solve(rows, d.prefix(3).map(\.1)) else { return nil }
            n = a + b + [0, 0, 1]
        }
        // Undo the scaling: H = diag(kd, kd, 1) · N · diag(1/ks, 1/ks, 1).
        m = [n[0] * kd / ks, n[1] * kd / ks, n[2] * kd,
             n[3] * kd / ks, n[4] * kd / ks, n[5] * kd,
             n[6] / ks, n[7] / ks, n[8]]
    }

    public func apply(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        let w = m[6] * x + m[7] * y + m[8]
        return CGPoint(x: (m[0] * x + m[1] * y + m[2]) / w, y: (m[3] * x + m[4] * y + m[5]) / w)
    }

    /// Gaussian elimination with partial pivoting.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        var m = a.enumerated().map { $0.element + [b[$0.offset]] }
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), abs(m[pivot][col]) > 1e-12 else { return nil }
            m.swapAt(col, pivot)
            for r in 0..<n where r != col {
                let f = m[r][col] / m[col][col]
                if f != 0 { for c in col...n { m[r][c] -= f * m[col][c] } }
            }
        }
        return (0..<n).map { m[$0][n] / m[$0][$0] }
    }
}
