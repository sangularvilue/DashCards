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
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) } catch { return ([], 0) }
        let lines = request.results ?? []
        let tops = lines.compactMap { $0.topCandidates(1).first }
        let whole = tops.map(\.string).joined(separator: " ")
        return ([whole] + lines.flatMap { $0.topCandidates(3).map(\.string) }, tops.map(\.confidence).min() ?? 0)
    }

    /// Remember a reading made elsewhere (by the auto-grader), so the grid doesn't read it again.
    func remember(_ key: String, _ texts: [String]) { if readings[key] == nil { readings[key] = texts } }
}

/// What handwriting recognition makes of one answer, against the accepted answers.
enum AnswerSuggestion: Equatable {
    case looksRight(String)
    case check(String)
}

extension AnswerReader {
    func suggestion(for imagePath: String?, accepted: [String]) -> AnswerSuggestion? {
        guard let imagePath, !accepted.isEmpty, let r = readings[imagePath], let whole = r.first,
              !whole.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return AnswerMatch.matches(r, accepted: accepted) ? .looksRight(whole) : .check(whole)
    }
}

/// Marks right the one-point written answers whose handwriting clearly reads as an
/// accepted answer: the whole reading matches (or is one letter off a long answer)
/// and Vision is reasonably sure of it. It never marks an answer wrong: a misread
/// shouldn't cost a student a point, so anything unclear waits for the teacher.
@MainActor
enum AutoGrader {
    /// Vision's confidence for the least sure line of the answer.
    static let minConfidence: Float = 0.5
    /// Pictures already tried (path and when it was saved), so a rescan is read again but nothing twice.
    private static var tried: Set<String> = []

    /// Items it grades: written, no rubric, worth at most a point, with accepted answers.
    static func eligible(_ item: TestItem) -> Bool {
        !item.kind.isBubbled && item.rubric.isEmpty && item.points <= 1 && !item.acceptedAnswers.isEmpty
    }

    /// Reads and grades every ungraded eligible answer in these tests. Returns how many it marked right.
    @discardableResult
    static func run(tests testIds: [UUID], store: LibraryStore) async -> Int {
        struct Job: Sendable { var test: UUID; var enrollment: UUID; var item: UUID; var key: String; var url: URL; var stamp: String; var accepted: [String]; var points: Double }
        let lib = store.library
        var jobs = [Job]()
        for t in testIds.compactMap(lib.test) {
            for item in t.items where eligible(item) {
                for s in lib.submissions(for: t.id) {
                    guard let r = s.responses[item.id], r.points == nil, let path = r.image else { continue }
                    let url = TestScanStore.url(for: path)
                    guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { continue }
                    let stamp = "\(path)|\(date.timeIntervalSince1970)"
                    guard !tried.contains(stamp) else { continue }
                    jobs.append(Job(test: t.id, enrollment: s.enrollmentId, item: item.id, key: path, url: url, stamp: stamp,
                                    accepted: item.acceptedAnswers, points: item.points))
                }
            }
        }
        guard !jobs.isEmpty else { return 0 }
        var marked = 0
        for batch in stride(from: 0, to: jobs.count, by: 4).map({ Array(jobs[$0..<min($0 + 4, jobs.count)]) }) {
            let reads = await withTaskGroup(of: (Job, [String], Float).self) { group in
                for j in batch {
                    group.addTask(priority: .utility) {
                        let r = AnswerReader.recognizeWithConfidence(j.url)
                        return (j, r.texts, r.confidence)
                    }
                }
                var out = [(Job, [String], Float)]()
                for await r in group { out.append(r) }
                return out
            }
            for (j, texts, confidence) in reads {
                tried.insert(j.stamp)
                AnswerReader.shared.remember(j.key, texts)
                guard let whole = texts.first, confidence >= minConfidence,
                      AnswerMatch.matches([whole], accepted: j.accepted) else { continue }
                let ok = store.update { lib -> Bool in
                    guard var s = lib.submission(test: j.test, enrollment: j.enrollment),
                          var r = s.responses[j.item], r.points == nil, r.image == j.key else { return false }
                    r.points = j.points
                    r.autoGraded = true
                    s.responses[j.item] = r
                    lib.save(s)
                    return true
                }
                if ok == true { marked += 1 }
            }
        }
        return marked
    }
}
