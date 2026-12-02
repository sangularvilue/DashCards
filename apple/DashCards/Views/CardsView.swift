import SwiftUI
import DashCardsCore
import UniformTypeIdentifiers

struct CardsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var classId: UUID?
    @State private var count = 30
    /// Settings ▸ Camera & reading: the card size used for printing (remembered on this device).
    @AppStorage(AppSettings.Key.cardSize) private var size = CardPDF.Size.standard
    @State private var importing = false
    @State private var savingBackup = false
    @State private var unifyResult: String?

    var body: some View {
        let lib = store.library
        let cls = classId.flatMap(lib.classGroup)
        NavigationStack {
            Form {
                Section {
                    Picker("Cards for", selection: $classId) {
                        Text("A numbered set, no names").tag(UUID?.none)
                        ForEach(lib.classes) { c in Text("\(lib.displayName(c)) (with names)").tag(UUID?.some(c.id)) }
                    }
                    if cls == nil { Stepper("How many: \(count)", value: $count, in: 1...CodeFamily.standard.cardCount) }
                    Picker("Size", selection: $size) { ForEach(CardPDF.Size.allCases) { Text($0.label).tag($0) } }
                    if cls.map({ !store.library.roster($0.id).isEmpty }) ?? true {
                        ExportButton("Cards (PDF)", systemImage: "printer", type: .pdf,
                                     fileName: cls.map { "DashCards - \(store.library.displayName($0))" } ?? "DashCards 1-\(count)",
                                     printable: true, actualSize: true) {
                            guard let url = pdfURL(cls) else { throw CocoaError(.fileWriteUnknown) }
                            return url
                        }
                    }
                } footer: {
                    Text("Print at 100% on matte card stock. Don't laminate: glare is the main reason a card isn't read. Students turn the card so their answer's letter is on top, then hold it up facing the front. Holding it by a corner keeps fingers off the pattern.")
                }
                let split = lib.students.filter { !lib.hasOneCard($0.id) }
                Section {
                    if split.isEmpty {
                        Label("Every student has one card for all their classes.", systemImage: "checkmark.circle").foregroundStyle(Theme.right)
                    } else {
                        Text("\(split.count) student\(split.count == 1 ? " has" : "s have") a different card in different classes.")
                        Button("Give every student one card") {
                            let r = store.update { $0.unifyCards() }
                            if let r {
                                var msg = r.changes.isEmpty ? "No cards needed to change." : LibraryStore.describe(r.changes, why: "Done:")
                                if !r.couldNot.isEmpty { msg += " Couldn't give one card to \(r.couldNot.joined(separator: ", ")): their classes together use every card." }
                                unifyResult = msg
                            }
                        }
                    }
                } header: { Text("One card per student") } footer: {
                    Text("Each student keeps the same card in every class, and no two students in a class share one. Changing as few cards as possible; reprint the ones listed.")
                }
                Section("Preview") {
                    HStack(spacing: 16) {
                        ForEach([1, 2], id: \.self) { n in CardThumbnail(number: n, size: size).frame(width: 150, height: 150) }
                    }
                }
                Section {
                    Button { savingBackup = true } label: { Label("Save a backup…", systemImage: "lock.doc") }
                    Button { importing = true } label: { Label("Restore or import a backup…", systemImage: "arrow.counterclockwise") }
                } header: { Text("Backup") } footer: {
                    Text("Your classes, quizzes, results, scanned answers and slides live on your own devices. A backup holds all of them. Lock it with a passphrase and it's safe to keep in iCloud Drive, Google Drive or email: without the passphrase nobody, including you, can open it. Also in the DashCards menu.")
                }
            }
            .formStyle(.grouped)
            .onPhone { $0.phoneFormStyle() }
            .navigationTitle("Cards & backup")
            .alert("One card per student", isPresented: Binding(get: { unifyResult != nil }, set: { if !$0 { unifyResult = nil } })) {
                Button("OK") { unifyResult = nil }
            } message: { Text(unifyResult ?? "") }
            .backupFlows(saving: $savingBackup, restoring: $importing)
        }
    }

    private func pdfURL(_ cls: ClassGroup?) -> URL? {
        let lib = store.library
        if let cls {
            let roster = lib.roster(cls.id)
            return roster.isEmpty ? nil : try? CardPDF.make(for: roster, size: size, title: lib.displayName(cls))
        }
        return try? CardPDF.make(cards: (1...count).map { CardPDF.Card(number: $0, label: "\($0)") }, size: size, fileName: "DashCards 1-\(count)")
    }
}

/// On-screen picture of a card, drawn exactly as printed.
struct CardThumbnail: View {
    let number: Int
    var size: CardPDF.Size = .standard

    var body: some View {
        Canvas { ctx, s in
            ctx.withCGContext { cg in
                CardPDF.draw(.init(number: number, label: "\(number)"), in: CGRect(origin: .zero, size: s),
                             marginCells: CardArt.marginCells(cardCm: Double(size.inches * 2.54)), ctx: cg)
            }
        }
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }
}

struct LockedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Ask for the passphrase of an encrypted backup.
struct UnlockBackupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let file: URL
    let onOpen: (BackupArchive) -> Void
    @State private var pass = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Passphrase", text: $pass).onSubmit(open)
                    if let error { Text(error).foregroundStyle(Theme.wrong) }
                } footer: { Text("The passphrase that was chosen when this backup was made.") }
                Section { Button(working ? "Opening…" : "Open the backup", action: open).disabled(pass.isEmpty || working) }
            }
            .formStyle(.grouped)
            .navigationTitle("Locked backup")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 240)
        #endif
    }

    private func open() {
        working = true
        let file = self.file, pass = self.pass
        Task.detached {
            do {
                let archive = try Backup.read(at: file, passphrase: pass)
                await MainActor.run { working = false; onOpen(archive) }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; working = false }
            }
        }
    }
}
