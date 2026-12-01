// Finds printed answer cards in a grayscale frame.
// A faithful port of src/detector/detect.ts (the web app's reader); both must
// pass the same test frames in Tests/DashCardsCoreTests/Vectors.
//
// Pipeline: local min/max threshold -> connected dark and light regions ->
// outlines grouped by the light region they border -> quadrilateral (with a
// straight-line fallback when a thumb touches the code) -> sample the cell
// grid -> match against the code family.

import Foundation

public struct Point: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct Detection: Sendable {
    public var card: Int
    /// 0...3 for A...D: the letter on the edge pointing up.
    public var answer: Int
    /// Cells that disagreed with the card's code (0 = perfect read).
    public var errors: Int
    /// How much better this reading fits than the next-best one.
    public var margin: Double
    /// Code corners in image pixels, clockwise.
    public var corners: [Point]
}

public struct MatchPolicy: Sendable {
    public var maxErrors: Int
    public var minMargin: Float
    public init(maxErrors: Int, minMargin: Float) { self.maxErrors = maxErrors; self.minMargin = minMargin }
    /// Up to 3 mismatched cells, but only with a clear winner (see DESIGN.md).
    public static let standard = MatchPolicy(maxErrors: 3, minMargin: 1.5)
}

/// An 8-bit grayscale image.
public struct GrayImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count >= width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

public final class CardDetector: @unchecked Sendable {
    public let family: CodeFamily
    public var policy: MatchPolicy
    public var minSize: Int
    public var minContrast: Int
    private let matcher: Matcher
    /// Most outlines per frame to try the straight-side fallback on.
    public var fallbackLimit = 40
    /// Reusable pixel -> point index map for splitting outlines (all zero between uses).
    private var chainIndex = [Int32]()
    nonisolated(unsafe) public static var profile = false

    public init(family: CodeFamily = .standard, policy: MatchPolicy = .standard, minSize: Int = 14, minContrast: Int = 20) {
        self.family = family
        self.policy = policy
        self.minSize = minSize
        self.minContrast = minContrast
        self.matcher = Matcher(family)
    }

    /// Read every card in the image. `allowed` limits matching to the class roster.
    public func detect(_ img: GrayImage, allowed: Set<Int>? = nil) -> [Detection] {
        detect(img, allowed: allowed, everyCode: false)
    }

    /// Every code in the image, even several of the same card (a printed test page can carry
    /// card 1 in three corners). Codes are told apart by where they are, not by card.
    public func detectEveryCode(_ img: GrayImage, allowed: Set<Int>? = nil) -> [Detection] {
        detect(img, allowed: allowed, everyCode: true)
    }

    private func detect(_ img: GrayImage, allowed: Set<Int>?, everyCode: Bool) -> [Detection] {
        let w = img.width, h = img.height
        return img.pixels.withUnsafeBufferPointer { gray -> [Detection] in
            var clock = ContinuousClock.now
            func lap(_ name: String) { if Self.profile { let n = ContinuousClock.now; print("  \(name): \(n - clock)"); clock = n } }
            let bin = threshold(gray, w, h)
            lap("threshold")
            let black = components(bin, w, h, target: 1)
            let white = components(bin, w, h, target: 0)
            lap("components")
            let minSizeD = Double(minSize)
            var cand = [Bool](repeating: false, count: w * h + 1)
            for b in black.blobs {
                let bw = b.maxx - b.minx + 1, bh = b.maxy - b.miny + 1
                if Double(max(bw, bh)) < minSizeD || Double(min(bw, bh)) < minSizeD * 0.35 || Double(b.count) < minSizeD * 3 { continue }
                cand[Int(b.root)] = true
            }
            // Outline pixels, grouped by which light region they border.
            // Stored as an array of arrays (appends happen in place) plus a key index.
            var groupIndex = [Int: Int]()
            var groupKeys = [Int]()
            var groupPts = [[Int32]]()
            var cachedKey = -1, cachedGroup = 0
            black.labels.withUnsafeBufferPointer { bl in
                white.labels.withUnsafeBufferPointer { wl in
                    for y in 0..<h {
                        let row = y * w
                        for x in 0..<w {
                            let i = row + x
                            if bin[i] != 1 { continue }
                            let br = Int(bl[i])
                            if !cand[br] { continue }
                            var lastKey = -1
                            for k in 0..<4 {
                                let j: Int
                                switch k {
                                case 0: j = x > 0 ? i - 1 : -1
                                case 1: j = x < w - 1 ? i + 1 : -1
                                case 2: j = y > 0 ? i - w : -1
                                default: j = y < h - 1 ? i + w : -1
                                }
                                if j < 0 || bin[j] != 0 { continue }
                                let key = br * 16_777_216 + Int(wl[j])
                                if key == lastKey { continue }
                                lastKey = key
                                let g: Int
                                if key == cachedKey {
                                    g = cachedGroup
                                } else if let existing = groupIndex[key] {
                                    g = existing
                                } else {
                                    g = groupPts.count
                                    groupIndex[key] = g
                                    groupKeys.append(key)
                                    groupPts.append([])
                                }
                                cachedKey = key
                                cachedGroup = g
                                groupPts[g].append(Int32(x))
                                groupPts[g].append(Int32(y))
                            }
                        }
                    }
                }
            }

            lap("groups \(groupKeys.count)")
            var found = [Int: Detection]()
            var every = [Detection]()
            func tryQuad(_ quad: [Point], _ pts: [Point]) -> Bool {
                let refined = refineQuad(quad, pts)
                let q = quadOk(refined, minSizeD) ? refined : quad
                guard let vals = sampleCode(gray, w, h, q) else { return false }
                guard let m = matcher.match(vals, allowed: allowed),
                      m.errors <= policy.maxErrors, m.margin >= policy.minMargin else { return false }
                let det = Detection(
                    card: m.card,
                    answer: answerFromTurns(q, m.turns),
                    errors: m.errors,
                    margin: (Double(m.margin) * 100).rounded() / 100,
                    corners: q.map { Point(($0.x * 10).rounded() / 10, ($0.y * 10).rounded() / 10) }
                )
                if everyCode {
                    // The same code seen through another outline: keep the better read.
                    let c = quadCenter(det.corners), side = hypot(det.corners[1].x - det.corners[0].x, det.corners[1].y - det.corners[0].y)
                    if let k = every.firstIndex(where: { hypot(quadCenter($0.corners).x - c.x, quadCenter($0.corners).y - c.y) < side * 0.5 }) {
                        if every[k].errors > det.errors { every[k] = det }
                    } else {
                        every.append(det)
                    }
                    return true
                }
                if let prev = found[m.card], prev.errors <= det.errors { return true }
                found[m.card] = det
                return true
            }

            var tSplit = Duration.zero, tHull = Duration.zero, tTry = Duration.zero, tLines = Duration.zero
            var nChains = 0, nLines = 0, nTries = 0
            var fallback = [(pts: [Point], key: Int)]()
            for (g, key) in groupKeys.enumerated() {
                let flat = groupPts[g]
                if Double(flat.count / 2) < minSizeD * 2.4 { continue }
                let c0 = ContinuousClock.now
                let chains = splitChains(flat, w, h)
                tSplit += ContinuousClock.now - c0
                for pts in chains {
                    nChains += 1
                    let n = pts.count
                    if Double(n) < minSizeD * 2.4 { continue }
                    var minx = Double.infinity, maxx = -Double.infinity, miny = Double.infinity, maxy = -Double.infinity
                    for p in pts {
                        minx = min(minx, p.x); maxx = max(maxx, p.x)
                        miny = min(miny, p.y); maxy = max(maxy, p.y)
                    }
                    if maxx - minx < minSizeD * 0.35 || maxy - miny < minSizeD * 0.35 { continue }
                    let c1 = ContinuousClock.now
                    let hull = convexHull(pts)
                    let rough = hullToQuad(hull)
                    tHull += ContinuousClock.now - c1
                    if let rough, quadOk(rough, minSizeD), polyArea(rough) >= polyArea(hull) * 0.8 {
                        let c2 = ContinuousClock.now
                        nTries += 1
                        let ok = tryQuad(rough, pts)
                        tTry += ContinuousClock.now - c2
                        if ok { continue }
                    }
                    // Something dark may be touching the code: look for its straight
                    // sides later, if there's time.
                    if n > 4000 || Double(n) < minSizeD * 3.2 { continue }
                    fallback.append((pts, key))
                }
            }
            // Straight-side fallback, largest outlines first, within a fixed budget per
            // frame. A code with a hand attached has a big outline; the tracker sees
            // each card many times, so a card skipped this frame gets another chance.
            fallback.sort { $0.pts.count > $1.pts.count }
            let c3 = ContinuousClock.now
            for (pts, key) in fallback.prefix(fallbackLimit) {
                nLines += 1
                var tries = 0
                for q in quadsFromLines(pts, minSizeD, seed: UInt32((key + pts.count) % 2_147_483_647)) {
                    tries += 1
                    if tries > 60 { break }
                    if tryQuad(q, pts) { break }
                }
            }
            tLines += ContinuousClock.now - c3
            if Self.profile { print("  split \(tSplit) hull \(tHull) try(\(nTries)) \(tTry) lines(\(nLines)) \(tLines) chains \(nChains)") }
            lap("quads")
            if everyCode { return every.sorted { ($0.card, $0.corners[0].y, $0.corners[0].x) < ($1.card, $1.corners[0].y, $1.corners[0].x) } }
            return found.values.sorted { $0.card < $1.card }
        }
    }

    // MARK: - Threshold

    private func threshold(_ gray: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int) -> [UInt8] {
        let tile = 4
        let tw = (w + tile - 1) / tile, th = (h + tile - 1) / tile
        var tmin = [UInt8](repeating: 255, count: tw * th)
        var tmax = [UInt8](repeating: 0, count: tw * th)
        var dmin = [UInt8](repeating: 0, count: tw * th)
        var dmax = [UInt8](repeating: 0, count: tw * th)
        var bin = [UInt8](repeating: 0, count: w * h)
        let minContrast = self.minContrast
        tmin.withUnsafeMutableBufferPointer { tmin in
        tmax.withUnsafeMutableBufferPointer { tmax in
        dmin.withUnsafeMutableBufferPointer { dmin in
        dmax.withUnsafeMutableBufferPointer { dmax in
        bin.withUnsafeMutableBufferPointer { bin in
            for y in 0..<h {
                let trow = (y / tile) * tw, row = y * w
                for x in 0..<w {
                    let v = gray[row + x], t = trow + x / tile
                    if v < tmin[t] { tmin[t] = v }
                    if v > tmax[t] { tmax[t] = v }
                }
            }
            // Widen each tile's range with its neighbours so edges between tiles behave.
            for ty in 0..<th {
                for tx in 0..<tw {
                    var lo: UInt8 = 255, hi: UInt8 = 0
                    for yy in max(0, ty - 1)...min(th - 1, ty + 1) {
                        for xx in max(0, tx - 1)...min(tw - 1, tx + 1) {
                            let k = yy * tw + xx
                            if tmin[k] < lo { lo = tmin[k] }
                            if tmax[k] > hi { hi = tmax[k] }
                        }
                    }
                    dmin[ty * tw + tx] = lo
                    dmax[ty * tw + tx] = hi
                }
            }
            for y in 0..<h {
                let trow = (y / tile) * tw, row = y * w
                for x in 0..<w {
                    let t = trow + x / tile
                    let lo = Int(dmin[t]), hi = Int(dmax[t])
                    if hi - lo < minContrast { continue }
                    if Int(gray[row + x]) * 2 < lo + hi { bin[row + x] = 1 }
                }
            }
        }}}}}
        return bin
    }

    // MARK: - Connected regions

    private struct Blob { var root: Int32; var count: Int; var minx: Int; var maxx: Int; var miny: Int; var maxy: Int }

    private func components(_ bin: [UInt8], _ w: Int, _ h: Int, target: UInt8) -> (labels: [Int32], blobs: [Blob]) {
        var labels = [Int32](repeating: 0, count: w * h)
        var parent = [Int32](repeating: 0, count: 4096)
        var next: Int32 = 1
        bin.withUnsafeBufferPointer { bin in
            labels.withUnsafeMutableBufferPointer { labels in
                func find(_ a0: Int32) -> Int32 {
                    var a = a0
                    while parent[Int(a)] != a {
                        parent[Int(a)] = parent[Int(parent[Int(a)])]
                        a = parent[Int(a)]
                    }
                    return a
                }
                for y in 0..<h {
                    let row = y * w
                    for x in 0..<w {
                        let i = row + x
                        if bin[i] != target { continue }
                        let left: Int32 = x > 0 ? labels[i - 1] : 0
                        let up: Int32 = y > 0 ? labels[i - w] : 0
                        if left == 0 && up == 0 {
                            if Int(next) >= parent.count { parent.append(contentsOf: [Int32](repeating: 0, count: parent.count)) }
                            parent[Int(next)] = next
                            labels[i] = next
                            next += 1
                        } else if left != 0 && up != 0 && left != up {
                            let a = find(left), b = find(up)
                            if a != b {
                                if a < b { parent[Int(b)] = a } else { parent[Int(a)] = b }
                            }
                            labels[i] = a < b ? a : b
                        } else {
                            labels[i] = left != 0 ? left : up
                        }
                    }
                }
                // Flatten parents once, then relabel every pixel with its root.
                for l in 1..<Int(next) { parent[l] = find(Int32(l)) }
                for i in 0..<(w * h) where labels[i] != 0 { labels[i] = parent[Int(labels[i])] }
            }
        }
        var blobIndex = [Int32](repeating: -1, count: Int(next))
        var blobs = [Blob]()
        labels.withUnsafeBufferPointer { labels in
            for y in 0..<h {
                let row = y * w
                for x in 0..<w {
                    let r = labels[row + x]
                    if r == 0 { continue }
                    let k = Int(blobIndex[Int(r)])
                    if k >= 0 {
                        blobs[k].count += 1
                        if x < blobs[k].minx { blobs[k].minx = x }
                        if x > blobs[k].maxx { blobs[k].maxx = x }
                        if y < blobs[k].miny { blobs[k].miny = y }
                        if y > blobs[k].maxy { blobs[k].maxy = y }
                    } else {
                        blobIndex[Int(r)] = Int32(blobs.count)
                        blobs.append(Blob(root: r, count: 1, minx: x, maxx: x, miny: y, maxy: y))
                    }
                }
            }
        }
        return (labels, blobs)
    }

    /// Split outline pixels (flat x,y list) into 8-connected chains.
    private func splitChains(_ flat: [Int32], _ w: Int, _ h: Int) -> [[Point]] {
        let n = flat.count / 2
        if chainIndex.count != w * h { chainIndex = [Int32](repeating: 0, count: w * h) }
        var parent = Array(0..<n)
        func find(_ a0: Int) -> Int {
            var a = a0
            while parent[a] != a { parent[a] = parent[parent[a]]; a = parent[a] }
            return a
        }
        var out = [[Point]]()
        chainIndex.withUnsafeMutableBufferPointer { index in
            for k in 0..<n { index[Int(flat[2 * k + 1]) * w + Int(flat[2 * k])] = Int32(k + 1) }
            for k in 0..<n {
                let x = Int(flat[2 * k]), y = Int(flat[2 * k + 1])
                for (dx, dy) in [(1, 0), (-1, 1), (0, 1), (1, 1)] {
                    let xx = x + dx, yy = y + dy
                    if xx < 0 || xx >= w || yy >= h { continue }
                    let j = Int(index[yy * w + xx]) - 1
                    if j < 0 { continue }
                    let a = find(k), b = find(j)
                    if a != b { parent[a] = b }
                }
            }
            var chains = [Int: Int]()
            for k in 0..<n {
                let r = find(k)
                let p = Point(Double(flat[2 * k]), Double(flat[2 * k + 1]))
                if let c = chains[r] { out[c].append(p) } else {
                    chains[r] = out.count
                    out.append([p])
                }
            }
            for k in 0..<n { index[Int(flat[2 * k + 1]) * w + Int(flat[2 * k])] = 0 }
        }
        return out
    }

    // MARK: - Sampling

    private static let offsets: [(Double, Double)] = [(0, 0), (-0.22, -0.22), (0.22, -0.22), (-0.22, 0.22), (0.22, 0.22)]

    private func sampleCell(_ gray: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int, _ H: [Double], _ cx: Int, _ cy: Int) -> Double {
        var s = 0.0
        for (ox, oy) in Self.offsets {
            let p = applyH(H, Double(cx) + 0.5 + ox, Double(cy) + 0.5 + oy)
            let v = bilinear(gray, w, h, p.x, p.y)
            if v < 0 { return -1 }
            s += v
        }
        return s / Double(Self.offsets.count)
    }

    /// Cell values normalised to 0 (ink) ... 1 (paper), or nil if this isn't a clean code.
    private func sampleCode(_ gray: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int, _ quad: [Point]) -> [Float]? {
        let S = family.size
        let H = homography(quad, size: Double(S))
        var raw = [Double](repeating: 0, count: S * S)
        var fixedVals = [Double]()
        for i in 0..<(S * S) {
            let v = sampleCell(gray, w, h, H, i % S, i / S)
            if v < 0 { return nil }
            raw[i] = v
            if family.fixed[i] { fixedVals.append(v) }
        }
        var outside = [Double]()
        for k in 0..<S {
            for (cx, cy) in [(k, -1), (k, S), (-1, k), (S, k)] {
                let v = sampleCell(gray, w, h, H, cx, cy)
                if v < 0 { return nil }
                outside.append(v)
            }
        }
        let sorted = raw.sorted()
        let dark = Array(sorted.prefix(max(4, Int(Double(sorted.count) * 0.4))))
        let black = dark[dark.count >> 1]
        let white = outside.sorted()[outside.count >> 1]
        if white - black < Double(minContrast) { return nil }
        let thr = (black + white) / 2
        if fixedVals.filter({ $0 > thr }).count > 3 { return nil }
        if Double(outside.filter({ $0 < thr }).count) > Double(outside.count) * 0.3 { return nil }
        let span = white - black
        return raw.map { Float(min(1, max(0, ($0 - black) / span))) }
    }
}

// MARK: - Geometry (free functions, shared with tests)

@inline(__always) func cross(_ o: Point, _ a: Point, _ b: Point) -> Double {
    (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
}

func convexHull(_ points: [Point]) -> [Point] {
    if points.count < 3 { return points }
    let pts = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
    var lower = [Point]()
    for p in pts {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
        lower.append(p)
    }
    var upper = [Point]()
    for p in pts.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
        upper.append(p)
    }
    upper.removeLast()
    lower.removeLast()
    return lower + upper
}

func polyArea(_ p: [Point]) -> Double {
    var s = 0.0
    for i in 0..<p.count {
        let a = p[i], b = p[(i + 1) % p.count]
        s += a.x * b.y - b.x * a.y
    }
    return s / 2
}

func hullToQuad(_ hull: [Point]) -> [Point]? {
    if hull.count < 4 { return nil }
    var bi = 0, bj = 1, bd = -1.0
    for i in 0..<hull.count {
        for j in (i + 1)..<hull.count {
            let dx = hull[i].x - hull[j].x, dy = hull[i].y - hull[j].y
            let d = dx * dx + dy * dy
            if d > bd { bd = d; bi = i; bj = j }
        }
    }
    let p1 = hull[bi], p2 = hull[bj]
    var pos: Point?, neg: Point?
    var posD = 0.0, negD = 0.0
    for p in hull {
        let c = cross(p1, p2, p)
        if c > posD { posD = c; pos = p } else if c < negD { negD = c; neg = p }
    }
    guard let pos, let neg else { return nil }
    var quad = [p1, pos, p2, neg]
    if polyArea(quad) < 0 { quad = [p1, neg, p2, pos] }
    return quad
}

struct Line { var nx: Double; var ny: Double; var d: Double }

func lineIntersect(_ a: Line, _ b: Line) -> Point? {
    let det = a.nx * b.ny - a.ny * b.nx
    if abs(det) < 1e-9 { return nil }
    return Point((a.d * b.ny - a.ny * b.d) / det, (a.nx * b.d - a.d * b.nx) / det)
}

func refineQuad(_ quad: [Point], _ edgePts: [Point]) -> [Point] {
    let cx = (quad[0].x + quad[1].x + quad[2].x + quad[3].x) / 4
    let cy = (quad[0].y + quad[1].y + quad[2].y + quad[3].y) / 4
    var lines = [Line]()
    for k in 0..<4 {
        let a = quad[k], b = quad[(k + 1) % 4]
        let dx = b.x - a.x, dy = b.y - a.y
        let len = (dx * dx + dy * dy).squareRoot()
        if len < 1 { return quad }
        let ux = dx / len, uy = dy / len
        var nx = -uy, ny = ux
        let tol = max(1.5, len * 0.04)
        var sx = 0.0, sy = 0.0, n = 0
        var sel = [Point]()
        for p in edgePts {
            let rx = p.x - a.x, ry = p.y - a.y
            let t = (rx * ux + ry * uy) / len
            if t < 0.12 || t > 0.88 { continue }
            if abs(rx * nx + ry * ny) > tol { continue }
            sel.append(p); sx += p.x; sy += p.y; n += 1
        }
        var mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2
        if n >= 4 {
            mx = sx / Double(n); my = sy / Double(n)
            var sxx = 0.0, sxy = 0.0, syy = 0.0
            for p in sel {
                let ex = p.x - mx, ey = p.y - my
                sxx += ex * ex; sxy += ex * ey; syy += ey * ey
            }
            let theta = 0.5 * atan2(2 * sxy, sxx - syy)
            nx = -sin(theta); ny = cos(theta)
        }
        if (mx - cx) * nx + (my - cy) * ny < 0 { nx = -nx; ny = -ny }
        lines.append(Line(nx: nx, ny: ny, d: mx * nx + my * ny + 0.5))
    }
    var out = [Point]()
    for k in 0..<4 {
        guard let p = lineIntersect(lines[(k + 3) % 4], lines[k]) else { return quad }
        let moved = hypot(p.x - quad[k].x, p.y - quad[k].y)
        let side = hypot(quad[(k + 1) % 4].x - quad[k].x, quad[(k + 1) % 4].y - quad[k].y)
        if moved > 3 + side * 0.08 { return quad }
        out.append(p)
    }
    return out
}

public func homography(_ dst: [Point], size: Double) -> [Double] {
    homography(from: [Point(0, 0), Point(size, 0), Point(size, size), Point(0, size)], to: dst)
}

public func homography(from src: [Point], to dst: [Point]) -> [Double] {
    var A = [[Double]]()
    for i in 0..<4 {
        let x = src[i].x, y = src[i].y, u = dst[i].x, v = dst[i].y
        A.append([x, y, 1, 0, 0, 0, -u * x, -u * y, u])
        A.append([0, 0, 0, x, y, 1, -v * x, -v * y, v])
    }
    for c in 0..<8 {
        var p = c
        for r in (c + 1)..<8 where abs(A[r][c]) > abs(A[p][c]) { p = r }
        A.swapAt(c, p)
        let piv = A[c][c]
        if abs(piv) < 1e-12 { return [1, 0, 0, 0, 1, 0, 0, 0, 1] }
        for k in c..<9 { A[c][k] /= piv }
        for r in 0..<8 where r != c {
            let f = A[r][c]
            if f == 0 { continue }
            for k in c..<9 { A[r][k] -= f * A[c][k] }
        }
    }
    return [A[0][8], A[1][8], A[2][8], A[3][8], A[4][8], A[5][8], A[6][8], A[7][8], 1]
}

@inline(__always) public func applyH(_ H: [Double], _ x: Double, _ y: Double) -> Point {
    let w = H[6] * x + H[7] * y + H[8]
    return Point((H[0] * x + H[1] * y + H[2]) / w, (H[3] * x + H[4] * y + H[5]) / w)
}

@inline(__always) func bilinear(_ gray: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int, _ x: Double, _ y: Double) -> Double {
    if x < 0 || y < 0 || x > Double(w) - 1.001 || y > Double(h) - 1.001 { return -1 }
    let x0 = Int(x), y0 = Int(y)
    let fx = x - Double(x0), fy = y - Double(y0)
    let i = y0 * w + x0
    let a = Double(gray[i]), b = Double(gray[i + 1]), c = Double(gray[i + w]), d = Double(gray[i + w + 1])
    return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
}

func quadCenter(_ q: [Point]) -> Point {
    Point(q.reduce(0) { $0 + $1.x } / Double(q.count), q.reduce(0) { $0 + $1.y } / Double(q.count))
}

func answerFromTurns(_ quad: [Point], _ turns: Int) -> Int {
    let cx = (quad[0].x + quad[1].x + quad[2].x + quad[3].x) / 4
    let cy = (quad[0].y + quad[1].y + quad[2].y + quad[3].y) / 4
    var topEdge = 0
    var best = -Double.infinity
    for e in 0..<4 {
        let a = quad[e], b = quad[(e + 1) % 4]
        let mx = (a.x + b.x) / 2 - cx, my = (a.y + b.y) / 2 - cy
        let len = hypot(mx, my)
        let up = -my / (len == 0 ? 1 : len)
        if up > best { best = up; topEdge = e }
    }
    return (topEdge - turns + 4) % 4
}

func quadOk(_ q: [Point], _ minSize: Double) -> Bool {
    if polyArea(q) < minSize * minSize * 0.5 { return false }
    var minLen = Double.infinity, maxLen = 0.0
    for k in 0..<4 {
        let a = q[k], b = q[(k + 1) % 4], c = q[(k + 2) % 4]
        if cross(a, b, c) <= 0 { return false }
        let l = hypot(b.x - a.x, b.y - a.y)
        minLen = min(minLen, l); maxLen = max(maxLen, l)
    }
    return minLen >= minSize * 0.5 && maxLen <= minLen * 5
}

/// Fallback when something dark touches the code: find the longest straight
/// runs in the outline and build quadrilaterals from them, ignoring the bump.
func quadsFromLines(_ pts: [Point], _ minSize: Double, seed: UInt32) -> [[Point]] {
    var s: UInt32 = seed == 0 ? 1 : seed
    func rand(_ n: Int) -> Int {
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Int(s % UInt32(n))
    }
    let tol = 1.3
    var remaining = pts
    var lines = [(line: Line, pts: [Point])]()
    var k = 0
    while k < 10 && Double(remaining.count) > minSize {
        k += 1
        var best: (nx: Double, ny: Double, d: Double, n: Int)?
        let step = max(1, remaining.count / 300)
        for _ in 0..<120 {
            let a = remaining[rand(remaining.count)], b = remaining[rand(remaining.count)]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = hypot(dx, dy)
            if len < minSize * 0.4 { continue }
            let nx = -dy / len, ny = dx / len, d = a.x * nx + a.y * ny
            var n = 0
            var i = 0
            while i < remaining.count {
                let p = remaining[i]
                if abs(p.x * nx + p.y * ny - d) < tol { n += 1 }
                i += step
            }
            if best == nil || n > best!.n { best = (nx, ny, d, n) }
        }
        // A code side is at least ~minSize long; the first line must be clearly longer
        // (most clutter outlines have no long straight run and stop here).
        let need = k == 1 ? minSize * 1.2 : minSize * 0.7
        guard let b = best, Double(b.n * step) >= need else { break }
        var inl = [Point](), rest = [Point]()
        for p in remaining {
            if abs(p.x * b.nx + p.y * b.ny - b.d) < tol * 2 { inl.append(p) } else { rest.append(p) }
        }
        remaining = rest
        var mx = 0.0, my = 0.0
        for p in inl { mx += p.x; my += p.y }
        mx /= Double(inl.count); my /= Double(inl.count)
        var sxx = 0.0, sxy = 0.0, syy = 0.0
        for p in inl {
            let ex = p.x - mx, ey = p.y - my
            sxx += ex * ex; sxy += ex * ey; syy += ey * ey
        }
        let th = 0.5 * atan2(2 * sxy, sxx - syy)
        let nx = -sin(th), ny = cos(th)
        lines.append((Line(nx: nx, ny: ny, d: mx * nx + my * ny), inl))
    }
    if lines.count < 4 { return [] }
    var out = [(q: [Point], score: Int, order: Int)]()
    let n = lines.count
    for a in 0..<n {
        for b in (a + 1)..<n {
            for c in (b + 1)..<n {
                for d in (c + 1)..<n {
                    let set = [lines[a], lines[b], lines[c], lines[d]]
                    var cx = 0.0, cy = 0.0, cnt = 0
                    for l in set { for p in l.pts { cx += p.x; cy += p.y; cnt += 1 } }
                    cx /= Double(cnt); cy /= Double(cnt)
                    let ang: [Double] = set.map { l in
                        var px = 0.0, py = 0.0
                        for p in l.pts { px += p.x; py += p.y }
                        return atan2(py / Double(l.pts.count) - cy, px / Double(l.pts.count) - cx)
                    }
                    let order = [0, 1, 2, 3].sorted { ang[$0] < ang[$1] }
                    var q = [Point]()
                    var ok = true
                    for k in 0..<4 {
                        guard let p = lineIntersect(set[order[k]].line, set[order[(k + 1) % 4]].line) else { ok = false; break }
                        q.append(p)
                    }
                    if !ok { continue }
                    if polyArea(q) < 0 { q.reverse() }
                    out.append((q, cnt, out.count))
                }
            }
        }
    }
    return out
        .filter { quadOk($0.q, minSize) }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        .prefix(60)
        .map(\.q)
}
