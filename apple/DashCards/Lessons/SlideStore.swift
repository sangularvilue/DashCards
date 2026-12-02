import Foundation
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// A slide as the projector and the teacher's screens need it.
struct SlideRef: Equatable, Hashable {
    var id: UUID
    var lessonId: UUID
    var file: String?
    var page: Int?
    var title: String?
    var text: String?

    init(_ s: LessonSlide, lessonId: UUID) {
        id = s.id
        self.lessonId = lessonId
        file = s.file
        page = s.page
        title = s.title
        text = s.text
    }
}

/// Where slide pictures live: Application Support/DashCards/Slides/<lesson>/.
/// Imported PDFs are kept whole ("deck-<id>.pdf"), so slides stay vector and are drawn at
/// whatever size is asked for (a 4K projector, a thumbnail) and cached per size.
/// Raster slides (pictures QuickLook drew on iPad) are PNG files.
///
/// Pictures stay on the device that imported them; the lesson itself syncs. The
/// teacher can send them to a connected device (`SyncLink.sendSlides`).
final class SlideStore: @unchecked Sendable {
    static let shared = SlideStore()

    let folder: URL = {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("DashCards/Slides", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let lock = NSLock()
    private var decks = [URL: PDFDeck]()
    private var rasters = [URL: CGImage]()
    private let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.totalCostLimit = 400 << 20
        return c
    }()

    func lessonFolder(_ lessonId: UUID) -> URL { folder.appendingPathComponent(lessonId.uuidString, isDirectory: true) }
    func url(_ lessonId: UUID, _ file: String) -> URL { lessonFolder(lessonId).appendingPathComponent(file) }

    func exists(_ lessonId: UUID, _ file: String) -> Bool { FileManager.default.fileExists(atPath: url(lessonId, file).path) }

    /// Keeps a PDF beside the lesson; returns its file name.
    func savePDF(_ data: Data, lessonId: UUID) throws -> String {
        let name = "deck-\(UUID().uuidString).pdf"
        try write(data, to: url(lessonId, name))
        return name
    }

    /// Keeps a raster slide (PNG); returns its file name.
    func savePNG(_ data: Data, lessonId: UUID, slideId: UUID) throws -> String {
        let name = "\(slideId.uuidString).png"
        try write(data, to: url(lessonId, name))
        return name
    }

    /// A slide file from a shared `.dashcards` file, kept under its own name (checked here).
    func saveShared(_ data: Data, name: String, lessonId: UUID) throws {
        guard SharedFile.isValidFileName(name) else { throw SharedFileError.badPath(name) }
        try write(data, to: url(lessonId, name))
    }

    /// The bytes of a slide file, if it's on this device.
    func data(_ lessonId: UUID, _ file: String) -> Data? {
        try? Data(contentsOf: url(lessonId, file), options: .mappedIfSafe)
    }

    /// A slide file sent from another device ("<lesson>/<file>", checked by the caller's message).
    func write(_ data: Data, relativePath: String) -> Bool {
        guard SyncMessage.isValidSlidePath(relativePath) else { return false }
        return (try? write(data, to: folder.appendingPathComponent(relativePath))) != nil
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        lock.withLock {
            decks[url] = nil
            rasters[url] = nil
        }
    }

    /// Forget drawn and opened pictures (a restore may have replaced the files).
    func forgetPictures() {
        lock.withLock {
            decks.removeAll()
            rasters.removeAll()
        }
        cache.removeAllObjects()
    }

    func deleteLesson(_ lessonId: UUID) {
        try? FileManager.default.removeItem(at: lessonFolder(lessonId))
    }

    /// Removes files no slide of the lesson uses any more.
    func prune(_ lesson: Lesson) {
        let keep = lesson.slideFiles
        let files = (try? FileManager.default.contentsOfDirectory(atPath: lessonFolder(lesson.id).path)) ?? []
        for f in files where !keep.contains(f) { try? FileManager.default.removeItem(at: url(lesson.id, f)) }
    }

    /// Bytes of slide pictures a lesson has on this device.
    func bytes(of lesson: Lesson) -> Int {
        lesson.slideFiles.reduce(0) { sum, f in
            sum + ((try? FileManager.default.attributesOfItem(atPath: url(lesson.id, f).path)[.size] as? Int) ?? 0)
        }
    }

    // MARK: Drawing

    func deck(_ url: URL) -> PDFDeck? {
        if let d = lock.withLock({ decks[url] }) { return d }
        guard let d = try? PDFDeck(url: url) else { return nil }
        lock.withLock { decks[url] = d }
        return d
    }

    private func raster(_ url: URL) -> CGImage? {
        if let r = lock.withLock({ rasters[url] }) { return r }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        lock.withLock { rasters[url] = img }
        return img
    }

    /// The picture's own pixel size, for raster slides (nil for PDF pages, which have no fixed size).
    func rasterSize(_ slide: SlideRef) -> CGSize? {
        guard let file = slide.file, slide.page == nil, let img = raster(url(slide.lessonId, file)) else { return nil }
        return CGSize(width: img.width, height: img.height)
    }

    /// Is the picture missing on this device (synced lesson, pictures not sent)?
    func isMissing(_ slide: SlideRef) -> Bool {
        guard let file = slide.file else { return false }
        return !exists(slide.lessonId, file)
    }

    /// Width ÷ height of a slide's picture, when there is one here.
    func aspect(_ slide: SlideRef) -> Double? {
        guard let file = slide.file else { return nil }
        let u = url(slide.lessonId, file)
        if let page = slide.page { return deck(u).map { $0.aspect(page) } }
        return rasterSize(slide).map { Double($0.width / max(1, $0.height)) }
    }

    /// Draws a slide to fit `pixels` (aspect kept). PDF pages are drawn at exactly that size, from the vector page.
    /// Raster slides come back at their own size (the view scales them, never more than 2×), or shrunk smoothly for small views.
    func image(_ slide: SlideRef, fitting pixels: CGSize) -> CGImage? {
        guard let file = slide.file, pixels.width >= 1, pixels.height >= 1 else { return nil }
        let u = url(slide.lessonId, file)
        let key = "\(u.path)#\(slide.page ?? -1)@\(Int(pixels.width))x\(Int(pixels.height))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let out: CGImage?
        if let page = slide.page {
            out = deck(u)?.render(page, fitting: pixels)
        } else if let img = raster(u) {
            let k = min(pixels.width / CGFloat(img.width), pixels.height / CGFloat(img.height))
            if k < 0.5, let src = CGImageSourceCreateWithURL(u as CFURL, nil) {
                // Much smaller than the picture (a thumbnail): ImageIO's smooth downsampling.
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceThumbnailMaxPixelSize: Int(max(CGFloat(img.width), CGFloat(img.height)) * k),
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                out = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            } else {
                out = img
            }
        } else {
            out = nil
        }
        if let out { cache.setObject(out, forKey: key, cost: out.bytesPerRow * out.height) }
        return out
    }

    /// The same, drawn off the main thread.
    func render(_ slide: SlideRef, fitting pixels: CGSize) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { self.image(slide, fitting: pixels) }.value
    }

    /// Draw a slide ahead of time (the next one on the projector), so it shows at once.
    func prefetch(_ slide: SlideRef?, fitting pixels: CGSize) {
        guard let slide, slide.file != nil else { return }
        Task.detached(priority: .utility) { _ = self.image(slide, fitting: pixels) }
    }
}

/// PNG data for a CGImage (lossless, for raster slides).
func pngData(_ image: CGImage) -> Data? {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? out as Data : nil
}

// MARK: - Views

/// A slide drawn crisply at the size it's shown: PDF pages are drawn for this view's
/// exact pixel size (display scale included); raster slides are scaled smoothly, never
/// enlarged more than 2×. No picture: the slide's title and text, big and plain.
struct SlideImage: View {
    let slide: SlideRef?
    /// Behind the slide where it doesn't fill the box.
    var matte: Color = .black
    /// Draw a hairline round the slide (thumbnails on white).
    var outlined = false
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?
    @State private var drawnFor = ""

    var body: some View {
        GeometryReader { geo in
            let px = CGSize(width: (geo.size.width * scale).rounded(), height: (geo.size.height * scale).rounded())
            let key = "\(slide?.id.uuidString ?? "")|\(slide?.file ?? "")|\(slide?.page ?? -1)|\(Int(px.width))x\(Int(px.height))"
            ZStack {
                matte
                if let slide, slide.file != nil, let image {
                    picture(image, slide: slide, box: geo.size)
                } else if let slide, slide.file == nil || SlideStore.shared.isMissing(slide) {
                    TextSlide(slide: slide, missing: SlideStore.shared.isMissing(slide))
                        .aspectRatio(16 / 9, contentMode: .fit)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: key) {
                guard let slide, slide.file != nil else { image = nil; return }
                if drawnFor != key {
                    let img = await SlideStore.shared.render(slide, fitting: px)
                    guard !Task.isCancelled else { return }
                    image = img
                    drawnFor = key
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(slide?.title.map { "Slide: \($0)" } ?? "Slide")
    }

    @ViewBuilder
    private func picture(_ image: CGImage, slide: SlideRef, box: CGSize) -> some View {
        let w = CGFloat(image.width) / scale, h = CGFloat(image.height) / scale
        if slide.page != nil {
            // Drawn for this size: show it pixel for pixel.
            Image(decorative: image, scale: scale)
                .frame(width: w, height: h)
                .overlay { if outlined { Rectangle().strokeBorder(Theme.line) } }
        } else {
            let k = min(box.width / max(1, w), box.height / max(1, h), 2) // never more than 2×
            Image(decorative: image, scale: scale)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: w * k, height: h * k)
                .overlay { if outlined { Rectangle().strokeBorder(Theme.line) } }
        }
    }
}

/// A slide with no picture yet: its title and text, in projector type on white.
struct TextSlide: View {
    let slide: SlideRef
    var missing = false

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(alignment: .leading, spacing: h * 0.04) {
                Text(slide.title ?? "Slide").font(Theme.display(h * 0.1)).tracking(-h * 0.002).lineLimit(2).minimumScaleFactor(0.5)
                if let text = slide.text?.split(separator: "\n").dropFirst(slide.title == nil ? 0 : 1).joined(separator: "\n"), !text.isEmpty {
                    Text(text).font(.system(size: h * 0.05, weight: .medium)).lineLimit(8).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 0)
                if missing {
                    Text("The picture for this slide is on another device.").font(.system(size: h * 0.035)).foregroundStyle(Color(hex: 0x4F5A5B))
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(h * 0.08)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(Color.white)
        }
        .environment(\.colorScheme, .light)
    }
}

/// The projector during a slide: the slide full bleed on the theme's letterbox colour (black in
/// Classic), and the next one drawn ahead.
struct SlideProjection: View {
    let slide: SlideRef?
    let next: SlideRef?
    var matte: Color = .black
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { geo in
            SlideImage(slide: slide, matte: matte)
                .onAppear { prefetch(geo.size) }
                .onChange(of: slide) { prefetch(geo.size) }
        }
        .background(matte)
        .ignoresSafeArea()
    }

    private func prefetch(_ size: CGSize) {
        SlideStore.shared.prefetch(next, fitting: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
    }
}
