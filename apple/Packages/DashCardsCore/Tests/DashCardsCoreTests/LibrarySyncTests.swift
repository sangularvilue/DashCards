import XCTest
@testable import DashCardsCore

final class LibrarySyncTests: XCTestCase {
    /// Make a change the way the app does: change, then stamp.
    private func change(_ lib: inout Library, at t: SyncStamp, _ body: (inout Library) throws -> Void) rethrows {
        let old = lib
        try body(&lib)
        lib.stampChanges(from: old, at: t)
    }

    /// One full sync between two devices, as over the link.
    private func sync(_ a: inout Library, _ b: inout Library) {
        let toB = a.changes(for: b.manifest())
        let toA = b.changes(for: a.manifest())
        b.merge(toB)
        a.merge(toA)
    }

    private func same(_ a: Library, _ b: Library, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(a.courses), Set(b.courses), file: file, line: line)
        XCTAssertEqual(Set(a.classes), Set(b.classes), file: file, line: line)
        XCTAssertEqual(Set(a.students), Set(b.students), file: file, line: line)
        XCTAssertEqual(Set(a.enrollments), Set(b.enrollments), file: file, line: line)
        XCTAssertEqual(Set(a.questionSets), Set(b.questionSets), file: file, line: line)
        XCTAssertEqual(Set(a.sessions), Set(b.sessions), file: file, line: line)
        XCTAssertEqual(Set(a.merges), Set(b.merges), file: file, line: line)
    }

    func testEmptyDeviceGetsEverything() {
        var mac = Library.sample(), phone = Library()
        sync(&mac, &phone)
        same(mac, phone)
        XCTAssertFalse(phone.courses.isEmpty)
        // Nothing left to send afterwards.
        XCTAssertTrue(mac.changes(for: phone.manifest()).isEmpty)
        XCTAssertTrue(phone.changes(for: mac.manifest()).isEmpty)
    }

    func testEditsBothWaysAndNewerWins() throws {
        var mac = Library.sample(), phone = Library()
        sync(&mac, &phone)
        let course = mac.courses[0].id
        let cls = mac.classes[0].id
        // The phone adds a student; the Mac renames the course; both rename the class, the phone later.
        try change(&phone, at: 1000) { _ = try $0.enroll(names: ["Ida Wells"], in: cls) }
        change(&mac, at: 1001) { $0.courses[0].name = "Latin III" }
        change(&mac, at: 1002) { $0.classes[0].name = "Period 3 (Mac)" }
        change(&phone, at: 1003) { $0.classes[0].name = "Period 3 (phone)" }
        sync(&mac, &phone)
        same(mac, phone)
        XCTAssertEqual(mac.course(course)?.name, "Latin III")
        XCTAssertEqual(mac.classGroup(cls)?.name, "Period 3 (phone)")
        XCTAssertTrue(mac.roster(cls).contains { $0.name == "Ida Wells" })
    }

    func testDeletesSync() {
        var mac = Library.sample(), phone = Library()
        sync(&mac, &phone)
        let set = mac.questionSets[0].id
        change(&mac, at: 2000) { $0.deleteQuestionSet(set) }
        sync(&mac, &phone)
        same(mac, phone)
        XCTAssertNil(phone.questionSets.first { $0.id == set })

        // A delete loses to a newer edit made elsewhere.
        let other = mac.questionSets[0].id
        change(&mac, at: 3000) { $0.deleteQuestionSet(other) }
        change(&phone, at: 3001) { $0.questionSets[0].name = "Kept" }
        sync(&mac, &phone)
        same(mac, phone)
        XCTAssertEqual(mac.questionSets.first { $0.id == other }?.name, "Kept")
    }

    func testMergingStudentsSyncs() throws {
        var mac = Library.sample(), phone = Library()
        sync(&mac, &phone)
        let thomases = mac.students.filter { $0.name.contains("Thomas") }
        XCTAssertEqual(thomases.count, 2)
        try change(&mac, at: 4000) { _ = try $0.mergeStudents(keep: thomases[0].id, remove: thomases[1].id) }
        sync(&mac, &phone)
        same(mac, phone)
        XCTAssertEqual(phone.students.filter { $0.name.contains("Thomas") }.count, 1)
    }

    func testOldLibrariesLoadAndStampsSurviveSaving() throws {
        var lib = Library.sample()
        lib.stampChanges(from: Library(), at: 1_700_000_000_123)
        let back = try Library.decode(lib.encoded())
        XCTAssertEqual(back.manifest(), lib.manifest())
        // A file from before syncing existed has no sync data at all.
        let json = String(decoding: try Library.sample().encoded(), as: UTF8.self)
        XCTAssertFalse(json.contains("syncMeta"))
        XCTAssertNoThrow(try Library.decode(Data(json.utf8)))
    }

    func testMessagesAndChunks() throws {
        var mac = Library.sample()
        mac.stampChanges(from: Library(), at: 5)
        let bundle = mac.changes(for: SyncManifest())
        let msgs: [SyncMessage] = [.manifest(mac.manifest(), replyWithManifest: true), .bundle(bundle)]
        var sender = SyncChunker(), receiver = SyncChunker()
        for m in msgs { sender.send(try m.encoded()) }
        var got = [SyncMessage]()
        while let chunk = sender.nextChunk(maxLength: 154) {
            XCTAssertLessThanOrEqual(chunk.count, 154)
            XCTAssertTrue(SyncChunker.isChunk(chunk))
            if let whole = receiver.receive(chunk) { got.append(try SyncMessage(whole)) }
        }
        XCTAssertEqual(got, msgs)
        // A lost chunk drops that message instead of corrupting it.
        sender.send(try msgs[1].encoded())
        var chunks = [Data]()
        while let c = sender.nextChunk(maxLength: 100) { chunks.append(c) }
        XCTAssertGreaterThan(chunks.count, 2)
        chunks.remove(at: 1)
        XCTAssertNil(chunks.compactMap { receiver.receive($0) }.first)
    }

    func testScanImageMessages() throws {
        let path = "\(UUID().uuidString)/\(UUID().uuidString).jpg"
        let jpeg = Data((0..<5000).map { UInt8($0 % 251) })
        XCTAssertEqual(try SyncMessage(SyncMessage.scanImage(path: path, data: jpeg).encoded()), .scanImage(path: path, data: jpeg))
        XCTAssertEqual(try SyncMessage(SyncMessage.scanList([path, "../etc/passwd"]).encoded()), .scanList([path]))
        XCTAssertFalse(SyncMessage.isValidScanPath("../x/y.jpg"))
        XCTAssertThrowsError(try SyncMessage(SyncMessage.scanImage(path: "../../evil", data: jpeg).encoded()))
    }
}
