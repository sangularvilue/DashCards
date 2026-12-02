import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import DashCardsCore

/// What an import found: the deck's PDF (kept whole so slides stay sharp) and, for Google Slides,
/// an outline from its PowerPoint export (titles and speaker notes) to pair with the pages by order.
struct ImportedDeck {
    enum Kind { case pdf, google }
    var kind: Kind
    var name: String
    var outline: DeckOutline?
    /// The PDF, saved beside the presentation.
    var pdfFile: String
    var pdf: PDFDeck

    var slideCount: Int { pdf.pageCount }
    var notesCount: Int { outline?.slides.filter { $0.notes != nil }.count ?? 0 }

    /// The presentation's slides: the PDF's pages, with the outline's titles and notes where there is one.
    func slides() -> [LessonSlide] {
        let paired = outline?.pair(pageCount: pdf.pageCount) ?? Array(repeating: nil, count: pdf.pageCount)
        let titles = pdf.titles(), texts = pdf.texts()
        return (0..<pdf.pageCount).map { i in
            let o = paired[i]
            return LessonSlide(file: pdfFile, page: i, title: o?.title ?? titles[i], notes: o?.notes,
                               text: o.map(\.text).flatMap { $0.isEmpty ? nil : $0 } ?? texts[i], aspect: pdf.aspect(i))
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
        case .unknownFile: "DashCards imports PDFs and Google Slides links. Export PowerPoint or Keynote decks as a PDF first."
        }
    }
}

@MainActor
enum DeckImporter {
    /// Reads a PDF the teacher chose.
    static func importFile(_ url: URL, lessonId: UUID) async throws -> ImportedDeck {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard data.starts(with: Array("%PDF".utf8)) else { throw DeckImportError.unknownFile }
        return try pdf(data, name: url.deletingPathExtension().lastPathComponent, lessonId: lessonId, kind: .pdf)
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

}
