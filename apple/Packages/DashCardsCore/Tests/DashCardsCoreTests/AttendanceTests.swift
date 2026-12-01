import XCTest
@testable import DashCardsCore

final class AttendanceTests: XCTestCase {
    func testRecordsMissedDaysCSVAndSync() throws {
        var lib = Library.sample()
        let cls = lib.classes[0].id
        let r = lib.roster(cls)
        var statuses = Dictionary(uniqueKeysWithValues: r.map { ($0.id, AttendanceStatus.present) })
        statuses[r[1].id] = .absent
        statuses[r[2].id] = .late
        lib.save(AttendanceRecord(classId: cls, statuses: statuses))
        XCTAssertEqual(lib.attendance(in: cls).first?.count(.present), r.count - 2)
        XCTAssertEqual(lib.missedDays(of: r[1].studentId).first?.status, .absent)
        XCTAssertTrue(lib.missedDays(of: r[0].studentId).isEmpty)
        let csv = lib.attendanceCSV(cls)
        XCTAssertTrue(csv.contains("\(r[1].name),\(r[1].card),absent"))

        // Survives saving and syncs to another device.
        XCTAssertEqual(try Library.decode(lib.encoded()).attendance.count, 1)
        lib.stampChanges(from: Library(), at: 3)
        var other = Library()
        other.merge(lib.changes(for: other.manifest()))
        XCTAssertEqual(other.attendance.first?.statuses[r[2].id], .late)
    }
}
