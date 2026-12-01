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

    static func cached(_ url: URL) -> Image? { cache.object(forKey: url.path as NSString).map(image) }

    static func load(_ url: URL) async -> Image? {
        if let hit = cached(url) { return hit }
        let u = url
        guard let data = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: u) }).value,
              let img = ScanPlatformImage(data: data) else { return nil }
        cache.setObject(img, forKey: url.path as NSString)
        return image(img)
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
/// thread. Results are cached by image path for the whole session. What it reads
/// is only ever a suggestion: nothing is graded without the teacher's click.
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

    nonisolated private static func recognize(_ url: URL) -> [String] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) } catch { return [] }
        let lines = request.results ?? []
        let whole = lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return [whole] + lines.flatMap { $0.topCandidates(3).map(\.string) }
    }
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
