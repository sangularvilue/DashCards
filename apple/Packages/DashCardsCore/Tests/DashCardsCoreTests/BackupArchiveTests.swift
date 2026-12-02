import XCTest
@testable import DashCardsCore

/// Version 3 backups: the library and its files.
final class BackupArchiveTests: XCTestCase {
    var root: URL!
    var folders: BackupFolders!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-tests-\(UUID().uuidString)")
        folders = BackupFolders(scans: root.appendingPathComponent("Scans"), slides: root.appendingPathComponent("Slides"))
        try FileManager.default.createDirectory(at: folders.scans, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folders.slides, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func put(_ data: Data, _ kind: BackupFileKind, _ path: String, in f: BackupFolders? = nil) throws {
        let url = (f ?? folders).url(kind, path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func bytes(_ n: Int, seed: UInt8) -> Data {
        var d = Data(count: n)
        d.withUnsafeMutableBytes { p in for i in 0..<n { p[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed)) } }
        return d
    }

    /// A library with one test submission whose `answers` written items have pictures, and a lesson with a PDF and a PNG slide.
    private func library(answers: Int = 3, stampedAt t: SyncStamp = 5) -> (Library, [String], [String]) {
        var lib = Library.sample()
        let e = lib.enrollments[0]
        var sub = TestSubmission(testId: UUID(), classId: e.classId, enrollmentId: e.id)
        var scans = [String]()
        for _ in 0..<answers {
            let item = UUID()
            let p = "\(sub.id.uuidString)/\(item.uuidString).jpg"
            sub.responses[item] = ItemResponse(image: p)
            scans.append(p)
        }
        lib.submissions = [sub]
        let pdf = "deck-\(UUID().uuidString).pdf", slideId = UUID()
        let lesson = Lesson(courseId: lib.courses[0].id, name: "Lesson",
                            items: [.slide(LessonSlide(file: pdf, page: 0)), .slide(LessonSlide(file: pdf, page: 1)),
                                    .slide(LessonSlide(id: slideId, file: "\(slideId.uuidString).png"))])
        lib.lessons = [lesson]
        lib.stampChanges(from: Library(), at: t)
        return (lib, scans, ["\(lesson.id.uuidString)/\(pdf)", "\(lesson.id.uuidString)/\(slideId.uuidString).png"])
    }

    func testInventoryCountsOnlyReferencedFilesOnce() throws {
        let (lib, scans, slides) = library()
        for (i, p) in scans.dropLast().enumerated() { try put(bytes(1000, seed: UInt8(i)), .scan, p) } // the last one is on another device
        let part = scans[0].replacingOccurrences(of: ".jpg", with: "-part2.jpg")
        try put(bytes(500, seed: 9), .scan, part)
        try put(bytes(700, seed: 9), .scan, "\(UUID().uuidString)/\(UUID().uuidString).jpg") // nobody refers to it
        try put(bytes(4000, seed: 1), .slide, slides[0])
        try put(bytes(3000, seed: 2), .slide, slides[1])
        try put(bytes(3000, seed: 2), .slide, slides[1].replacingOccurrences(of: ".png", with: "-old.png")) // not referenced
        let inv = Backup.inventory(of: lib, in: folders)
        XCTAssertEqual(inv.scans, 2)
        XCTAssertEqual(inv.lessons, 1)
        XCTAssertEqual(inv.missing, 1)
        XCTAssertEqual(inv.items.count, 5)
        XCTAssertEqual(Set(inv.items.map(\.path)), Set(Array(scans.dropLast()) + [part] + slides))
        XCTAssertEqual(inv.fileBytes, 2000 + 500 + 4000 + 3000)
        XCTAssertGreaterThan(inv.libraryBytes, 1000)
        let s = inv.summary(includingFiles: true)
        XCTAssertTrue(s.hasPrefix("Includes 2 scanned answers and 1 presentation's slides · about "), s)
        XCTAssertTrue(inv.summary(includingFiles: false).hasPrefix("Classes, students, quizzes and results · about "))
    }

    private func roundTrip(passphrase: String?) throws {
        let (lib, scans, slides) = library()
        for (i, p) in scans.enumerated() { try put(bytes(10_000 + i, seed: UInt8(i)), .scan, p) }
        try put(bytes(2_500_000, seed: 7), .slide, slides[0]) // spans many chunks
        try put(bytes(3000, seed: 8), .slide, slides[1])
        let inv = Backup.inventory(of: lib, in: folders)
        let file = root.appendingPathComponent("b.dashcardsbackup")
        let n = try Backup.write(lib, files: inv.items + inv.items, from: folders, to: file, passphrase: passphrase,
                                 iterations: 1000, chunkSize: 64 << 10)
        XCTAssertEqual(n, 5) // each once
        XCTAssertEqual(try Backup.isEncrypted(fileAt: file), passphrase != nil)
        let raw = try Data(contentsOf: file)
        XCTAssertEqual(Backup.isEncrypted(raw), passphrase != nil)
        if passphrase != nil { XCTAssertNil(raw.range(of: Data("Lovelace".utf8))) }
        XCTAssertEqual(try Backup.open(raw, passphrase: passphrase).manifest(), lib.manifest())

        let archive = try Backup.read(at: file, passphrase: passphrase)
        XCTAssertEqual(archive.library.manifest(), lib.manifest())
        XCTAssertEqual(archive.scans, 3)
        XCTAssertEqual(archive.lessons, 1)
        XCTAssertEqual(archive.filesDescription, "3 scanned answers and 1 presentation's slides")

        // A new device: everything comes in.
        let fresh = BackupFolders(scans: root.appendingPathComponent("new/Scans"), slides: root.appendingPathComponent("new/Slides"))
        let plan = Backup.plan(current: Library(), backup: archive.library, mode: .replace)
        var last = 0.0
        let r = try archive.restore(into: fresh, plan: plan) { last = $0 }
        XCTAssertEqual(r, RestoreResult(written: 5, kept: 0, rejected: 0))
        XCTAssertEqual(last, 1)
        for p in scans { XCTAssertEqual(try Data(contentsOf: fresh.url(.scan, p)), try Data(contentsOf: folders.url(.scan, p))) }
        for p in slides { XCTAssertEqual(try Data(contentsOf: fresh.url(.slide, p)), try Data(contentsOf: folders.url(.slide, p))) }

        if let passphrase {
            XCTAssertThrowsError(try Backup.read(at: file, passphrase: passphrase + "x")) { XCTAssertEqual($0 as? BackupError, .wrongPassphrase) }
            XCTAssertThrowsError(try Backup.read(at: file, passphrase: nil)) { XCTAssertEqual($0 as? BackupError, .wrongPassphrase) }
            XCTAssertThrowsError(try Backup.write(lib, files: [], from: folders, to: file, passphrase: "short")) { XCTAssertEqual($0 as? BackupError, .tooShort) }
        }
    }

    func testRoundTripEncryptedWithFiles() throws { try roundTrip(passphrase: "correct horse") }
    func testRoundTripPlainWithFiles() throws { try roundTrip(passphrase: nil) }

    func testVersion2AndPlainLibrariesStillOpen() throws {
        let lib = Library.sample()
        let v2 = root.appendingPathComponent("v2.json")
        try Backup.seal(lib, passphrase: "correct horse", iterations: 1000).write(to: v2)
        XCTAssertTrue(try Backup.isEncrypted(fileAt: v2))
        let a = try Backup.read(at: v2, passphrase: "correct horse")
        XCTAssertEqual(a.library.students.map(\.name), lib.students.map(\.name))
        XCTAssertNil(a.filesDescription)
        XCTAssertEqual(try a.restore(into: folders, plan: Backup.plan(current: Library(), backup: a.library, mode: .replace)), RestoreResult())
        XCTAssertThrowsError(try Backup.read(at: v2, passphrase: "wrong horse")) { XCTAssertEqual($0 as? BackupError, .wrongPassphrase) }
        let plain = root.appendingPathComponent("plain.json")
        try lib.encoded().write(to: plain)
        XCTAssertFalse(try Backup.isEncrypted(fileAt: plain))
        XCTAssertEqual(try Backup.read(at: plain, passphrase: nil).library.courses.count, 2)
        let junk = root.appendingPathComponent("junk.json")
        try Data("hello\nworld".utf8).write(to: junk)
        XCTAssertThrowsError(try Backup.read(at: junk, passphrase: nil)) { XCTAssertEqual($0 as? BackupError, .notABackup) }
    }

    func testDamagedAndTruncatedFilesAreRefused() throws {
        let (lib, scans, _) = library(answers: 1)
        try put(bytes(300_000, seed: 3), .scan, scans[0])
        let file = root.appendingPathComponent("b.dashcardsbackup")
        try Backup.write(lib, files: Backup.inventory(of: lib, in: folders).items, from: folders, to: file, passphrase: "correct horse",
                         iterations: 1000, chunkSize: 64 << 10)
        var raw = try Data(contentsOf: file)
        let cut = root.appendingPathComponent("cut.dashcardsbackup")
        try raw.prefix(raw.count - 70_000).write(to: cut) // drops the last chunks, end record and all
        let a = try Backup.read(at: cut, passphrase: "correct horse")
        XCTAssertThrowsError(try a.restore(into: folders, plan: Backup.plan(current: Library(), backup: a.library, mode: .replace))) {
            XCTAssertEqual($0 as? BackupError, .damaged)
        }
        raw[raw.count - 20] ^= 1 // flip a bit in the last chunk
        try raw.write(to: cut)
        let b = try Backup.read(at: cut, passphrase: "correct horse")
        XCTAssertThrowsError(try b.restore(into: folders, plan: Backup.plan(current: Library(), backup: b.library, mode: .replace))) {
            XCTAssertEqual($0 as? BackupError, .damaged)
        }
    }

    func testBadPathsAreRejected() throws {
        for good in ["\(UUID().uuidString)/\(UUID().uuidString).jpg", "\(UUID().uuidString)/\(UUID().uuidString)-part3.jpg"] {
            XCTAssertTrue(Backup.isValidFilePath(.scan, good), good)
        }
        let u = UUID().uuidString
        for bad in ["../\(u)/\(u).jpg", "\(u)/../\(u).jpg", "/\(u)/\(u).jpg", "\(u)/\(u)-part0.jpg", "\(u)/\(u)-part01.jpg",
                    "\(u)/\(u)-partx.jpg", "\(u)/x/\(u).jpg", "\(u)/\(u).pdf", "x/\(u).jpg", ""] {
            XCTAssertFalse(Backup.isValidFilePath(.scan, bad), bad)
        }
        XCTAssertFalse(Backup.isValidFilePath(.slide, "\(u)/../deck-\(u).pdf"))
        XCTAssertFalse(Backup.isValidFilePath(.slide, "\(u)/notes.txt"))

        // A hand-made plain backup with entries that try to climb out, use the wrong folder shape or an unknown kind.
        let lib = Library.sample()
        let file = root.appendingPathComponent("evil.dashcardsbackup")
        let header = Data(#"{"chunk":65536,"encrypted":false,"format":"dashcards-backup","version":3}"#.utf8)
        FileManager.default.createFile(atPath: file.path, contents: header + Data([0x0A]))
        let out = try FileHandle(forWritingTo: file)
        try out.seekToEnd()
        let w = ChunkWriter(out: out, key: nil, noncePrefix: Data(), aad: header, size: 65536)
        try w.write(Data("DCAR".utf8))
        try w.record(1, "library.json", try lib.encoded())
        try w.record(BackupFileKind.scan.rawValue, "../../escape.jpg", Data("x".utf8))
        try w.record(BackupFileKind.slide.rawValue, "\(u)/notes.txt", Data("x".utf8))
        try w.record(7, "\(u)/\(u).jpg", Data("x".utf8))
        try w.record(255, "", Data())
        try w.finish()
        try out.close()
        let a = try Backup.read(at: file, passphrase: nil)
        let r = try a.restore(into: folders, plan: Backup.plan(current: Library(), backup: a.library, mode: .replace))
        XCTAssertEqual(r, RestoreResult(written: 0, kept: 0, rejected: 3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.jpg").path))
    }

    func testAddKeepsFilesHereUnlessTheBackupsCopyWins() throws {
        // The backup: a submission and a lesson.
        let (old, scans, slides) = library(answers: 2, stampedAt: 5)
        for p in scans { try put(Data("backup".utf8), .scan, p) }
        for p in slides { try put(Data("backup".utf8), .slide, p) }
        let file = root.appendingPathComponent("b.dashcardsbackup")
        try Backup.write(old, files: Backup.inventory(of: old, in: folders).items, from: folders, to: file, passphrase: nil)
        let archive = try Backup.read(at: file, passphrase: nil)

        // Here: the same submission graded later (newer), with only its first picture; the lesson unchanged, one file here.
        let here = BackupFolders(scans: root.appendingPathComponent("here/Scans"), slides: root.appendingPathComponent("here/Slides"))
        var current = old
        var sub = current.submissions[0]
        sub.responses[sub.responses.keys.first!]?.points = 1
        current.submissions = [sub]
        current.stampChanges(from: old, at: 9)
        try put(Data("here".utf8), .scan, scans[0], in: here)
        try put(Data("here".utf8), .slide, slides[0], in: here)

        let r = try archive.restore(into: here, plan: Backup.plan(current: current, backup: archive.library, mode: .add))
        XCTAssertEqual(r, RestoreResult(written: 2, kept: 2, rejected: 0)) // the missing scan and the missing slide
        XCTAssertEqual(try Data(contentsOf: here.url(.scan, scans[0])), Data("here".utf8))
        XCTAssertEqual(try Data(contentsOf: here.url(.scan, scans[1])), Data("backup".utf8))
        XCTAssertEqual(try Data(contentsOf: here.url(.slide, slides[0])), Data("here".utf8))

        // The other way round: the backup's submission is newer, so its pictures replace these.
        var newer = current
        var s2 = newer.submissions[0]
        s2.responses[s2.responses.keys.first!]?.points = 2
        newer.submissions = [s2]
        newer.stampChanges(from: current, at: 20)
        let plan = Backup.plan(current: current, backup: newer, mode: .add)
        XCTAssertTrue(plan.shouldWrite(.scan, scans[0], existsHere: true))
        XCTAssertFalse(plan.shouldWrite(.slide, slides[0], existsHere: true)) // the lesson is the same on both
        XCTAssertTrue(plan.shouldWrite(.slide, slides[0], existsHere: false))
        XCTAssertFalse(plan.shouldWrite(.scan, "\(UUID().uuidString)/\(UUID().uuidString).jpg", existsHere: false)) // nobody refers to it
        // Replace writes everything the backup refers to.
        XCTAssertTrue(Backup.plan(current: current, backup: old, mode: .replace).shouldWrite(.scan, scans[0], existsHere: true))
    }

    /// 300 files of 200 KB (60 MB): time and memory for a big backup.
    func testLargeBackup() throws {
        var lib = Library.sample()
        let e = lib.enrollments[0]
        var subs = [TestSubmission]()
        for i in 0..<30 {
            var sub = TestSubmission(testId: UUID(), classId: e.classId, enrollmentId: e.id)
            for j in 0..<10 {
                let item = UUID(), p = "\(sub.id.uuidString)/\(item.uuidString).jpg"
                sub.responses[item] = ItemResponse(image: p)
                try put(bytes(200_000, seed: UInt8(truncatingIfNeeded: i * 10 + j)), .scan, p)
            }
            subs.append(sub)
        }
        lib.submissions = subs
        let file = root.appendingPathComponent("big.dashcardsbackup")
        var t = Date()
        let inv = Backup.inventory(of: lib, in: folders)
        let tInventory = Date().timeIntervalSince(t)
        XCTAssertEqual(inv.items.count, 300)
        XCTAssertEqual(inv.fileBytes, 60_000_000)
        let rss0 = residentMB()
        var peak = rss0
        t = Date()
        try Backup.write(lib, files: inv.items, from: folders, to: file, passphrase: "correct horse") { _ in peak = max(peak, self.residentMB()) }
        let tWrite = Date().timeIntervalSince(t)
        let peakWrite = peak
        t = Date()
        let a = try Backup.read(at: file, passphrase: "correct horse")
        let tOpen = Date().timeIntervalSince(t)
        let fresh = BackupFolders(scans: root.appendingPathComponent("new/Scans"), slides: root.appendingPathComponent("new/Slides"))
        t = Date()
        let r = try a.restore(into: fresh, plan: Backup.plan(current: Library(), backup: a.library, mode: .replace)) { _ in peak = max(peak, self.residentMB()) }
        let tRestore = Date().timeIntervalSince(t)
        XCTAssertEqual(r.written, 300)
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        print(String(format: "LARGE BACKUP: 300 × 200 KB → file %.2f MB; inventory %.3fs, write %.2fs, open %.2fs (PBKDF2 310k), restore %.2fs; resident before %.0f MB, peak while writing %.0f MB, peak while restoring %.0f MB",
                     Double(size) / 1e6, tInventory, tWrite, tOpen, tRestore, rss0, peakWrite, peak))
        XCTAssertLessThan(peakWrite - rss0, 40, "writing should stream, not hold the backup in memory")
        XCTAssertLessThan(peak - rss0, 40, "restoring should stream too")
    }

    private func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1e6 : 0
    }
}
