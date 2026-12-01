// Geometry of a printed card, shared by on-screen previews and PDF printing.
// Matches the web app's src/card-art.ts: calm patterns drawn with rounded
// corners as one outline, light answer letters in the margin.

import CoreGraphics
import Foundation

public enum CardArt {
    /// Corner radius of the rounded style, as a fraction of a cell.
    public static let radius: CGFloat = 0.38

    /// Blank margin (in cells) for a card of the given side, so a thumb holding
    /// the edge (about 2.5 cm) doesn't touch the code.
    public static func marginCells(cardCm: Double) -> CGFloat {
        let thumb = 2.5
        let cell = (cardCm - 2 * thumb) / Double(CodeFamily.standard.size)
        return CGFloat(max(1, thumb / cell))
    }

    /// The code's ink as a single path, in cell units, offset by `origin`.
    public static func codePath(card: Int, family: CodeFamily = .standard, origin: CGPoint = .zero) -> CGPath {
        let size = family.size
        let grid = family.grid(card: card)
        func at(_ r: Int, _ c: Int) -> Bool { r >= 0 && c >= 0 && r < size && c < size && grid[r * size + c] }
        let R = radius
        let path = CGMutablePath()
        for r in 0..<size {
            for c in 0..<size {
                let x = origin.x + CGFloat(c), y = origin.y + CGFloat(r)
                if at(r, c) {
                    func convex(_ qx: Int, _ qy: Int) -> CGFloat { !at(r, c + qx) && !at(r + qy, c) ? R : 0 }
                    let tl = convex(-1, -1), tr = convex(1, -1), br = convex(1, 1), bl = convex(-1, 1)
                    path.move(to: CGPoint(x: x + tl, y: y))
                    path.addLine(to: CGPoint(x: x + 1 - tr, y: y))
                    if tr > 0 { path.addArc(tangent1End: CGPoint(x: x + 1, y: y), tangent2End: CGPoint(x: x + 1, y: y + tr), radius: tr) }
                    path.addLine(to: CGPoint(x: x + 1, y: y + 1 - br))
                    if br > 0 { path.addArc(tangent1End: CGPoint(x: x + 1, y: y + 1), tangent2End: CGPoint(x: x + 1 - br, y: y + 1), radius: br) }
                    path.addLine(to: CGPoint(x: x + bl, y: y + 1))
                    if bl > 0 { path.addArc(tangent1End: CGPoint(x: x, y: y + 1), tangent2End: CGPoint(x: x, y: y + 1 - bl), radius: bl) }
                    path.addLine(to: CGPoint(x: x, y: y + tl))
                    if tl > 0 { path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + tl, y: y), radius: tl) }
                    path.closeSubpath()
                } else {
                    // Fill the corner where ink wraps around this light cell. The
                    // piece overlaps its black neighbours a little so no seam shows.
                    let E: CGFloat = 0.04
                    for qx in [-1, 1] {
                        for qy in [-1, 1] where at(r, c + qx) && at(r + qy, c) && at(r + qy, c + qx) {
                            let kx = x + (qx > 0 ? 1 : 0), ky = y + (qy > 0 ? 1 : 0)
                            let fx = CGFloat(qx), fy = CGFloat(qy)
                            let k = CGPoint(x: kx + fx * E, y: ky + fy * E)
                            let a1 = CGPoint(x: kx - fx * R, y: ky + fy * E)
                            let a = CGPoint(x: kx - fx * R, y: ky)
                            let b = CGPoint(x: kx, y: ky - fy * R)
                            let b1 = CGPoint(x: kx + fx * E, y: ky - fy * R)
                            let corner = CGPoint(x: kx, y: ky)
                            // Walk every piece the same way round as the cells, so
                            // overlapping slivers add up instead of cancelling.
                            if qx * qy > 0 {
                                path.move(to: k); path.addLine(to: a1); path.addLine(to: a)
                                path.addArc(tangent1End: corner, tangent2End: b, radius: R)
                                path.addLine(to: b1)
                            } else {
                                path.move(to: k); path.addLine(to: b1); path.addLine(to: b)
                                path.addArc(tangent1End: corner, tangent2End: a, radius: R)
                                path.addLine(to: a1)
                            }
                            path.closeSubpath()
                        }
                    }
                }
            }
        }
        return path
    }

    /// Where to put the four answer letters (A top, B right, C bottom, D left), in
    /// card cells, with the rotation (degrees) that makes each read upright when its edge is on top.
    public static func letterPlacements(marginCells m: CGFloat, family: CodeFamily = .standard) -> [(letter: String, center: CGPoint, degrees: CGFloat)] {
        let S = CGFloat(family.size) + 2 * m
        let mid = S / 2, edge = m / 2
        return [("A", CGPoint(x: mid, y: edge), 0), ("B", CGPoint(x: S - edge, y: mid), 90),
                ("C", CGPoint(x: mid, y: S - edge), 180), ("D", CGPoint(x: edge, y: mid), 270)]
    }
}
