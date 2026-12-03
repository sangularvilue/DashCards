import SwiftUI
import Vision
import ImageIO
import DashCardsCore

#if os(macOS)
typealias ScanPlatformImage = NSImage
#else
typealias ScanPlatformImage = UIImage
#endif

/// Scanned answer images, decoded off the main thread and kept while grading.
enum ScanImageCache {
    private static let cache: NSCache<NSString, ScanPlatformImage> = {
        let c = NSCache<NSString, ScanPlatformImage>()
        c.countLimit = 200
        return c
    }()

    /// Width of the trimmed answer in pixels, once it's loaded.
    static func pixelWidth(_ url: URL) -> Int? {
        guard let img = cache.object(forKey: url.path as NSString) else { return nil }
        #if os(macOS)
        return Int(img.size.width)
        #else
        return Int(img.size.width * img.scale)
        #endif
    }

    private static func key(_ url: URL, _ trim: Bool) -> NSString { (trim ? url.path : url.path + "#whole") as NSString }

    static func cached(_ url: URL, trim: Bool = true) -> Image? { cache.object(forKey: key(url, trim)).map(image) }

    /// The image, cut down to the handwriting unless `trim` is off (a bubbled question keeps its empty bubbles).
    static func load(_ url: URL, trim: Bool = true) async -> Image? {
        if let hit = cached(url, trim: trim) { return hit }
        let u = url
        guard let cg = await Task.detached(priority: .userInitiated, operation: { trim ? trimmed(u) : whole(u) }).value else { return nil }
        #if os(macOS)
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #else
        let img = UIImage(cgImage: cg)
        #endif
        cache.setObject(img, forKey: key(url, trim))
        return image(img)
    }

    nonisolated static func whole(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// The answer cut down to the handwriting (plus a margin), so it can be shown large.
    /// The box's own outline and ruled lines are light grey, so only darker marks count as writing.
    nonisolated static func trimmed(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 255, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return cg }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let edge = max(4, min(w, h) / 40) // skip the box outline
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in edge..<max(edge, h - edge) {
            let row = y * w
            for x in edge..<max(edge, w - edge) where px[row + x] < 110 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        }
        guard maxX > minX, maxY > minY else { return cg } // nothing written: show the empty box
        let pad = max(12, h / 12)
        // Rows in the buffer run top to bottom, like the crop rectangle.
        let rect = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                          width: min(w, maxX + pad) - max(0, minX - pad), height: min(h, maxY + pad) - max(0, minY - pad))
        return cg.cropping(to: rect) ?? cg
    }

    // MARK: Thumbnails

    /// Small trimmed answers for the grid, kept apart so a hundred of them don't push out the big ones.
    private static let thumbs: NSCache<NSString, ScanPlatformImage> = {
        let c = NSCache<NSString, ScanPlatformImage>()
        c.countLimit = 600
        return c
    }()
    /// The widest a grid thumbnail is decoded at, in pixels (a tile is about 260 pt wide).
    static let thumbnailWidth = 560

    static func cachedThumbnail(_ url: URL) -> Image? { thumbs.object(forKey: url.path as NSString).map(image) }

    /// The answer cut down to the handwriting, scaled down for a tile.
    static func thumbnail(_ url: URL) async -> Image? {
        if let hit = cachedThumbnail(url) { return hit }
        let u = url, maxW = thumbnailWidth
        guard let cg = await Task.detached(priority: .userInitiated, operation: { () -> CGImage? in
            guard let t = trimmed(u) else { return nil }
            return scaled(t, maxWidth: maxW)
        }).value else { return nil }
        #if os(macOS)
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #else
        let img = UIImage(cgImage: cg)
        #endif
        thumbs.setObject(img, forKey: url.path as NSString)
        return image(img)
    }

    nonisolated static func scaled(_ cg: CGImage, maxWidth: Int) -> CGImage {
        guard cg.width > maxWidth else { return cg }
        let w = maxWidth, h = max(1, Int((Double(cg.height) * Double(w) / Double(cg.width)).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    private static func image(_ img: ScanPlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: img)
        #else
        Image(uiImage: img)
        #endif
    }
}

/// Reads handwritten answers with Vision, one image at a time, off the main
/// thread. Results are cached by image path for the whole session. In the grid
/// what it reads is a suggestion; `AutoGrader` marks right only clear matches.
@MainActor @Observable
final class AnswerReader {
    static let shared = AnswerReader()

    /// Path → what was read: the whole answer first, then each line's alternatives.
    private(set) var readings: [String: [String]] = [:]
    @ObservationIgnored private var pending: [(key: String, url: URL)] = []
    @ObservationIgnored private var queued: Set<String> = []
    @ObservationIgnored private var working = false

    /// Queue these answers for reading (already-read and queued ones are skipped).
    func read(_ images: [(key: String, url: URL)]) {
        for i in images where readings[i.key] == nil && !queued.contains(i.key) {
            queued.insert(i.key)
            pending.append(i)
        }
        guard !working, !pending.isEmpty else { return }
        working = true
        Task { await drain() }
    }

    private func drain() async {
        while !pending.isEmpty {
            let batch = Array(pending.prefix(3))
            pending.removeFirst(batch.count)
            let results = await withTaskGroup(of: (String, [String]).self) { group in
                for b in batch {
                    group.addTask(priority: .utility) { (b.key, Self.recognize(b.url)) }
                }
                var out = [(String, [String])]()
                for await r in group { out.append(r) }
                return out
            }
            for (key, r) in results {
                readings[key] = r
                queued.remove(key)
            }
        }
        working = false
    }

    nonisolated private static func recognize(_ url: URL) -> [String] { recognizeWithConfidence(url).texts }

    /// What the answer reads as (the whole answer first, then each line's alternatives),
    /// and how sure Vision is of the whole reading (its least sure line; 0 if nothing was read).
    nonisolated static func recognizeWithConfidence(_ url: URL) -> (texts: [String], confidence: Float) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return ([], 0) }
        let lines = uprightLines(cg, languageCorrection: false)
        let tops = lines.compactMap { $0.candidates.first }
        let whole = tops.map(\.string).joined(separator: " ")
        return ([whole] + lines.flatMap { $0.candidates.map(\.string) }, tops.map(\.confidence).min() ?? 0)
    }

    /// A line Vision read: its best readings, and where it is (Vision's units: 0…1, origin at the bottom left).
    struct ReadLine {
        var candidates: [VNRecognizedText]
        var box: CGRect
    }

    /// The lines of an answer picture, top to bottom. Cut-outs are always upright, but Vision guesses
    /// the writing's orientation and now and then takes a short word for upside-down text ("two" comes
    /// back as "om+"). Lines it read upside down are dropped, and then the picture is read again as if
    /// it were turned around: what reads upside down that way is the right way up here. The reading
    /// with more text wins.
    nonisolated static func uprightLines(_ cg: CGImage, languageCorrection: Bool) -> [ReadLine] {
        func read(_ orientation: CGImagePropertyOrientation) -> [VNRecognizedTextObservation] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = languageCorrection
            do { try VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request]) } catch { return [] }
            return request.results ?? []
        }
        // Which way the line's baseline runs: +1 left to right, -1 right to left (upside down), 0 sideways.
        func direction(_ o: VNRecognizedTextObservation) -> Int {
            let dx = o.bottomRight.x - o.bottomLeft.x, dy = o.bottomRight.y - o.bottomLeft.y
            return abs(dx) <= abs(dy) ? 0 : dx > 0 ? 1 : -1
        }
        func lines(_ obs: [VNRecognizedTextObservation], turned: Bool) -> [ReadLine] {
            obs.map { o in
                let b = o.boundingBox
                return ReadLine(candidates: o.topCandidates(3),
                                box: turned ? CGRect(x: 1 - b.maxX, y: 1 - b.maxY, width: b.width, height: b.height) : b)
            }
        }
        let first = read(.up)
        var best = lines(first.filter { direction($0) == 1 }, turned: false)
        if first.contains(where: { direction($0) != 1 }) {
            let again = lines(read(.down).filter { direction($0) == -1 }, turned: true)
            func letters(_ l: [ReadLine]) -> Int { l.reduce(0) { $0 + ($1.candidates.first?.string.count ?? 0) } }
            if letters(again) > letters(best) { best = again }
        }
        // Higher lines first, then left to right.
        return best.sorted { a, b in
            abs(a.box.midY - b.box.midY) > 0.02 ? a.box.midY > b.box.midY : a.box.minX < b.box.minX
        }
    }

    /// Remember a reading made elsewhere (by the handwriting queue), so the grid doesn't read it again.
    /// `replacing` a reading of an older picture at the same path (a rescan).
    func remember(_ key: String, _ texts: [String], replacing: Bool = false) {
        if replacing || readings[key] == nil { readings[key] = texts }
    }
}

/// What handwriting recognition makes of one answer, against the accepted answers.
enum AnswerSuggestion: Equatable {
    case looksRight(String)
    case check(String)
}

extension AnswerReader {
    /// From this session's reading of the picture, else from the saved transcript (read in an earlier session or on another device).
    func suggestion(for r: ItemResponse?, accepted: [String]) -> AnswerSuggestion? {
        if let s = suggestion(for: r?.image, accepted: accepted) { return s }
        guard let t = r?.transcript, !accepted.isEmpty, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return AnswerMatch.matches([t], accepted: accepted) ? .looksRight(t) : .check(t)
    }

    func suggestion(for imagePath: String?, accepted: [String]) -> AnswerSuggestion? {
        guard let imagePath, !accepted.isEmpty, let r = readings[imagePath], let whole = r.first,
              !whole.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return AnswerMatch.matches(r, accepted: accepted) ? .looksRight(whole) : .check(whole)
    }
}

/// Which answers may be marked right from the handwriting alone, and how sure Vision must be.
/// The handwriting queue (Transcriber) marks right the one-point written answers whose whole
/// reading matches an accepted answer (or is one letter off a long answer) with Vision reasonably
/// sure of it. It never marks an answer wrong: a misread shouldn't cost a student a point, so
/// anything unclear waits for the teacher.
@MainActor
enum AutoGrader {
    /// Vision's confidence for the least sure line of the answer.
    static let minConfidence: Float = 0.5
    /// Items it grades: written, no rubric, worth at most a point, with accepted answers.
    static func eligible(_ item: TestItem) -> Bool {
        !item.kind.isBubbled && item.rubric.isEmpty && item.points <= 1 && !item.acceptedAnswers.isEmpty
    }
}
