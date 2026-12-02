// A small ZIP reader: enough to open .pptx files (and other Office files),
// which are ZIP archives of XML and pictures. Foundation has no ZIP API on
// iOS, and Apple's Compression/AppleArchive don't read ZIP, so this reads the
// central directory itself and inflates entries with the Compression
// framework's raw DEFLATE (COMPRESSION_ZLIB is raw DEFLATE, no zlib header).
//
// Supports stored (0) and deflated (8) entries, including archives that use
// data descriptors (sizes come from the central directory). No ZIP64, no
// encryption, no multi-disk archives: none of which Office files use.

import Foundation
import Compression

public enum ZipError: LocalizedError, Equatable {
    case notAZip
    case unsupported(String)
    case corrupt(String)
    case missing(String)

    public var errorDescription: String? {
        switch self {
        case .notAZip: "That file isn't a ZIP archive (or a PowerPoint file)."
        case .unsupported(let why): "That file uses something DashCards can't open: \(why)."
        case .corrupt(let why): "That file looks damaged (\(why))."
        case .missing(let name): "That file is missing \(name)."
        }
    }
}

public struct ZipReader: Sendable {
    public struct Entry: Equatable, Sendable {
        public var path: String
        public var method: UInt16
        public var compressedSize: Int
        public var size: Int
        var localHeaderOffset: Int
        var flags: UInt16
    }

    public let data: Data
    /// Entries in central-directory order.
    public let entries: [Entry]
    private let byPath: [String: Int]

    /// The biggest single entry this will inflate (a guard against "zip bombs").
    public static let maxEntrySize = 200 << 20

    public init(data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }

        // The end-of-central-directory record is in the last 22 + 65535 bytes.
        guard bytes.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = bytes.count - 22
        let floor = max(0, bytes.count - 22 - 65_535)
        while i >= floor {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(u16(eocd + 10))
        let cdSize = Int(u32(eocd + 12))
        let cdOffset = Int(u32(eocd + 16))
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw ZipError.unsupported("ZIP64") }
        guard cdOffset + cdSize <= bytes.count else { throw ZipError.corrupt("central directory out of range") }

        var list = [Entry]()
        var map = [String: Int]()
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= bytes.count, u32(p) == 0x0201_4B50 else { throw ZipError.corrupt("bad central directory entry") }
            let flags = u16(p + 8)
            let method = u16(p + 10)
            let csize = Int(u32(p + 20))
            let usize = Int(u32(p + 24))
            let nameLen = Int(u16(p + 28)), extraLen = Int(u16(p + 30)), commentLen = Int(u16(p + 32))
            let local = Int(u32(p + 42))
            guard p + 46 + nameLen <= bytes.count else { throw ZipError.corrupt("bad name") }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            let e = Entry(path: name, method: method, compressedSize: csize, size: usize, localHeaderOffset: local, flags: flags)
            map[name] = list.count
            list.append(e)
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = list
        byPath = map
    }

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public func entry(_ path: String) -> Entry? { byPath[path].map { entries[$0] } }

    public func contains(_ path: String) -> Bool { byPath[path] != nil }

    /// The uncompressed bytes of one entry.
    public func read(_ path: String) throws -> Data {
        guard let e = entry(path) else { throw ZipError.missing(path) }
        return try read(e)
    }

    public func read(_ e: Entry) throws -> Data {
        if e.flags & 1 != 0 { throw ZipError.unsupported("encryption") }
        // Stored entries are no bigger than the file itself; only inflating needs a cap.
        guard e.method == 0 || e.size <= Self.maxEntrySize else { throw ZipError.unsupported("an entry over 200 MB") }
        let h = e.localHeaderOffset
        guard h + 30 <= data.count else { throw ZipError.corrupt("local header out of range") }
        let start = data.startIndex
        func b(_ i: Int) -> Int { Int(data[start + i]) }
        guard b(h) == 0x50, b(h + 1) == 0x4B, b(h + 2) == 0x03, b(h + 3) == 0x04 else { throw ZipError.corrupt("bad local header") }
        let nameLen = b(h + 26) | b(h + 27) << 8
        let extraLen = b(h + 28) | b(h + 29) << 8
        let from = h + 30 + nameLen + extraLen
        guard from + e.compressedSize <= data.count else { throw ZipError.corrupt("entry out of range") }
        let raw = data.subdata(in: (start + from)..<(start + from + e.compressedSize))
        switch e.method {
        case 0:
            return raw
        case 8:
            return try Self.inflate(raw, size: e.size)
        default:
            throw ZipError.unsupported("compression method \(e.method)")
        }
    }

    /// Raw DEFLATE → bytes, with the expected size from the directory.
    static func inflate(_ raw: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            raw.withUnsafeBytes { src -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress, let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, size, s, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.corrupt("couldn't inflate an entry") }
        return out
    }
}

/// Writes simple ZIP archives (stored entries only, no ZIP64, so under 4 GB): shared presentation
/// files, and fixtures in tests.
public enum ZipWriter {
    public static func archive(_ files: [(path: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func le32(_ v: UInt32, _ d: inout Data) { for k in 0..<4 { d.append(UInt8(v >> (8 * UInt32(k)) & 0xFF)) } }
        for f in files {
            let name = Data(f.path.utf8)
            let crc = CRC32.checksum(f.data)
            let offset = out.count
            le32(0x0403_4B50, &out); le16(20, &out); le16(0, &out); le16(0, &out); le16(0, &out); le16(0, &out)
            le32(crc, &out); le32(UInt32(f.data.count), &out); le32(UInt32(f.data.count), &out)
            le16(name.count, &out); le16(0, &out); out.append(name); out.append(f.data)
            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(crc, &central); le32(UInt32(f.data.count), &central); le32(UInt32(f.data.count), &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central); le32(0, &central)
            le32(UInt32(offset), &central); central.append(name)
        }
        let cdOffset = out.count
        out.append(central)
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out); le16(files.count, &out); le16(files.count, &out)
        le32(UInt32(central.count), &out); le32(UInt32(cdOffset), &out); le16(0, &out)
        return out
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func checksum(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { t in
            d.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for b in bytes { c = t[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
            }
        }
        return c ^ 0xFFFF_FFFF
    }
}
