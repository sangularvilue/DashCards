import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import DashCardsCore
#if os(iOS)
import UIKit
import WebKit
#endif

/// What an import found: slide pictures (a PDF, or pictures QuickLook drew), and an outline
/// (titles and speaker notes) to pair with them by order.
struct ImportedDeck {
    enum Kind { case pdf, powerPoint, keynote, google }
    var kind: Kind
    var name: String
    var outline: DeckOutline?
    /// The PDF, saved beside the lesson.
    var pdfFile: String?
    var pdf: PDFDeck?
    /// Raster pictures (iPad/iPhone QuickLook route), already saved: one file name per slide.
    var pictures: [(file: String, slideId: UUID)] = []
    /// The lowest pixel width among raster pictures.
    var pictureWidth: Int?

    /// Pictures still needed: the slides are known, but not what they look like.
    var needsPDF: Bool { pdfFile == nil && pictures.isEmpty && kind != .pdf }

    var slideCount: Int {
        if let pdf { return pdf.pageCount }
        if !pictures.isEmpty { return pictures.count }
        return outline?.slides.filter { !$0.hidden }.count ?? 0
    }

    var notesCount: Int { outline?.slides.filter { $0.notes != nil }.count ?? 0 }

    /// The lesson's slides: pictures paired with the outline's titles and notes by order.
    func slides() -> [LessonSlide] {
        if let pdf, let pdfFile {
            let paired = outline?.pair(pageCount: pdf.pageCount) ?? Array(repeating: nil, count: pdf.pageCount)
            let titles = pdf.titles(), texts = pdf.texts()
            return (0..<pdf.pageCount).map { i in
                let o = paired[i]
                return LessonSlide(file: pdfFile, page: i, title: o?.title ?? titles[i], notes: o?.notes,
                                   text: o.map(\.text).flatMap { $0.isEmpty ? nil : $0 } ?? texts[i], aspect: pdf.aspect(i))
            }
        }
        if !pictures.isEmpty {
            let paired = outline?.pair(pageCount: pictures.count) ?? Array(repeating: nil, count: pictures.count)
            return pictures.enumerated().map { i, p in
                LessonSlide(id: p.slideId, file: p.file, title: paired[i]?.title, notes: paired[i]?.notes, text: paired[i]?.text, aspect: outline?.aspect)
            }
        }
        // No pictures yet: the slides show their titles and text until a PDF is added.
        return (outline?.slides ?? []).filter { !$0.hidden }.map { s in
            LessonSlide(title: s.title ?? (outline?.orderKnown == false ? "Slide \(s.number)" : nil), notes: s.notes,
                        text: s.text.isEmpty ? nil : s.text, aspect: outline?.aspect)
        }
    }
}

enum DeckImportError: LocalizedError {
    case privateGoogleDeck
    case badGoogleLink
    case download(String)
    case unknownFile

    var errorDescription: String? {
        switch self {
        case .privateGoogleDeck:
            "This deck is private. In Google Slides choose Share ▸ Anyone with the link, or File ▸ Download ▸ PDF and import that."
        case .badGoogleLink: "That isn't a Google Slides link. Copy it from the address bar or from Share ▸ Copy link."
        case .download(let why): "Couldn't download the deck: \(why)"
        case .unknownFile: "DashCards can import PowerPoint (.pptx), Keynote (.key) and PDF files."
        }
    }
}

extension UTType {
    static let pptx = UTType("org.openxmlformats.presentationml.presentation") ?? UTType(filenameExtension: "pptx") ?? .presentation
    static let keynote = UTType("com.apple.iwork.keynote.key") ?? UTType(filenameExtension: "key") ?? .presentation
    static let keynoteOld = UTType("com.apple.keynote.key")
    /// What "Choose a file…" accepts.
    /// What the file picker offers. A Mac can't draw PowerPoint or Keynote slides, so it asks for a PDF;
    /// iPad and iPhone try PowerPoint and Keynote through QuickLook.
    static var slideDecks: [UTType] {
        #if os(macOS)
        [.pdf]
        #else
        [.pdf, .pptx, .keynote, keynoteOld].compactMap { $0 }
        #endif
    }
}

@MainActor
enum DeckImporter {
    /// Reads a file the teacher chose. PDFs keep their pages; PowerPoint and Keynote files give an outline,
    /// plus (on iPad and iPhone) pictures drawn by QuickLook when it can.
    static func importFile(_ url: URL, lessonId: UUID) async throws -> ImportedDeck {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let name = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.lowercased()

        // Keynote files can be folders (packages) in older versions.
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            guard ext == "key" else { throw DeckImportError.unknownFile }
            return try await keynote(outline: KeynoteOutline.outline(paths: packagePaths(url)), url: url, name: name, lessonId: lessonId)
        }
        let data = try Data(contentsOf: url)
        if data.starts(with: Array("%PDF".utf8)) {
            return try pdf(data, name: name, lessonId: lessonId, kind: .pdf)
        }
        guard data.starts(with: [0x50, 0x4B]) else { throw DeckImportError.unknownFile }
        if let outline = try? PPTXOutline.read(data) {
            var deck = ImportedDeck(kind: .powerPoint, name: name, outline: outline)
            #if os(iOS)
            try? await capture(url: url, ext: "pptx", into: &deck, lessonId: lessonId)
            #endif
            return deck
        }
        if ext == "key" || (try? ZipReader(data: data))?.contains("Index/Document.iwa") == true {
            return try await keynote(outline: KeynoteOutline.read(data), url: url, name: name, lessonId: lessonId)
        }
        throw DeckImportError.unknownFile
    }

    private static func keynote(outline: DeckOutline, url: URL, name: String, lessonId: UUID) async throws -> ImportedDeck {
        var deck = ImportedDeck(kind: .keynote, name: name, outline: outline)
        #if os(iOS)
        try? await capture(url: url, ext: "key", into: &deck, lessonId: lessonId)
        #endif
        return deck
    }

    private static func packagePaths(_ url: URL) throws -> [String] {
        var paths = [String]()
        let base = url.standardizedFileURL.path
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let f as URL in e {
                let p = f.standardizedFileURL.path
                if p.hasPrefix(base + "/") { paths.append(String(p.dropFirst(base.count + 1))) }
            }
        }
        // Keynote 6 packages keep the IWA files in Index.zip.
        if paths.contains("Index.zip"), let zip = try? ZipReader(url: url.appendingPathComponent("Index.zip")) {
            paths += zip.entries.map(\.path)
        }
        return paths
    }

    /// A PDF's pages as slides. The PDF is kept whole so slides stay sharp at any size.
    static func pdf(_ data: Data, name: String, lessonId: UUID, kind: ImportedDeck.Kind, outline: DeckOutline? = nil) throws -> ImportedDeck {
        let deck = try PDFDeck(data: data)
        let file = try SlideStore.shared.savePDF(data, lessonId: lessonId)
        return ImportedDeck(kind: kind, name: name, outline: outline, pdfFile: file, pdf: deck)
    }

    /// Google Slides: downloads that one deck as a PDF (pictures) and as PowerPoint (speaker notes).
    /// Works for decks shared as "Anyone with the link"; no sign-in.
    static func importGoogle(_ link: String, lessonId: UUID) async throws -> ImportedDeck {
        guard let id = GoogleSlidesLink.deckId(from: link) else { throw DeckImportError.badGoogleLink }
        let pdfData = try await download(GoogleSlidesLink.exportURL(deckId: id, format: "pdf"), format: "pdf")
        // Notes are a bonus: a failure here doesn't stop the import.
        let outline = (try? await download(GoogleSlidesLink.exportURL(deckId: id, format: "pptx"), format: "pptx")).flatMap { try? PPTXOutline.read($0) }
        let pdfDeck = try PDFDeck(data: pdfData)
        // Google puts the deck's own name in the PDF's title; the first slide's first line is the fallback.
        let docTitle = CGPDFDocument(CGDataProvider(data: pdfData as CFData)!)?.info.flatMap { info -> String? in
            var raw: CGPDFStringRef?
            guard CGPDFDictionaryGetString(info, "Title", &raw), let raw, let t = CGPDFStringCopyTextString(raw) as String? else { return nil }
            var trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            // Decks uploaded to Drive keep their file name ("01. Intro.ppt"): drop the extension.
            for ext in [".pptx", ".ppt", ".key", ".pdf", ".odp"] where trimmed.lowercased().hasSuffix(ext) {
                trimmed = String(trimmed.dropLast(ext.count)).trimmingCharacters(in: .whitespaces)
            }
            return trimmed.isEmpty ? nil : trimmed
        }
        let name = docTitle ?? outline?.slides.first?.title ?? pdfDeck.titles().first.flatMap { $0 } ?? "Google Slides deck"
        return try pdf(pdfData, name: name, lessonId: lessonId, kind: .google, outline: outline)
    }

    private static func download(_ url: URL, format: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) } catch { throw DeckImportError.download(error.localizedDescription) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 401 || status == 403 { throw DeckImportError.privateGoogleDeck }
        if status == 404 { throw DeckImportError.download("Google says there's no such deck. Check the link.") }
        guard (200..<300).contains(status) else { throw DeckImportError.download("Google answered \(status).") }
        // A private deck comes back as Google's sign-in page.
        guard GoogleSlidesLink.looksLike(format, data: data) else { throw DeckImportError.privateGoogleDeck }
        return data
    }

    #if os(iOS)
    /// iPad and iPhone: QuickLook (inside WebKit) can draw PowerPoint and Keynote files. Each slide is
    /// photographed from that rendering (the web view's own snapshot, not the screen) at up to 3840 px wide.
    private static func capture(url: URL, ext: String, into deck: inout ImportedDeck, lessonId: UUID) async throws {
        let expected = deck.outline.map { o in o.slides.count }
        let shown = deck.outline?.slides.filter { !$0.hidden }.count
        let images = try await WebSlideCapture().capture(url: url, ext: ext, expected: [expected, shown].compactMap { $0 }, aspect: deck.outline?.aspect)
        var saved = [(file: String, slideId: UUID)]()
        for img in images {
            let id = UUID()
            guard let png = pngData(img) else { continue }
            saved.append((try SlideStore.shared.savePNG(png, lessonId: lessonId, slideId: id), id))
        }
        deck.pictures = saved
        deck.pictureWidth = images.map(\.width).min()
    }
    #endif
}

#if os(iOS)
/// Draws a PowerPoint or Keynote file with WebKit (which uses QuickLook for them on iOS) and
/// snapshots each slide. Best effort: if the slides can't be found in the rendering, it throws
/// and the teacher is asked for a PDF export instead.
@MainActor
final class WebSlideCapture: NSObject, WKNavigationDelegate {
    enum Failure: Error { case didNotLoad, noSlides }

    private var web: WKWebView?
    private var loaded: CheckedContinuation<Void, Error>?

    func capture(url: URL, ext: String, expected: [Int], aspect: Double?) async throws -> [CGImage] {
        // A private copy WebKit may read (the original is security-scoped).
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("deck.\(ext)")
        try FileManager.default.copyItem(at: url, to: copy)

        let width: CGFloat = 1024
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: width * 0.75), configuration: WKWebViewConfiguration())
        web.navigationDelegate = self
        web.isOpaque = true
        web.alpha = 0.011 // in the window so WebKit lays it out, but not seen
        self.web = web
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { throw Failure.didNotLoad }
        window.addSubview(web)
        web.frame.origin = CGPoint(x: -width - 100, y: 0)
        defer { web.removeFromSuperview(); self.web = nil }

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.loaded = c
            web.loadFileURL(copy, allowingReadAccessTo: dir)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(30))
                self?.loaded?.resume(throwing: Failure.didNotLoad)
                self?.loaded = nil
            }
        }
        try await Task.sleep(for: .seconds(1.5)) // let QuickLook finish laying out

        let script = """
        (function(expected, aspect) {
          var W = document.documentElement.scrollWidth || window.innerWidth;
          var all = document.querySelectorAll('body *'), c = [];
          for (var i = 0; i < all.length; i++) {
            var r = all[i].getBoundingClientRect();
            if (r.width < W * 0.5 || r.height < 40) continue;
            var a = r.width / r.height;
            if (a < 1.0 || a > 2.6) continue;
            if (aspect > 0 && Math.abs(a - aspect) / aspect > 0.05) continue;
            c.push({x: r.left + window.scrollX, y: r.top + window.scrollY, w: r.width, h: r.height, e: all[i]});
          }
          var groups = {};
          for (var j = 0; j < c.length; j++) { var k = Math.round(c[j].w) + 'x' + Math.round(c[j].h); (groups[k] = groups[k] || []).push(c[j]); }
          var best = null;
          for (var key in groups) {
            var g = groups[key].filter(function(a) { return !groups[key].some(function(b) { return b !== a && b.e.contains(a.e); }); });
            if (expected.indexOf(g.length) >= 0) { best = g; break; }
            if (expected.length === 0 && g.length > 0 && (!best || g.length > best.length)) best = g;
          }
          if (!best) return null;
          best.sort(function(a, b) { return a.y - b.y; });
          return JSON.stringify(best.map(function(r) { return [r.x, r.y, r.w, r.h]; }));
        })(\(expected), \(aspect ?? 0))
        """
        guard let json = try await web.evaluateJavaScript(script) as? String,
              let rects = try? JSONDecoder().decode([[Double]].self, from: Data(json.utf8)), !rects.isEmpty else { throw Failure.noSlides }

        var images = [CGImage]()
        let scale = web.window?.screen.scale ?? 2
        for r in rects {
            let rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
            // Bring the slide into view, then snapshot just it, as wide as 3840 px.
            web.frame.size.height = max(web.frame.height, rect.height + 20)
            web.scrollView.setContentOffset(CGPoint(x: 0, y: max(0, rect.minY - 10)), animated: false)
            try await Task.sleep(for: .milliseconds(250))
            let config = WKSnapshotConfiguration()
            config.rect = rect.offsetBy(dx: -web.scrollView.contentOffset.x, dy: -web.scrollView.contentOffset.y)
            config.snapshotWidth = NSNumber(value: Double(3840 / scale))
            config.afterScreenUpdates = true
            let img = try await web.takeSnapshot(configuration: config)
            if let cg = img.cgImage { images.append(cg) }
        }
        guard !images.isEmpty else { throw Failure.noSlides }
        return images
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error)
        loaded = nil
    }
}
#endif
