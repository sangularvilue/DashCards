import UniformTypeIdentifiers
import SwiftUI
import DashCardsCore

/// A class's attendance: each day taken, its counts, and a CSV of all of it.
struct AttendanceHistoryView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let classId: UUID

    var body: some View {
        let lib = store.library
        let records = lib.attendance(in: classId)
        NavigationStack {
            List {
                ForEach(records) { r in
                    NavigationLink {
                        AttendanceDayView(recordId: r.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.date.formatted(date: .complete, time: .shortened)).fontWeight(.medium)
                            Text("\(r.count(.present)) present · \(r.count(.late)) late · \(r.count(.absent)) absent")
                                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        }
                    }
                }
                .onDelete { idx in store.update { l in idx.forEach { l.deleteAttendance(records[$0].id) } } }
            }
            .overlay {
                if records.isEmpty {
                    ContentUnavailableView("No attendance yet", systemImage: "person.crop.circle.badge.checkmark",
                                           description: Text("Use Take attendance on the class page: sweep the room while everyone holds up their card."))
                }
            }
            .navigationTitle("Attendance")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if !records.isEmpty, let url = csvFile(lib) {
                    ToolbarItem(placement: .primaryAction) {
                        ExportButton("Export CSV", systemImage: "tablecells", type: .commaSeparatedText,
                                     fileName: url.deletingPathExtension().lastPathComponent) { url }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 480)
        #endif
    }

    private func csvFile(_ lib: Library) -> URL? {
        let name = lib.classGroup(classId).map(lib.displayName) ?? "Class"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name) attendance.csv")
        return (try? lib.attendanceCSV(classId).write(to: url, atomically: true, encoding: .utf8)) == nil ? nil : url
    }
}

/// One day's attendance, editable.
struct AttendanceDayView: View {
    @Environment(LibraryStore.self) private var store
    let recordId: UUID

    var body: some View {
        let lib = store.library
        if let r = lib.attendance.first(where: { $0.id == recordId }) {
            let rows = r.statuses.keys.compactMap { lib.enrollment($0) }.sorted { $0.card < $1.card }
            Form {
                ForEach(rows) { e in
                    HStack {
                        CardChip(number: e.card)
                        Text(e.name)
                        Spacer()
                        Picker(e.name, selection: Binding(get: { r.statuses[e.id] ?? .absent }, set: { s in
                            var rec = r
                            rec.statuses[e.id] = s
                            store.update { $0.save(rec) }
                        })) {
                            ForEach(AttendanceStatus.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(r.date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}
