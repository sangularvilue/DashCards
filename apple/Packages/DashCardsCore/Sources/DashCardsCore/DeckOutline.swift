// What DashCards can read from a presentation file without drawing it:
// the slides in order, their titles and text, speaker notes and embedded
// pictures (PowerPoint), or just how many slides there are (Keynote).
//
// Drawing slides faithfully needs PowerPoint or Keynote (or Apple's
// QuickLook on iPhone and iPad), so the pictures come from a PDF export or
// from QuickLook; the outline gives the notes and pairs with them by order.

import Foundation

/// One slide of a deck, as read from the file.
public struct DeckSlide: Equatable, Sendable {
    public var number: Int
    public var title: String?
    /// All the slide's text, one paragraph per line.
    public var text: String
    public var notes: String?
    /// Pictures placed on the slide (paths inside the file, e.g. "ppt/media/image1.png").
    public var media: [String]
    /// Hidden in the slideshow.
    public var hidden: Bool

    public init(number: Int, title: String? = nil, text: String = "", notes: String? = nil, media: [String] = [], hidden: Bool = false) {
        self.number = number
        self.title = title
        self.text = text
        self.notes = notes
        self.media = media
        self.hidden = hidden
    }
}

public struct DeckOutline: Equatable, Sendable {
    public enum Kind: String, Sendable { case powerPoint, keynote, pdf }
    public var kind: Kind
    public var slides: [DeckSlide]
    /// Width ÷ height of the slides, if the file says.
    public var aspect: Double?
    /// Keynote only: the order of slides can't be read, just how many there are.
    public var orderKnown: Bool

    public init(kind: Kind, slides: [DeckSlide], aspect: Double? = nil, orderKnown: Bool = true) {
        self.kind = kind
        self.slides = slides
        self.aspect = aspect
        self.orderKnown = orderKnown
    }
}

public enum DeckError: LocalizedError, Equatable {
    case notAPresentation
    case noSlides

    public var errorDescription: String? {
        switch self {
        case .notAPresentation: "That file isn't a PowerPoint or Keynote presentation."
        case .noSlides: "That presentation has no slides."
        }
    }
}

// MARK: PowerPoint

public enum PPTXOutline {
    /// Reads a .pptx (or .ppsx/.potx) file's slides, titles, text and speaker notes.
    public static func read(_ data: Data) throws -> DeckOutline {
        let zip: ZipReader
        do { zip = try ZipReader(data: data) } catch { throw DeckError.notAPresentation }
        guard zip.contains("ppt/presentation.xml") else { throw DeckError.notAPresentation }
        let pres = try XMLNode.parse(zip.read("ppt/presentation.xml"))
        let rels = relationships(zip, of: "ppt/presentation.xml")

        var aspect: Double?
        if let sz = pres.first("sldSz"), let cx = Double(sz["cx"] ?? ""), let cy = Double(sz["cy"] ?? ""), cy > 0 { aspect = cx / cy }

        let ids = pres.first("sldIdLst")?.children.filter { $0.name == "sldId" } ?? []
        var slides = [DeckSlide]()
        for sid in ids {
            guard let rid = sid["r:id"] ?? sid.attribute(local: "id", excluding: "id"), let target = rels[rid] else { continue }
            let path = resolve(target, from: "ppt/presentation.xml")
            guard let xml = try? XMLNode.parse(zip.read(path)) else { continue }
            var s = DeckSlide(number: slides.count + 1)
            s.hidden = xml["show"] == "0"
            let shapes = xml.all("sp")
            var paragraphs = [String]()
            for sp in shapes {
                let ph = sp.first("ph")?["type"]
                let text = paragraphsOf(sp)
                if (ph == "title" || ph == "ctrTitle"), s.title == nil {
                    let t = text.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { s.title = t }
                }
                if ph == "sldNum" || ph == "dt" || ph == "ftr" { continue }
                paragraphs += text
            }
            // Text in tables and groups too.
            for f in xml.all("graphicFrame") { paragraphs += paragraphsOf(f) }
            s.text = paragraphs.filter { !$0.isEmpty }.joined(separator: "\n")
            let slideRels = relationships(zip, of: path)
            for (rid, target) in slideRels.sorted(by: { $0.key < $1.key }) where target.contains("media/") {
                if xml.all("blip").contains(where: { $0["r:embed"] == rid }) { s.media.append(resolve(target, from: path)) }
            }
            if let notesTarget = slideRels.first(where: { $0.value.contains("notesSlide") })?.value,
               let notes = try? XMLNode.parse(zip.read(resolve(notesTarget, from: path))) {
                let body = notes.all("sp").filter { $0.first("ph")?["type"] == "body" }.flatMap(paragraphsOf)
                let t = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { s.notes = t }
            }
            slides.append(s)
        }
        guard !slides.isEmpty else { throw DeckError.noSlides }
        return DeckOutline(kind: .powerPoint, slides: slides, aspect: aspect)
    }

    /// Paragraphs of text under a node: each <a:p> is a line; <a:br/> is a line break inside it.
    static func paragraphsOf(_ node: XMLNode) -> [String] {
        node.all("p").filter { $0.prefix == "a" || $0.prefix == nil }.map { p in
            var s = ""
            p.walk { n in
                if n.name == "t" { s += n.text }
                if n.name == "br" { s += "\n" }
            }
            return s
        }
    }

    /// Relationship id → target for a part, from its _rels file.
    static func relationships(_ zip: ZipReader, of part: String) -> [String: String] {
        let dir = (part as NSString).deletingLastPathComponent
        let file = (part as NSString).lastPathComponent
        let relsPath = (dir.isEmpty ? "" : dir + "/") + "_rels/" + file + ".rels"
        guard let xml = try? XMLNode.parse(zip.read(relsPath)) else { return [:] }
        var out = [String: String]()
        for r in xml.all("Relationship") where r["TargetMode"] != "External" {
            if let id = r["Id"], let t = r["Target"] { out[id] = t }
        }
        return out
    }

    /// A relationship target relative to its part ("../media/image1.png" from "ppt/slides/slide1.xml").
    static func resolve(_ target: String, from part: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = (part as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for piece in target.split(separator: "/") {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(String(piece)) }
        }
        return parts.joined(separator: "/")
    }
}

// MARK: Keynote

public enum KeynoteOutline {
    /// What can be read from a Keynote file (a ZIP since Keynote 2013): how many slides it has.
    /// Keynote stores slides in Apple's private "IWA" format (Snappy-compressed protocol buffers),
    /// so their order, text and notes can't be read; only their count (one Index/Slide-*.iwa each).
    public static func read(_ data: Data) throws -> DeckOutline {
        let zip: ZipReader
        do { zip = try ZipReader(data: data) } catch { throw DeckError.notAPresentation }
        return try outline(paths: zip.entries.map(\.path))
    }

    /// For a Keynote package that's a folder (older files): its file paths, relative to the package.
    public static func outline(paths: [String]) throws -> DeckOutline {
        guard paths.contains(where: { $0.hasPrefix("Index/") || $0 == "Index.zip" }) else { throw DeckError.notAPresentation }
        let count = paths.filter { p in
            let name = (p as NSString).lastPathComponent
            return p.hasPrefix("Index/") && name.hasPrefix("Slide") && name.hasSuffix(".iwa") && !name.hasPrefix("SlideTemplate")
        }.count
        return DeckOutline(kind: .keynote, slides: (0..<count).map { DeckSlide(number: $0 + 1) }, orderKnown: false)
    }

    /// The low-resolution preview pictures inside a Keynote file (Data/st-*.jpg, about 356 px wide), for reference only.
    public static func previewPaths(_ zip: ZipReader) -> [String] {
        zip.entries.map(\.path).filter { $0.hasPrefix("Data/st-") }
    }
}

// MARK: Pairing

extension DeckOutline {
    /// Pairs PDF pages with this outline's slides by order. A PowerPoint PDF export leaves out hidden slides,
    /// so when the page count matches the shown slides, hidden ones are skipped.
    /// Returns, for each page, the outline slide it shows (nil when there's no match).
    public func pair(pageCount: Int) -> [DeckSlide?] {
        let shown = slides.filter { !$0.hidden }
        let source = pageCount == shown.count && pageCount != slides.count ? shown : slides
        return (0..<pageCount).map { $0 < source.count && orderKnown ? source[$0] : nil }
    }
}

// MARK: A tiny XML tree

/// Just enough XML for Office files: element names without prefixes, attributes, text.
final class XMLNode: @unchecked Sendable {
    let name: String
    let prefix: String?
    var attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""

    init(qualified: String, attributes: [String: String]) {
        if let i = qualified.firstIndex(of: ":") {
            prefix = String(qualified[..<i])
            name = String(qualified[qualified.index(after: i)...])
        } else {
            prefix = nil
            name = qualified
        }
        self.attributes = attributes
    }

    subscript(_ key: String) -> String? { attributes[key] }

    /// An attribute by local name with any prefix (e.g. "r:id" when the prefix differs).
    func attribute(local: String, excluding: String) -> String? {
        attributes.first { $0.key != excluding && $0.key.hasSuffix(":" + local) }?.value
    }

    func walk(_ f: (XMLNode) -> Void) {
        f(self)
        for c in children { c.walk(f) }
    }

    func all(_ name: String) -> [XMLNode] {
        var out = [XMLNode]()
        for c in children {
            if c.name == name { out.append(c) }
            out += c.all(name)
        }
        return out
    }

    func first(_ name: String) -> XMLNode? {
        for c in children {
            if c.name == name { return c }
            if let f = c.first(name) { return f }
        }
        return nil
    }

    static func parse(_ data: Data) throws -> XMLNode {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        guard p.parse(), let root = d.root else { throw ZipError.corrupt("bad XML") }
        return root
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack = [XMLNode]()
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let n = XMLNode(qualified: elementName, attributes: attributeDict)
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }
    }
}

// MARK: Google Slides

public enum GoogleSlidesLink {
    /// The deck ID from a Google Slides link (edit, present, pub, view, with /u/1/, …) or a bare ID.
    public static func deckId(from text: String) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comps = URLComponents(string: s), let host = comps.host?.lowercased() {
            guard host == "docs.google.com" || host == "drive.google.com" else { return nil }
            let parts = comps.path.split(separator: "/").map(String.init)
            if let i = parts.firstIndex(of: "presentation") {
                // /presentation/d/<id>/…, /presentation/u/1/d/<id>/…, /presentation/d/e/<published id>/pub
                guard let d = parts[i...].firstIndex(of: "d"), d + 1 < parts.count else { return nil }
                if parts[d + 1] == "e" { return d + 2 < parts.count && isId(parts[d + 2]) ? "e/" + parts[d + 2] : nil }
                return isId(parts[d + 1]) ? parts[d + 1] : nil
            }
            if host == "drive.google.com" {
                if let i = parts.firstIndex(of: "d"), i + 1 < parts.count, isId(parts[i + 1]) { return parts[i + 1] }
                if let id = comps.queryItems?.first(where: { $0.name == "id" })?.value, isId(id) { return id }
            }
            return nil
        }
        return isId(s) && s.count >= 25 ? s : nil
    }

    static func isId(_ s: String) -> Bool {
        s.count >= 10 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Where to download the deck as a PDF (pictures) or PowerPoint file (speaker notes).
    public static func exportURL(deckId: String, format: String) -> URL {
        if deckId.hasPrefix("e/") {
            // A published-to-the-web deck has its own export path.
            return URL(string: "https://docs.google.com/presentation/d/\(deckId)/pub?output=\(format)")!
        }
        return URL(string: "https://docs.google.com/presentation/d/\(deckId)/export/\(format)")!
    }

    /// Is this download what was asked for, or Google's sign-in page?
    public static func looksLike(_ format: String, data: Data) -> Bool {
        switch format {
        case "pdf": return data.starts(with: Array("%PDF".utf8))
        case "pptx": return data.starts(with: [0x50, 0x4B, 0x03, 0x04])
        default: return false
        }
    }
}
