// The printed pattern: a 7x7 grid whose outer ring is always black and whose
// inner 5x5 cells identify the card. Turning the card changes the answer, so
// every code differs from every other code in all four rotations.
// Port of src/family.ts and src/codes.ts.

public struct CodeFamily: Sendable {
    /// Cells across the printed code, border included.
    public let size: Int
    /// size*size, true = always black.
    public let fixed: [Bool]
    /// Indices (row*size+col) of the cells that carry data, in packing order.
    public let data: [Int]
    /// Packed data bits per card (bit j = data cell j is black). Card n = codes[n-1].
    public let codes: [UInt32]

    public static let standard: CodeFamily = {
        let size = 7
        var fixed = [Bool](repeating: false, count: size * size)
        for r in 0..<size {
            for c in 0..<size where r == 0 || c == 0 || r == size - 1 || c == size - 1 {
                fixed[r * size + c] = true
            }
        }
        let data = (0..<(size * size)).filter { !fixed[$0] }
        return CodeFamily(size: size, fixed: fixed, data: data, codes: CodeData.codes)
    }()

    public var cardCount: Int { codes.count }

    /// Full grid for a card printed upright (true = black).
    public func grid(card: Int) -> [Bool] {
        var g = fixed
        let code = codes[card - 1]
        for (j, cell) in data.enumerated() where (code >> UInt32(j)) & 1 == 1 {
            g[cell] = true
        }
        return g
    }
}

@inline(__always) func popcount(_ x: UInt32) -> Int { x.nonzeroBitCount }

public struct CodeMatch: Sendable {
    public var card: Int
    /// Clockwise quarter turns of the printed code relative to the sampling frame.
    public var turns: Int
    public var errors: Int
    public var cost: Float
    public var margin: Float
}

final class Matcher: @unchecked Sendable {
    let family: CodeFamily
    /// rot[card-1][turns]
    let rot: [[UInt32]]

    init(_ f: CodeFamily) {
        family = f
        // Where each data slot goes after one clockwise turn: (r, c) -> (c, size-1-r).
        var slot = [Int: Int]()
        for (j, cell) in f.data.enumerated() { slot[cell] = j }
        let perm: [Int] = f.data.map { cell in
            let r = cell / f.size, c = cell % f.size
            return slot[c * f.size + (f.size - 1 - r)]!
        }
        func rotate(_ code: UInt32) -> UInt32 {
            var out: UInt32 = 0
            for j in 0..<perm.count where (code >> UInt32(j)) & 1 == 1 { out |= 1 << UInt32(perm[j]) }
            return out
        }
        rot = f.codes.map { c in
            var r = [c]
            for q in 0..<3 { r.append(rotate(r[q])) }
            return r
        }
    }

    /// values[cell]: 0 = ink, 1 = paper.
    func match(_ values: [Float], allowed: Set<Int>?) -> CodeMatch? {
        let data = family.data
        var observed: UInt32 = 0
        for (j, cell) in data.enumerated() where values[cell] < 0.5 { observed |= 1 << UInt32(j) }
        var best: CodeMatch?
        var second = Float.infinity
        for i in 0..<rot.count {
            if let allowed, !allowed.contains(i + 1) { continue }
            for q in 0..<4 {
                let code = rot[i][q]
                let errors = popcount(observed ^ code)
                var cost: Float = 0
                for (j, cell) in data.enumerated() {
                    let v = values[cell]
                    cost += (code >> UInt32(j)) & 1 == 1 ? v : 1 - v
                }
                if best == nil || cost < best!.cost {
                    if let b = best { second = min(second, b.cost) }
                    best = CodeMatch(card: i + 1, turns: q, errors: errors, cost: cost, margin: 0)
                } else if cost < second {
                    second = cost
                }
            }
        }
        if var b = best {
            b.margin = second - b.cost
            return b
        }
        return nil
    }
}
