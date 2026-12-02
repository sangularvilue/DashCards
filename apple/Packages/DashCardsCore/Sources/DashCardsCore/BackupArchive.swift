// Complete backups (version 3): the library and the files that live beside it,
// the scanned answer images and lesson slide files, so a backup restored on a new
// device has everything.
//
// The file is one JSON header line, then frames, streamed so a 300 MB backup never
// sits in memory (or in base64) whole:
//
//   {"format":"dashcards-backup","version":3,"encrypted":true,"kdf":{…},"nonce":"<8 bytes>","chunk":1048576}\n
//   frame*  = UInt32 length (big-endian) + bytes
//
// Encrypted, each frame is one chunk of the archive sealed with AES-256-GCM (key from
// PBKDF2 as in version 2): nonce = the header's 8 random bytes + the chunk's number
// (UInt32 BE), and the header line is authenticated with every chunk, so chunks can't be
// swapped, reordered or moved to another backup. Unencrypted, frames are plain chunks.
//
// The archive inside the chunks:
//
//   "DCAR", then records: kind (UInt8), path length (UInt16 BE), path (UTF-8),
//   data length (UInt64 BE), data
//     kind 0 = meta (JSON: app, savedAt, counts), 1 = library JSON,
//     2 = scan ("<submission>/<item>.jpg" or "…-partN.jpg"), 3 = slide ("<lesson>/<file>"),
//     4 = question picture ("<sha256>.jpg" or ".png", checked against its bytes on restore),
//     255 = end (a file that stops before it is damaged).
//
// Only files the library refers to go in, each once. Paths are checked again on restore.

import CryptoKit
import Foundation

public enum BackupFileKind: UInt8, Sendable {
    case scan = 2
    case slide = 3
    case media = 4
}

/// Where the files live on this device.
public struct BackupFolders: Sendable {
    public var scans: URL
    public var slides: URL
    /// Question pictures (by default "Media" beside the slides folder).
    public var media: URL

    public init(scans: URL, slides: URL, media: URL? = nil) {
        self.scans = scans
        self.slides = slides
        self.media = media ?? slides.deletingLastPathComponent().appendingPathComponent("Media", isDirectory: true)
    }

    public func url(_ kind: BackupFileKind, _ path: String) -> URL {
        switch kind {
        case .scan: scans.appendingPathComponent(path)
        case .slide: slides.appendingPathComponent(path)
        case .media: media.appendingPathComponent(path)
        }
    }
}

/// One file that goes in a backup.
public struct BackupItem: Hashable, Sendable {
    public var kind: BackupFileKind
    /// Relative to its folder.
    public var path: String
    public var size: Int64
}

/// What a backup of this library would hold, and about how big it would be.
public struct BackupInventory: Sendable {
    public var items: [BackupItem] = []
    /// Scanned answers with a picture here (multi-page parts count with their answer).
    public var scans = 0
    /// Lessons with at least one slide file here.
    public var lessons = 0
    /// Question pictures here.
    public var pictures = 0
    /// Files the library refers to that aren't on this device (scanned or imported elsewhere).
    public var missing = 0
    public var libraryBytes: Int64 = 0

    public var fileBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    public var hasFiles: Bool { !items.isEmpty }

    /// "Includes 412 scanned answers and 3 lessons' slides · about 64 MB"
    public func summary(includingFiles: Bool) -> String {
        let size = "about " + ByteCountFormatter.string(fromByteCount: max(1024, libraryBytes + (includingFiles ? fileBytes : 0)), countStyle: .file)
        guard includingFiles, hasFiles else { return "Classes, students, quizzes and results · \(size)" }
        var parts = [String]()
        if scans > 0 { parts.append("\(scans) scanned answer\(scans == 1 ? "" : "s")") }
        if lessons > 0 { parts.append("\(lessons) presentation\(lessons == 1 ? "'s" : "s'") slides") }
        if pictures > 0 { parts.append("\(pictures) question picture\(pictures == 1 ? "" : "s")") }
        return "Includes " + parts.joined(separator: " and ") + " · " + size
    }
}

/// How the files of a backup are brought in.
public enum RestoreMode: Sendable {
    /// Keep what's here; bring in what's new.
    case add
    /// Make this device match the backup.
    case replace
}

/// Which files of a backup to write, decided from the library the restore will leave.
public struct RestorePlan: Sendable {
    /// The library after the restore.
    public let result: Library
    let scans: Set<String>
    let slides: Set<String>
    let media: Set<String>
    /// Submissions and lessons whose copy from the backup is the one kept: their files overwrite.
    let fromBackup: Set<UUID>

    /// Write this file? Only files the resulting library refers to. A file already here is
    /// kept unless its submission or lesson came from the backup.
    public func shouldWrite(_ kind: BackupFileKind, _ path: String, existsHere: Bool) -> Bool {
        let owner: Substring
        switch kind {
        case .scan:
            guard let base = Backup.scanAnswerPath(path), scans.contains(base) else { return false }
            owner = base.split(separator: "/")[0]
        case .slide:
            guard SyncMessage.isValidSlidePath(path), slides.contains(path) else { return false }
            owner = path.split(separator: "/")[0]
        case .media:
            // Named by content: one already here is the same picture.
            return MediaName.isValid(path) && media.contains(path) && !existsHere
        }
        guard existsHere, let id = UUID(uuidString: String(owner)) else { return true }
        return fromBackup.contains(id)
    }
}

/// What a restore wrote.
public struct RestoreResult: Sendable, Equatable {
    public var written = 0
    public var kept = 0
    /// Entries with paths that aren't a scan or slide file: never written.
    public var rejected = 0
}

public extension Backup {
    /// Chunk size for new backups (plaintext bytes per sealed chunk).
    static let chunkSize = 1 << 20

    /// "<submission>/<item>.jpg" for a scan file (the answer itself or one of its "-partN" pieces); nil if it isn't one.
    static func scanAnswerPath(_ p: String) -> String? {
        if SyncMessage.isValidScanPath(p) { return p }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil, parts[1].hasSuffix(".jpg") else { return nil }
        let stem = parts[1].dropLast(4)
        guard let dash = stem.range(of: "-part", options: .backwards) else { return nil }
        let item = stem[..<dash.lowerBound], n = stem[dash.upperBound...]
        guard UUID(uuidString: String(item)) != nil, let k = Int(n), (1...999).contains(k), String(k) == n else { return nil }
        return "\(parts[0])/\(item).jpg"
    }

    /// Is this a path a backup may write? Scans and slides only, in their own folder shapes.
    static func isValidFilePath(_ kind: BackupFileKind, _ p: String) -> Bool {
        switch kind {
        case .scan: scanAnswerPath(p) != nil
        case .slide: SyncMessage.isValidSlidePath(p)
        case .media: MediaName.isValid(p)
        }
    }

    /// The files of this library that are on this device, each once, with sizes.
    static func inventory(of lib: Library, in folders: BackupFolders) -> BackupInventory {
        var inv = BackupInventory()
        inv.libraryBytes = Int64((try? lib.encoded().count) ?? 0)
        let fm = FileManager.default
        func size(_ url: URL) -> Int64? {
            guard let a = try? fm.attributesOfItem(atPath: url.path), a[.type] as? FileAttributeType == .typeRegular else { return nil }
            return (a[.size] as? NSNumber)?.int64Value
        }

        // Scans: list each submission's folder once, for the answers and their "-partN" pieces.
        let answers = lib.scanImagePaths
        let bySubmission = Dictionary(grouping: answers) { String($0.split(separator: "/")[0]) }
        for (sub, paths) in bySubmission.sorted(by: { $0.key < $1.key }) {
            let names = Set((try? fm.contentsOfDirectory(atPath: folders.scans.appendingPathComponent(sub).path)) ?? [])
            for name in names.sorted() {
                let p = "\(sub)/\(name)"
                guard let base = scanAnswerPath(p), answers.contains(base), let s = size(folders.url(.scan, p)) else { continue }
                inv.items.append(BackupItem(kind: .scan, path: p, size: s))
            }
            for p in paths {
                if names.contains(String(p.split(separator: "/")[1])) { inv.scans += 1 } else { inv.missing += 1 }
            }
        }

        // Slides: each lesson's files.
        var seen = Set<String>()
        for lesson in lib.lessons {
            var any = false
            for file in lesson.slideFiles.sorted() {
                let p = "\(lesson.id.uuidString)/\(file)"
                guard SyncMessage.isValidSlidePath(p), seen.insert(p).inserted else { continue }
                if let s = size(folders.url(.slide, p)) {
                    inv.items.append(BackupItem(kind: .slide, path: p, size: s))
                    any = true
                } else {
                    inv.missing += 1
                }
            }
            if any { inv.lessons += 1 }
        }

        // Question pictures: each once.
        for name in lib.mediaNames.sorted() {
            if let s = size(folders.url(.media, name)) {
                inv.items.append(BackupItem(kind: .media, path: name, size: s))
                inv.pictures += 1
            } else {
                inv.missing += 1
            }
        }
        return inv
    }

    /// Decide which files a restore writes.
    static func plan(current: Library, backup: Library, mode: RestoreMode) -> RestorePlan {
        let result: Library
        var fromBackup = Set<UUID>()
        switch mode {
        case .replace:
            result = backup
            fromBackup = Set(backup.submissions.map(\.id)).union(backup.lessons.map(\.id))
        case .add:
            var merged = current
            merged.importBackup(backup)
            result = merged
            let hereSubs = Dictionary(current.submissions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let afterSubs = Dictionary(merged.submissions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for s in backup.submissions where afterSubs[s.id] == s && hereSubs[s.id] != s { fromBackup.insert(s.id) }
            let hereLessons = Dictionary(current.lessons.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let afterLessons = Dictionary(merged.lessons.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for l in backup.lessons where afterLessons[l.id] == l && hereLessons[l.id] != l { fromBackup.insert(l.id) }
        }
        let slides = Set(result.lessons.flatMap { l in l.slideFiles.map { "\(l.id.uuidString)/\($0)" } })
        return RestorePlan(result: result, scans: result.scanImagePaths, slides: slides, media: result.mediaNames, fromBackup: fromBackup)
    }

    /// Write a backup to `url`: locked with `passphrase` (at least 8 characters) or plain, holding the
    /// library and `files` (read from `folders`; a file that has gone missing is left out).
    /// Streams: memory stays around one file plus one chunk. Returns how many files went in.
    @discardableResult
    static func write(_ lib: Library, files: [BackupItem], from folders: BackupFolders, to url: URL,
                      passphrase: String?, iterations: Int = iterations, chunkSize: Int = chunkSize,
                      progress: ((Double) -> Void)? = nil) throws -> Int {
        if let passphrase, passphrase.count < 8 { throw BackupError.tooShort }
        var header = Header(encrypted: passphrase != nil, chunk: chunkSize)
        var key: SymmetricKey?
        if let passphrase {
            let salt = randomBytes(16)
            key = try deriveKey(passphrase, salt: salt, iterations: iterations)
            header.kdf = .init(iterations: iterations, salt: salt.base64EncodedString())
            header.nonce = randomBytes(8).base64EncodedString()
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let headerLine = try enc.encode(header)

        let fm = FileManager.default
        try? fm.removeItem(at: url)
        guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        var ok = false
        defer { if !ok { try? fm.removeItem(at: url) } }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        try out.write(contentsOf: headerLine + Data([0x0A]))

        let library = try lib.encoded()
        let total = Double(library.count) + Double(files.reduce(0) { $0 + $1.size })
        let w = ChunkWriter(out: out, key: key, noncePrefix: header.nonce.flatMap { Data(base64Encoded: $0) } ?? Data(),
                            aad: headerLine, size: chunkSize)
        w.onChunk = { done in progress?(min(1, Double(done) / max(1, total))) }

        let scans = Set(files.filter { $0.kind == .scan }.compactMap { scanAnswerPath($0.path) })
        let lessons = Set(files.filter { $0.kind == .slide }.map { $0.path.split(separator: "/")[0] })
        let meta = Meta(savedAt: Date(), scans: scans.count, lessons: lessons.count, pictures: files.filter { $0.kind == .media }.count,
                        files: files.count, bytes: files.reduce(0) { $0 + $1.size })
        try w.write(Data("DCAR".utf8))
        try w.record(0, "meta.json", try enc.encode(meta))
        try w.record(1, "library.json", library)
        var seen = Set<String>(), written = 0
        for f in files where seen.insert("\(f.kind.rawValue)/\(f.path)").inserted && isValidFilePath(f.kind, f.path) {
            try autoreleasepool {
                guard let data = try? Data(contentsOf: folders.url(f.kind, f.path), options: .mappedIfSafe) else { return }
                try w.record(f.kind.rawValue, f.path, data)
                written += 1
            }
        }
        try w.record(255, "", Data())
        try w.finish()
        progress?(1)
        ok = true
        return written
    }

    /// Does the backup at `url` need a passphrase? Reads only the start of a version 3 file.
    static func isEncrypted(fileAt url: URL) throws -> Bool {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let head = try fh.read(upToCount: 64 << 10) ?? Data()
        if let (h, _) = v3Header(head) { return h.encrypted }
        try fh.seek(toOffset: 0)
        return isEncrypted(try fh.readToEnd() ?? Data())
    }

    /// Open the backup at `url`: version 3 (library and files), version 2, or a plain library file.
    /// Reads the library now; the files are read by `BackupArchive.restore`.
    static func read(at url: URL, passphrase: String?) throws -> BackupArchive {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let head = try fh.read(upToCount: 64 << 10) ?? Data()
        guard let (header, lineLength) = v3Header(head) else {
            try fh.seek(toOffset: 0)
            let lib = try open(try fh.readToEnd() ?? Data(), passphrase: passphrase)
            return BackupArchive(library: lib, meta: nil, source: nil)
        }
        let source = try V3Source(header: header, headerLine: head.prefix(lineLength), passphrase: passphrase, url: url)
        try fh.seek(toOffset: UInt64(lineLength + 1))
        let r = source.reader(FileSource(fh))
        let (meta, lib) = try readStart(r)
        return BackupArchive(library: lib, meta: meta, source: source)
    }

    internal static func openV3(_ data: Data, passphrase: String?) throws -> Library? {
        guard let (header, lineLength) = v3Header(data.prefix(64 << 10)) else { return nil }
        let source = try V3Source(header: header, headerLine: data.prefix(lineLength), passphrase: passphrase, url: nil)
        return try readStart(source.reader(DataSource(data.dropFirst(lineLength + 1)))).1
    }
}

/// An opened backup: its library now, its files when the teacher chooses how to restore.
public final class BackupArchive: @unchecked Sendable {
    public let library: Library
    public let savedAt: Date?
    /// Scanned answers and lessons with slides it holds (0 for older backups, which hold none).
    public let scans: Int
    public let lessons: Int
    /// Question pictures it holds.
    public let pictures: Int
    public let files: Int
    public let fileBytes: Int64
    fileprivate let source: V3Source?

    fileprivate init(library: Library, meta: Backup.Meta?, source: V3Source?) {
        self.library = library
        savedAt = meta?.savedAt
        scans = meta?.scans ?? 0
        lessons = meta?.lessons ?? 0
        pictures = meta?.pictures ?? 0
        files = meta?.files ?? 0
        fileBytes = meta?.bytes ?? 0
        self.source = source
    }

    /// "412 scanned answers and 3 lessons' slides", or nil when it holds no files.
    public var filesDescription: String? {
        var parts = [String]()
        if scans > 0 { parts.append("\(scans) scanned answer\(scans == 1 ? "" : "s")") }
        if lessons > 0 { parts.append("\(lessons) presentation\(lessons == 1 ? "'s" : "s'") slides") }
        if pictures > 0 { parts.append("\(pictures) question picture\(pictures == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    /// Write the backup's files into `folders`, as `plan` decides. Streams the file again; nothing
    /// is written outside the scan and slide folder shapes.
    public func restore(into folders: BackupFolders, plan: RestorePlan, progress: ((Double) -> Void)? = nil) throws -> RestoreResult {
        var result = RestoreResult()
        guard let source, let url = source.url else { return result }
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let total = Double((try? fh.seekToEnd()) ?? 1)
        try fh.seek(toOffset: UInt64(source.headerLine.count + 1))
        let file = FileSource(fh)
        let r = source.reader(file)
        r.onChunk = { progress?(min(1, Double(file.consumed) / max(1, total))) }
        _ = try Backup.readStart(r)
        let fm = FileManager.default
        while true {
            let rec = try Backup.readRecordHeader(r)
            if rec.kind == 255 { break }
            guard let kind = BackupFileKind(rawValue: rec.kind), Backup.isValidFilePath(kind, rec.path) else {
                try r.skip(rec.length)
                result.rejected += 1
                continue
            }
            let dest = folders.url(kind, rec.path)
            guard plan.shouldWrite(kind, rec.path, existsHere: fm.fileExists(atPath: dest.path)) else {
                try r.skip(rec.length)
                result.kept += 1
                continue
            }
            var bad = false
            try autoreleasepool {
                let data = try r.read(Int(rec.length))
                // A picture is only ever written under its own content's name.
                if kind == .media && !MediaName.matches(data, name: rec.path) { bad = true; return }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                #if os(iOS)
                try data.write(to: dest, options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: dest, options: .atomic)
                #endif
            }
            if bad { result.rejected += 1 } else { result.written += 1 }
        }
        progress?(1)
        return result
    }
}

// MARK: - Internals

extension Backup {
    struct Header: Codable {
        struct KDF: Codable { var name = "PBKDF2"; var hash = "SHA-256"; var iterations: Int; var salt: String }
        var format = "dashcards-backup"
        var version = 3
        var encrypted: Bool
        var kdf: KDF?
        var nonce: String?
        var chunk: Int
    }

    struct Meta: Codable {
        var app = "dashcards-apple"
        var savedAt: Date
        var scans: Int
        var lessons: Int
        /// Question pictures (nil in backups from before pictures).
        var pictures: Int?
        var files: Int
        var bytes: Int64
    }

    struct RecordHeader { var kind: UInt8; var path: String; var length: UInt64 }

    /// The header and the length of its line, when `head` starts a version 3 backup.
    static func v3Header(_ head: Data) -> (Header, Int)? {
        guard head.first == UInt8(ascii: "{"), let nl = head.firstIndex(of: 0x0A) else { return nil }
        let line = head[head.startIndex..<nl]
        guard let h = try? JSONDecoder().decode(Header.self, from: line), h.format == "dashcards-backup", h.version == 3 else { return nil }
        return (h, line.count)
    }

    static func readRecordHeader(_ r: ChunkReader) throws -> RecordHeader {
        let h = try r.read(3)
        let kind = h[h.startIndex]
        let pathLength = Int(h[h.startIndex + 1]) << 8 | Int(h[h.startIndex + 2])
        guard pathLength <= 512 else { throw BackupError.damaged }
        guard let path = String(data: try r.read(pathLength), encoding: .utf8) else { throw BackupError.damaged }
        let n = try r.read(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard n < 1 << 34 else { throw BackupError.damaged }
        return RecordHeader(kind: kind, path: path, length: n)
    }

    /// The magic, meta and library at the start of the archive.
    static func readStart(_ r: ChunkReader) throws -> (Meta?, Library) {
        guard try r.read(4) == Data("DCAR".utf8) else { throw BackupError.damaged }
        var meta: Meta?
        while true {
            let rec = try readRecordHeader(r)
            guard rec.length < 1 << 30 else { throw BackupError.damaged }
            let body = try r.read(Int(rec.length))
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .deferredToDate
            switch rec.kind {
            case 0: meta = try? dec.decode(Meta.self, from: body)
            case 1: return (meta, try Library.decode(body))
            default: throw BackupError.damaged
            }
        }
    }

    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        d.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }
}

/// The key and nonce of an opened version 3 backup, kept so its files can be read after the teacher chooses.
private struct V3Source {
    let header: Backup.Header
    let headerLine: Data
    let key: SymmetricKey?
    let noncePrefix: Data
    let url: URL?

    init(header: Backup.Header, headerLine: Data, passphrase: String?, url: URL?) throws {
        guard (1...(16 << 20)).contains(header.chunk) else { throw BackupError.notABackup }
        self.header = header
        self.headerLine = Data(headerLine)
        self.url = url
        if header.encrypted {
            guard let passphrase else { throw BackupError.wrongPassphrase }
            guard let kdf = header.kdf, let salt = Data(base64Encoded: kdf.salt), (1...10_000_000).contains(kdf.iterations),
                  let prefix = header.nonce.flatMap({ Data(base64Encoded: $0) }), prefix.count == 8 else { throw BackupError.notABackup }
            key = try Backup.deriveKey(passphrase, salt: salt, iterations: kdf.iterations)
            noncePrefix = prefix
        } else {
            key = nil
            noncePrefix = Data()
        }
    }

    func reader(_ source: ByteSource) -> ChunkReader {
        ChunkReader(source: source, key: key, noncePrefix: noncePrefix, aad: headerLine, maxChunk: header.chunk + 16)
    }
}

protocol ByteSource: AnyObject {
    /// Up to `n` bytes; fewer only at the end.
    func read(_ n: Int) throws -> Data
}

final class FileSource: ByteSource {
    let fh: FileHandle
    private(set) var consumed: Int64 = 0
    init(_ fh: FileHandle) { self.fh = fh }
    func read(_ n: Int) throws -> Data {
        let d = try fh.read(upToCount: n) ?? Data()
        consumed += Int64(d.count)
        return d
    }
}

final class DataSource: ByteSource {
    let data: Data
    var pos: Int
    init(_ data: Data) { self.data = data; pos = data.startIndex }
    func read(_ n: Int) throws -> Data {
        let end = min(data.endIndex, pos + n)
        defer { pos = end }
        return data[pos..<end]
    }
}

private func nonce(_ prefix: Data, _ counter: UInt32) throws -> AES.GCM.Nonce {
    var n = prefix
    withUnsafeBytes(of: counter.bigEndian) { n.append(contentsOf: $0) }
    return try AES.GCM.Nonce(data: n)
}

/// Splits the archive into chunks, seals each (when locked) and frames it.
final class ChunkWriter {
    let out: FileHandle
    let key: SymmetricKey?
    let noncePrefix: Data
    let aad: Data
    let size: Int
    var onChunk: ((Int64) -> Void)?
    private var buf = Data()
    private var counter: UInt32 = 0
    private var done: Int64 = 0

    init(out: FileHandle, key: SymmetricKey?, noncePrefix: Data, aad: Data, size: Int) {
        self.out = out
        self.key = key
        self.noncePrefix = noncePrefix
        self.aad = aad
        self.size = size
        buf.reserveCapacity(size)
    }

    func record(_ kind: UInt8, _ path: String, _ data: Data) throws {
        let p = Data(path.utf8)
        var h = Data([kind, UInt8(p.count >> 8), UInt8(p.count & 0xFF)]) + p
        withUnsafeBytes(of: UInt64(data.count).bigEndian) { h.append(contentsOf: $0) }
        try write(h)
        try write(data)
    }

    func write(_ d: Data) throws {
        var i = d.startIndex
        while i < d.endIndex {
            let n = min(size - buf.count, d.endIndex - i)
            buf.append(d[i..<(i + n)])
            i += n
            if buf.count == size { try flush() }
        }
    }

    func finish() throws { try flush() }

    private func flush() throws {
        guard !buf.isEmpty else { return }
        let body: Data
        if let key {
            let box = try AES.GCM.seal(buf, using: key, nonce: nonce(noncePrefix, counter), authenticating: aad)
            body = box.ciphertext + box.tag
        } else {
            body = buf
        }
        var frame = Data(capacity: body.count + 4)
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        try out.write(contentsOf: frame)
        done += Int64(buf.count)
        counter += 1
        buf.removeAll(keepingCapacity: true)
        onChunk?(done)
    }
}

/// Reads frames, opens each chunk (checking its number and the header) and hands out the archive's bytes.
final class ChunkReader {
    let source: ByteSource
    let key: SymmetricKey?
    let noncePrefix: Data
    let aad: Data
    let maxChunk: Int
    var onChunk: (() -> Void)?
    private var buf = Data()
    private var pos = 0
    private var counter: UInt32 = 0

    init(source: ByteSource, key: SymmetricKey?, noncePrefix: Data, aad: Data, maxChunk: Int) {
        self.source = source
        self.key = key
        self.noncePrefix = noncePrefix
        self.aad = aad
        self.maxChunk = maxChunk
    }

    private func next() throws {
        let len = try source.read(4)
        guard len.count == 4 else { throw BackupError.damaged } // ended before the end record
        let n = Int(len.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard n > 0, n <= maxChunk else { throw BackupError.damaged }
        let body = try source.read(n)
        guard body.count == n else { throw BackupError.damaged }
        if let key {
            guard n > 16 else { throw BackupError.damaged }
            let plain: Data
            do {
                let box = try AES.GCM.SealedBox(nonce: nonce(noncePrefix, counter), ciphertext: body.dropLast(16), tag: body.suffix(16))
                plain = try AES.GCM.open(box, using: key, authenticating: aad)
            } catch {
                throw counter == 0 ? BackupError.wrongPassphrase : BackupError.damaged
            }
            buf = plain
        } else {
            buf = body
        }
        pos = 0
        counter += 1
        onChunk?()
    }

    func read(_ n: Int) throws -> Data {
        var out = Data(capacity: n)
        while out.count < n {
            if pos == buf.count { try next() }
            let k = min(n - out.count, buf.count - pos)
            let start = buf.startIndex + pos
            out.append(buf[start..<(start + k)])
            pos += k
        }
        return out
    }

    func skip(_ n: UInt64) throws {
        var left = n
        while left > 0 {
            if pos == buf.count { try next() }
            let k = min(Int(min(left, UInt64(Int.max))), buf.count - pos)
            pos += k
            left -= UInt64(k)
        }
    }
}
