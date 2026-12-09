// Attendance: taken by sweeping the room while students hold up their cards
// (anyone whose card reads is present), then adjusted by hand. One record per
// class per time it's taken; records sync like everything else.

import Foundation

public enum AttendanceStatus: String, Codable, CaseIterable, Sendable {
    case present, late, absent

    public var name: String {
        switch self {
        case .present: "Present"
        case .late: "Late"
        case .absent: "Absent"
        }
    }
}

public struct AttendanceRecord: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var classId: UUID
    public var date: Date
    /// Enrollment → status, for everyone on the roster when it was taken.
    public var statuses: [UUID: AttendanceStatus]

    public init(id: UUID = UUID(), classId: UUID, date: Date = Date(), statuses: [UUID: AttendanceStatus]) {
        self.id = id
        self.classId = classId
        self.date = date
        self.statuses = statuses
    }

    public func count(_ s: AttendanceStatus) -> Int { statuses.values.filter { $0 == s }.count }
}

extension Library {
    public var attendance: [AttendanceRecord] {
        get { attendanceList ?? [] }
        set { attendanceList = newValue.isEmpty ? nil : newValue }
    }

    /// A class's attendance, newest first.
    public func attendance(in classId: UUID) -> [AttendanceRecord] {
        attendance.filter { $0.classId == classId }.sorted { $0.date > $1.date }
    }

    /// Add or replace a record.
    public mutating func save(_ record: AttendanceRecord) {
        if let i = attendance.firstIndex(where: { $0.id == record.id }) { attendance[i] = record } else { attendance.append(record) }
    }

    public mutating func deleteAttendance(_ id: UUID) { attendance.removeAll { $0.id == id } }

    /// The class's attendance taken today, if any (the latest, if it was taken more than once).
    public func attendanceToday(in classId: UUID, calendar: Calendar = .current, now: Date = Date()) -> AttendanceRecord? {
        attendance(in: classId).first { calendar.isDate($0.date, inSameDayAs: now) }
    }

    /// Every day a student was marked late or absent, across their classes, newest first.
    public func missedDays(of studentId: UUID) -> [(record: AttendanceRecord, status: AttendanceStatus)] {
        let mine = Set(enrollments.filter { $0.studentId == studentId }.map(\.id))
        return attendance.compactMap { r in
            guard let s = r.statuses.first(where: { mine.contains($0.key) })?.value, s != .present else { return nil }
            return (r, s)
        }
        .sorted { $0.record.date > $1.record.date }
    }

    /// CSV of a class's attendance: one row per student, one column per day.
    public func attendanceCSV(_ classId: UUID) -> String {
        let records = attendance(in: classId).reversed()
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        var ids = [UUID]()
        for r in records { for id in r.statuses.keys where !ids.contains(id) { ids.append(id) } }
        let rows = ids.compactMap { enrollment($0) }.sorted { $0.card < $1.card }
        func cell(_ v: String) -> String { v.contains(where: { $0 == "," || $0 == "\"" }) ? "\"\(v.replacingOccurrences(of: "\"", with: "\"\""))\"" : v }
        var lines = [(["student", "card"] + records.map { fmt.string(from: $0.date) }).map(cell).joined(separator: ",")]
        for e in rows {
            lines.append(([e.name, String(e.card)] + records.map { $0.statuses[e.id]?.rawValue ?? "" }).map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
