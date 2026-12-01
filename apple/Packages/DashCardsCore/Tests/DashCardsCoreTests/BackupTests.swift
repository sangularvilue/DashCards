import XCTest
@testable import DashCardsCore

final class BackupTests: XCTestCase {
    func testSealOpenAndWrongPassphrase() throws {
        var lib = Library.sample()
        lib.stampChanges(from: Library(), at: 5)
        let file = try Backup.seal(lib, passphrase: "correct horse", iterations: 1000)
        XCTAssertTrue(Backup.isEncrypted(file))
        XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("Lovelace"))
        let back = try Backup.open(file, passphrase: "correct horse")
        XCTAssertEqual(back.students.map(\.name), lib.students.map(\.name))
        XCTAssertEqual(back.manifest(), lib.manifest())
        XCTAssertThrowsError(try Backup.open(file, passphrase: "wrong horse")) { XCTAssertEqual($0 as? BackupError, .wrongPassphrase) }
        XCTAssertThrowsError(try Backup.seal(lib, passphrase: "short")) { XCTAssertEqual($0 as? BackupError, .tooShort) }
    }

    func testOldPlainBackupsAndJunk() throws {
        let plain = try Library.sample().encoded()
        XCTAssertFalse(Backup.isEncrypted(plain))
        XCTAssertEqual(try Backup.open(plain, passphrase: nil).courses.count, 2)
        XCTAssertThrowsError(try Backup.open(Data("hello".utf8), passphrase: nil)) { XCTAssertEqual($0 as? BackupError, .notABackup) }
    }

    func testImportMergesAndFixesCards() {
        var here = Library()
        _ = here.addCourse(name: "Here", firstClassName: "1", pastedNames: "A\nB")
        here.stampChanges(from: Library(), at: 1)
        var other = Library.sample()
        other.stampChanges(from: Library(), at: 2)
        let r = here.importBackup(other)
        XCTAssertGreaterThan(r.records, 0)
        XCTAssertEqual(here.courses.count, 3)
        for c in here.classes { XCTAssertEqual(Set(here.roster(c.id).map(\.card)).count, here.roster(c.id).count) }
    }
}
