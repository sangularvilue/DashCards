// Reads a photographed page of a paper test: finds the corner QR codes,
// straightens the page, reads the bubbles and cuts out the written answers.
// Everything happens on this device. Only the written-answer boxes are kept
// as pictures, never the whole page.

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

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
    public var testId: UUID
    public var enrollmentId: UUID
    public var page: Int
    /// How many corner codes were found (3 or 4).
    public var corners: Int
    public var choices: [UUID: BubbleRead]
    /// How dark each bubble was, 0 (paper) to 1 (ink), by item, in option order.
    public var darkness: [UUID: [Double]]
    /// Written answers cut out of the page, as JPEG, by item.
    public var images: [UUID: Data]
    /// Which part of a long answer each image is (essays can run over several pages).
    public var parts: [UUID: Int]

    /// Same page, same student, same bubbles: used to wait for two matching reads.
    public func sameReading(as other: TestPageRead) -> Bool {
        testId == other.testId && enrollmentId == other.enrollmentId && page == other.page && choices == other.choices
    }
}

public enum TestPageReadFailure: Error, Equatable, Sendable {
    /// No DashCards test codes in view.
    case noCodes
    /// Fewer than 3 corners of one page in view.
    case tooFewCorners(found: Int)
    /// A page from a test this device doesn't have (or isn't scanning).
    case otherTest(UUID)
    /// The page number isn't in the test (it was edited after printing?).
    case noSuchPage(Int)
}

public enum PaperPageReader {
    /// Pixels per point of the straightened page.
    public static let scale: CGFloat = 2

    // Bubble thresholds, as darkness above the emptiest bubble of the item.
    /// A filled bubble.
    public static let strongMark = 0.22
    /// A mark worth a second look (a tick, a light fill, an erasure).
    public static let weakMark = 0.09
    /// The darkest an empty bubble (with its grey letter) can be.
    static let emptyCeiling = 0.2

    public struct FoundCode: Sendable {
        public var code: TestPageCode
        /// The code's own corners in image pixels (top-left origin): top left, top right, bottom left, bottom right
        /// as the code reads, so they follow the page however it's turned.
        public var corners: [CGPoint]
        public var center: CGPoint { CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4) }
    }

    /// The DashCards test codes in an image.
    public static func findCodes(in image: CGImage) -> [FoundCode] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return [] }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).compactMap { o in
            guard let text = o.payloadStringValue, let code = TestPageCode(payload: text) else { return nil }
            let pts = [o.topLeft, o.topRight, o.bottomLeft, o.bottomRight].map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }
            return FoundCode(code: code, corners: pts)
        }
    }

    /// Looks again for a code where a page rectangle should be, cropped and enlarged.
    static func findCode(in image: CGImage, near rect: CGRect, toImage t: PageTransform) -> FoundCode? {
        let pts = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY),
                   CGPoint(x: rect.maxX, y: rect.maxY)].map(t.apply)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let side = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard side.isFinite, side > 4 else { return nil }
        let area = CGRect(x: xs.min()! - side * 0.6, y: ys.min()! - side * 0.6, width: side * 2.2, height: side * 2.2)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard area.width > 8, area.height > 8, let cut = image.cropping(to: area) else { return nil }
        let k: CGFloat = side < 160 ? 2 : 1
        var input = cut
        if k > 1 {
            let big = CIImage(cgImage: cut).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
            guard let cg = ciContext.createCGImage(big, from: big.extent) else { return nil }
            input = cg
        }
        return findCodes(in: input).first.map { f in
            var f = f
            f.corners = f.corners.map { CGPoint(x: area.minX + $0.x / k, y: area.minY + $0.y / k) }
            return f
        }
    }

    /// Where a corner code's own corners are on the page (top left, top right, bottom left, bottom right).
    static func pagePoints(corner: Int) -> [CGPoint] {
        let r = TestLayout.qrRect(corner: corner)
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    /// Reads a photographed page. `layout` gives the layout of a test by id (nil if it isn't being scanned).
    /// Set `withImages` to false to skip cutting out written answers (faster, for checking a read is steady).
    public static func read(_ image: CGImage, layout: (UUID) -> TestLayout?, withImages: Bool = true) -> Result<TestPageRead, TestPageReadFailure> {
        let found = findCodes(in: image)
        guard !found.isEmpty else { return .failure(.noCodes) }
        // Group by page; keep one centre per corner.
        var groups = [TestPageCode: [Int: FoundCode]]()
        for f in found {
            var key = f.code
            key.corner = 0
            groups[key, default: [:]][f.code.corner] = f
        }
        guard let (key, firstLook) = groups.max(by: { $0.value.count < $1.value.count }) else { return .failure(.noCodes) }
        var corners = firstLook
        guard corners.count >= 3 else { return .failure(.tooFewCorners(found: corners.count)) }
        guard let layout = layout(key.testId) else { return .failure(.otherTest(key.testId)) }
        guard let page = layout.page(key.page) else { return .failure(.noSuchPage(key.page)) }

        // Each code gives its four corners: 12 or 16 points for a least-squares fit of the page.
        func fit() -> PageTransform? {
            PageTransform(from: corners.keys.sorted().flatMap { pagePoints(corner: $0) }, to: corners.keys.sorted().flatMap { corners[$0]!.corners })
        }
        // A missed corner: look again, closer, where it should be.
        if corners.count == 3, let guess = fit(), let missing = (0..<4).first(where: { corners[$0] == nil }),
           let again = findCode(in: image, near: TestLayout.qrRect(corner: missing), toImage: guess),
           again.code.samePage(as: key), again.code.corner == missing {
            corners[missing] = again
        }
        guard let toImage = fit(),
              let straight = rectify(image, toImage: toImage) else { return .failure(.tooFewCorners(found: corners.count)) }

        var read = TestPageRead(testId: key.testId, enrollmentId: key.enrollmentId, page: key.page, corners: corners.count,
                                choices: [:], darkness: [:], images: [:], parts: [:])
        for region in page.regions {
            if region.kind.isBubbled {
                let (r, d) = readBubbles(region, in: straight.gray)
                read.choices[region.itemId] = r
                read.darkness[region.itemId] = d
            } else if withImages, let box = region.answerRect,
                      let jpeg = crop(straight.color, rect: box.insetBy(dx: -8, dy: -8)) {
                read.images[region.itemId] = jpeg
                read.parts[region.itemId] = region.part
            }
        }
        return .success(read)
    }

    // MARK: Straightening

    struct Straightened {
        var color: CGImage
        var gray: GrayImage
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// The page, straightened to `scale` pixels per point, in colour and grey.
    static func rectify(_ image: CGImage, toImage t: PageTransform) -> Straightened? {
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
        guard let color = ciContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: W, height: H), format: .RGBA8,
                                                  colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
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
        return (classify(darkness), darkness)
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

    /// Cuts a rectangle (page points) out of the straightened page as JPEG.
    static func crop(_ page: CGImage, rect: CGRect) -> Data? {
        let px = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: page.width, height: page.height))
        guard !px.isEmpty, let cut = page.cropping(to: px) else { return nil }
        return jpeg(cut)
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
