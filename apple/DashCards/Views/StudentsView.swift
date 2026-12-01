import SwiftUI
import DashCardsCore

/// Every student across all classes. Pick two to merge them into one person.
struct StudentsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var mergePair: [Student] = []

    var body: some View {
        let lib = store.library
        let students = lib.students
            .filter { search.isEmpty || ([$0.name] + lib.enrollments(of: $0.id).map(\.name)).contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        NavigationStack {
            List {
                Section {
                    ForEach(students) { s in
                        Button {
                            if selection.contains(s.id) { selection.remove(s.id) } else { selection.insert(s.id) }
                        } label: {
                            HStack {
                                Image(systemName: selection.contains(s.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selection.contains(s.id) ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name)
                                    let rows = lib.enrollments(of: s.id).compactMap { e in lib.classGroup(e.classId).map { "\(lib.displayName($0)) · #\(e.card)" + (e.name != s.name ? " as \(e.name)" : "") } }
                                    Text(rows.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Select two entries that are the same person (for example Will Thomas in Latin II and William C. Thomas in Greek I) to merge them. Each class keeps its own name and card.")
                }
                if !lib.merges.isEmpty {
                    Section("Recent merges") {
                        ForEach(lib.merges.suffix(5).reversed()) { m in
                            HStack {
                                Text("\(m.removed.name) → \(lib.student(m.kept)?.name ?? "?")")
                                Spacer()
                                Button("Undo") { store.update { $0.undoMerge(m.id) } }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search students")
            .overlay { if lib.students.isEmpty { ContentUnavailableView("No students yet", systemImage: "person.2", description: Text("Add students to a class under Courses.")) } }
            .navigationTitle("Students")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Merge") {
                        mergePair = lib.students.filter { selection.contains($0.id) }
                    }
                    .disabled(selection.count != 2)
                }
            }
            .confirmationDialog("Which name should they go by?", isPresented: Binding(get: { mergePair.count == 2 }, set: { if !$0 { mergePair = [] } }), titleVisibility: .visible) {
                ForEach(mergePair) { keep in
                    Button("Keep “\(keep.name)”") {
                        let remove = mergePair.first { $0.id != keep.id }!
                        store.update { try $0.mergeStudents(keep: keep.id, remove: remove.id) }
                        selection = []
                        mergePair = []
                    }
                }
            } message: {
                Text("Their classes and history come together as one student. You can undo this.")
            }
        }
    }
}
