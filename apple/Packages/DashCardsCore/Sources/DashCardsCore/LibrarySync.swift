// Syncing the library between the teacher's devices with no server.
//
// Every record (course, class, student, enrollment, question set, session,
// merge) has a UUID. The library remembers when each record last changed on
// any device, and when deleted records were deleted. Two devices swap
// manifests (id → time), each sends the records the other is missing or has
// older, and each keeps the newer version of every record. Deleting wins
// over an older edit and loses to a newer one.
//
// Times are whole milliseconds so they survive JSON unchanged.

import Foundation

public typealias SyncStamp = Int64

struct SyncMeta: Codable, Sendable, Equatable {
    var stamps: [UUID: SyncStamp] = [:]
    var deleted: [UUID: SyncStamp] = [:]
}

/// What a device has: the time of every live record and every deletion.
public struct SyncManifest: Codable, Sendable, Equatable {
    public var live: [UUID: SyncStamp] = [:]
    public var deleted: [UUID: SyncStamp] = [:]
    public init() {}
}

/// Records one device sends another.
public struct SyncBundle: Codable, Sendable, Equatable {
    public var courses: [Course] = []
    public var classes: [ClassGroup] = []
    public var students: [Student] = []
    public var enrollments: [Enrollment] = []
    public var questionSets: [QuestionSet] = []
    public var sessions: [Session] = []
    public var merges: [MergeRecord] = []
    public var houses: [Team]?
    public var attendance: [AttendanceRecord]?
    public var tests: [PaperTest]?
    public var submissions: [TestSubmission]?
    public var lessons: [Lesson]?
    public var plans: [CoursePlan]?
    /// The teacher's defaults (at most one record).
    public var settings: [TeachingSettings]?
    public var stamps: [UUID: SyncStamp] = [:]
    public var deleted: [UUID: SyncStamp] = [:]

    public init() {}

    public var isEmpty: Bool { stamps.isEmpty && deleted.isEmpty }
    /// Records added or changed plus deletions.
    public var count: Int { stamps.count + deleted.count }
}

public enum SyncClock {
    public static func now() -> SyncStamp { SyncStamp((Date().timeIntervalSince1970 * 1000).rounded()) }
}

extension Library {
    var sync: SyncMeta {
        get { syncMeta ?? SyncMeta() }
        set { syncMeta = newValue }
    }

    /// Unstamped records (from before syncing, or never changed) count as oldest.
    func stamp(of id: UUID) -> SyncStamp? {
        if let s = sync.stamps[id] { return s }
        if let d = sync.deleted[id] { return d }
        return allIds.contains(id) ? 0 : nil
    }

    private var allIds: Set<UUID> {
        var ids = Set<UUID>()
        courses.forEach { ids.insert($0.id) }
        classes.forEach { ids.insert($0.id) }
        students.forEach { ids.insert($0.id) }
        enrollments.forEach { ids.insert($0.id) }
        questionSets.forEach { ids.insert($0.id) }
        sessions.forEach { ids.insert($0.id) }
        merges.forEach { ids.insert($0.id) }
        houses.forEach { ids.insert($0.id) }
        attendance.forEach { ids.insert($0.id) }
        tests.forEach { ids.insert($0.id) }
        submissions.forEach { ids.insert($0.id) }
        lessons.forEach { ids.insert($0.id) }
        plans.forEach { ids.insert($0.id) }
        settingsList.forEach { ids.insert($0.id) }
        return ids
    }

    /// After a local change: stamp new and changed records, and remember removed ones as deleted.
    public mutating func stampChanges(from old: Library, at now: SyncStamp = SyncClock.now()) {
        var meta = sync
        func diff<T: Identifiable & Equatable>(_ before: [T], _ after: [T]) where T.ID == UUID {
            var was = [UUID: T](minimumCapacity: before.count)
            for r in before { was[r.id] = r }
            for r in after {
                if was.removeValue(forKey: r.id) != r {
                    meta.stamps[r.id] = now
                    meta.deleted[r.id] = nil
                }
            }
            for id in was.keys {
                meta.stamps[id] = nil
                meta.deleted[id] = now
            }
        }
        diff(old.courses, courses)
        diff(old.classes, classes)
        diff(old.students, students)
        diff(old.enrollments, enrollments)
        diff(old.questionSets, questionSets)
        diff(old.sessions, sessions)
        diff(old.merges, merges)
        diff(old.houses, houses)
        diff(old.attendance, attendance)
        diff(old.tests, tests)
        diff(old.submissions, submissions)
        diff(old.lessons, lessons)
        diff(old.plans, plans)
        diff(old.settingsList, settingsList)
        sync = meta
    }

    public func manifest() -> SyncManifest {
        var m = SyncManifest()
        for id in allIds { m.live[id] = sync.stamps[id] ?? 0 }
        m.deleted = sync.deleted
        return m
    }

    /// The records and deletions the peer with this manifest is missing or has older.
    public func changes(for peer: SyncManifest) -> SyncBundle {
        var b = SyncBundle()
        func newer(_ id: UUID) -> Bool {
            guard let mine = stamp(of: id) else { return false }
            guard let theirs = peer.live[id] ?? peer.deleted[id] else { return true }
            return mine > theirs
        }
        func pick<T: Identifiable>(_ records: [T]) -> [T] where T.ID == UUID {
            let out = records.filter { newer($0.id) }
            for r in out { b.stamps[r.id] = sync.stamps[r.id] ?? 0 }
            return out
        }
        b.courses = pick(courses)
        b.classes = pick(classes)
        b.students = pick(students)
        b.enrollments = pick(enrollments)
        b.questionSets = pick(questionSets)
        b.sessions = pick(sessions)
        b.merges = pick(merges)
        let h = pick(houses)
        b.houses = h.isEmpty ? nil : h
        let at = pick(attendance)
        b.attendance = at.isEmpty ? nil : at
        let ts = pick(tests)
        b.tests = ts.isEmpty ? nil : ts
        let sb = pick(submissions)
        b.submissions = sb.isEmpty ? nil : sb
        let ls = pick(lessons)
        b.lessons = ls.isEmpty ? nil : ls
        let pl = pick(plans)
        b.plans = pl.isEmpty ? nil : pl
        let st = pick(settingsList)
        b.settings = st.isEmpty ? nil : st
        // Only tell the peer about deletions of records it still has.
        for (id, t) in sync.deleted {
            if let theirs = peer.live[id], t > theirs { b.deleted[id] = t }
        }
        return b
    }

    /// Take the newer version of every record in the bundle. Returns how many records changed here.
    @discardableResult
    public mutating func merge(_ b: SyncBundle) -> Int {
        var meta = sync
        var ids = allIds
        var changed = 0
        func upsert<T: Identifiable>(_ incoming: [T], into list: inout [T]) where T.ID == UUID {
            for r in incoming {
                let t = b.stamps[r.id] ?? 0
                let mine = meta.stamps[r.id] ?? meta.deleted[r.id] ?? (ids.contains(r.id) ? 0 : nil)
                if let mine, mine >= t { continue }
                if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r } else { list.append(r) }
                ids.insert(r.id)
                meta.stamps[r.id] = t
                meta.deleted[r.id] = nil
                changed += 1
            }
        }
        upsert(b.courses, into: &courses)
        upsert(b.classes, into: &classes)
        upsert(b.students, into: &students)
        upsert(b.enrollments, into: &enrollments)
        upsert(b.questionSets, into: &questionSets)
        upsert(b.sessions, into: &sessions)
        upsert(b.merges, into: &merges)
        var hs = houses
        upsert(b.houses ?? [], into: &hs)
        houses = hs
        var att = attendance
        upsert(b.attendance ?? [], into: &att)
        attendance = att
        var ts = tests
        upsert(b.tests ?? [], into: &ts)
        tests = ts
        var sb = submissions
        upsert(b.submissions ?? [], into: &sb)
        submissions = sb
        var ls = lessons
        upsert(b.lessons ?? [], into: &ls)
        lessons = ls
        var pl = plans
        upsert(b.plans ?? [], into: &pl)
        plans = pl
        var st = settingsList
        upsert(b.settings ?? [], into: &st)
        settingsList = st
        for (id, t) in b.deleted {
            if ids.contains(id) {
                // Deleting wins only over an older version.
                guard (meta.stamps[id] ?? 0) < t else { continue }
                courses.removeAll { $0.id == id }
                classes.removeAll { $0.id == id }
                students.removeAll { $0.id == id }
                enrollments.removeAll { $0.id == id }
                questionSets.removeAll { $0.id == id }
                sessions.removeAll { $0.id == id }
                merges.removeAll { $0.id == id }
                houses.removeAll { $0.id == id }
                attendance.removeAll { $0.id == id }
                tests.removeAll { $0.id == id }
                submissions.removeAll { $0.id == id }
                lessons.removeAll { $0.id == id }
                plans.removeAll { $0.id == id }
                if settingsRecord?.id == id { settingsRecord = nil }
                ids.remove(id)
                meta.stamps[id] = nil
                meta.deleted[id] = t
                changed += 1
            } else {
                meta.deleted[id] = max(meta.deleted[id] ?? t, t)
            }
        }
        sync = meta
        return changed
    }
}

extension Library {
    /// Every scanned answer image the library refers to.
    public var scanImagePaths: Set<String> {
        Set(submissions.flatMap { $0.responses.values.compactMap(\.image) }.filter(SyncMessage.isValidScanPath))
    }
}

// MARK: Sending over the link

/// The kinds of thing devices swap while syncing.
public enum SyncMessage: Equatable, Sendable {
    /// "Here's what I have; send me what I'm missing." With `replyWithManifest`, also "and tell me what you have".
    case manifest(SyncManifest, replyWithManifest: Bool)
    case bundle(SyncBundle)
    /// "These are the scanned answer images I have" (paths relative to the scan folder).
    case scanList([String])
    /// One scanned answer image, sent because the other device didn't have it.
    case scanImage(path: String, data: Data)
    /// A lesson's slide pictures (a PDF or an image), sent when the teacher asks: they can be big.
    case slideFile(path: String, data: Data)
    /// "These are the question pictures I have" (media names). Only sent when the library has pictures.
    case mediaList([String])
    /// One question picture, sent because the other device didn't have it. Checked against its name on arrival.
    case mediaFile(name: String, data: Data)

    /// Scan image paths look like "<submission UUID>/<item UUID>.jpg"; anything else is refused.
    public static func isValidScanPath(_ p: String) -> Bool {
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil, parts[1].hasSuffix(".jpg") else { return false }
        return UUID(uuidString: String(parts[1].dropLast(4))) != nil
    }

    /// Slide picture paths look like "<lesson UUID>/deck-<UUID>.pdf" or "<lesson UUID>/<slide UUID>.png" (or .jpg).
    public static func isValidSlidePath(_ p: String) -> Bool {
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil else { return false }
        let name = String(parts[1])
        if name.hasPrefix("deck-"), name.hasSuffix(".pdf") { return UUID(uuidString: String(name.dropFirst(5).dropLast(4))) != nil }
        for ext in [".png", ".jpg"] where name.hasSuffix(ext) { return UUID(uuidString: String(name.dropLast(4))) != nil }
        return false
    }

    public func encoded() throws -> Data {
        if case let .scanImage(path, data) = self {
            // Images are already compressed: [5][path length, 2 bytes][path][JPEG].
            let p = Data(path.utf8)
            return Data([5, UInt8(p.count >> 8), UInt8(p.count & 0xFF)]) + p + data
        }
        if case let .slideFile(path, data) = self {
            // Same shape: [6][path length, 2 bytes][path][file].
            let p = Data(path.utf8)
            return Data([6, UInt8(p.count >> 8), UInt8(p.count & 0xFF)]) + p + data
        }
        if case let .mediaFile(name, data) = self {
            // Same shape: [8][name length, 2 bytes][name][file].
            let p = Data(name.utf8)
            return Data([8, UInt8(p.count >> 8), UInt8(p.count & 0xFF)]) + p + data
        }
        // Exact dates (not ISO 8601 seconds), so a record arrives identical to how it left.
        let enc = JSONEncoder()
        let kind: UInt8
        let json: Data
        switch self {
        case let .manifest(m, reply):
            kind = reply ? 2 : 1
            json = try enc.encode(m)
        case let .bundle(b):
            kind = 3
            json = try enc.encode(b)
        case let .scanList(paths):
            kind = 4
            json = try enc.encode(paths)
        case let .mediaList(names):
            kind = 7
            json = try enc.encode(names)
        case .scanImage, .slideFile, .mediaFile:
            fatalError("handled above")
        }
        return Data([kind]) + (try (json as NSData).compressed(using: .zlib) as Data)
    }

    public init(_ data: Data) throws {
        guard let kind = data.first else { throw CocoaError(.coderReadCorrupt) }
        if kind == 5 || kind == 6 || kind == 8 {
            let b = [UInt8](data.prefix(3))
            guard b.count == 3 else { throw CocoaError(.coderReadCorrupt) }
            let n = Int(b[1]) << 8 | Int(b[2])
            guard data.count >= 3 + n else { throw CocoaError(.coderReadCorrupt) }
            let start = data.startIndex
            let path = String(decoding: data[(start + 3)..<(start + 3 + n)], as: UTF8.self)
            let file = Data(data[(start + 3 + n)...])
            if kind == 8 {
                guard MediaName.matches(file, name: path) else { throw CocoaError(.coderReadCorrupt) }
                self = .mediaFile(name: path, data: file)
                return
            }
            if kind == 6 {
                guard Self.isValidSlidePath(path) else { throw CocoaError(.coderReadCorrupt) }
                self = .slideFile(path: path, data: file)
                return
            }
            guard Self.isValidScanPath(path) else { throw CocoaError(.coderReadCorrupt) }
            self = .scanImage(path: path, data: file)
            return
        }
        let json = try (data.dropFirst() as NSData).decompressed(using: .zlib) as Data
        let dec = JSONDecoder()
        switch kind {
        case 1, 2: self = .manifest(try dec.decode(SyncManifest.self, from: json), replyWithManifest: kind == 2)
        case 3: self = .bundle(try dec.decode(SyncBundle.self, from: json))
        case 4: self = .scanList(try dec.decode([String].self, from: json).filter(Self.isValidScanPath))
        case 7: self = .mediaList(try dec.decode([String].self, from: json).filter(MediaName.isValid))
        default: throw CocoaError(.coderReadCorrupt)
        }
    }
}

/// Splits sync messages into link-sized chunks and puts them back together.
/// Chunk: [3][message id][index: UInt32][total: UInt32][bytes]. The link delivers chunks in order.
public struct SyncChunker: Sendable {
    public static let headerSize = 10
    private var outgoing: [(id: UInt8, data: Data, next: Int, total: Int, size: Int)] = []
    private var nextId: UInt8 = 0
    private var incoming: (id: UInt8, total: Int, data: Data, next: Int)?

    public init() {}

    public var hasOutgoing: Bool { !outgoing.isEmpty }

    public mutating func send(_ message: Data) {
        nextId &+= 1
        outgoing.append((nextId, message, 0, 0, 0))
    }

    /// The next chunk, no longer than `maxLength` bytes, or nil when nothing is waiting.
    public mutating func nextChunk(maxLength: Int) -> Data? {
        guard var m = outgoing.first else { return nil }
        if m.next == 0 {
            // Fix the chunk size for this message when it starts.
            m.size = max(1, maxLength - Self.headerSize)
            m.total = max(1, (m.data.count + m.size - 1) / m.size)
        }
        let start = m.data.startIndex + m.next * m.size
        let piece = m.data[start..<min(m.data.endIndex, start + m.size)]
        var d = Data([3, m.id])
        withUnsafeBytes(of: UInt32(m.next).bigEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(m.total).bigEndian) { d.append(contentsOf: $0) }
        d.append(piece)
        m.next += 1
        if m.next >= m.total { outgoing.removeFirst() } else { outgoing[0] = m }
        return d
    }

    public static func isChunk(_ data: Data) -> Bool { data.first == 3 && data.count >= headerSize }

    /// Feed one chunk; returns a whole message when its last chunk arrives.
    public mutating func receive(_ chunk: Data) -> Data? {
        let b = [UInt8](chunk)
        guard b.count >= Self.headerSize, b[0] == 3 else { return nil }
        let id = b[1]
        let index = Int(b[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        let total = Int(b[6...9].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        if index == 0 { incoming = (id, total, Data(), 0) }
        guard var m = incoming, m.id == id, m.next == index, m.total == total else {
            incoming = nil // something was lost: drop this message
            return nil
        }
        m.data.append(contentsOf: b[Self.headerSize...])
        m.next += 1
        if m.next == m.total {
            incoming = nil
            return m.data
        }
        incoming = m
        return nil
    }
}
