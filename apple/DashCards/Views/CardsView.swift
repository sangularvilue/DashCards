import SwiftUI
import DashCardsCore
import UniformTypeIdentifiers

struct CardsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var classId: UUID?
    @State private var count = 30
    @State private var size = CardPDF.Size.standard
    @State private var importing = false
    @State private var confirmRestore: Library?
    @State private var savingBackup = false
    @State private var lockedFile: Data?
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
                    if let url = pdfURL(cls) {
                        ShareLink(item: url) { Label("Print or share the cards (PDF)", systemImage: "printer") }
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
                    Button { savingBackup = true } label: { Label("Save an encrypted backup…", systemImage: "lock.doc") }
                    Button { importing = true } label: { Label("Restore or import a backup…", systemImage: "arrow.counterclockwise") }
                } header: { Text("Backup") } footer: {
                    Text("Your classes, quizzes and results live on your own devices. A backup is locked with a passphrase you choose, so it's safe to keep in iCloud Drive, Google Drive or email. Without the passphrase nobody, including you, can open it.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Cards & backup")
            .alert("One card per student", isPresented: Binding(get: { unifyResult != nil }, set: { if !$0 { unifyResult = nil } })) {
                Button("OK") { unifyResult = nil }
            } message: { Text(unifyResult ?? "") }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { store.lastError = "Couldn't read that file."; return }
                if Backup.isEncrypted(data) {
                    lockedFile = data
                } else {
                    do { confirmRestore = try Backup.open(data, passphrase: nil) } catch { store.lastError = error.localizedDescription }
                }
            }
            .confirmationDialog("Bring in this backup?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }), titleVisibility: .visible) {
                Button("Add it to what's here") {
                    if let lib = confirmRestore, let r = store.update({ $0.importBackup(lib) }) {
                        store.notice = "Imported \(r.records) change\(r.records == 1 ? "" : "s"). Where both had the same item, the newer one was kept."
                            + (r.cardChanges.isEmpty ? "" : " " + LibraryStore.describe(r.cardChanges, why: "Some cards clashed, so"))
                    }
                    confirmRestore = nil
                }
                Button("Replace everything on this device", role: .destructive) { if let lib = confirmRestore { store.replace(with: lib) }; confirmRestore = nil }
            } message: {
                Text("Adding keeps everything here and brings in what's new from the backup. Replacing makes this device match the backup exactly.")
            }
            .sheet(isPresented: $savingBackup) { SaveBackupSheet() }
            .sheet(item: Binding(get: { lockedFile.map(LockedFile.init) }, set: { if $0 == nil { lockedFile = nil } })) { file in
                UnlockBackupSheet(data: file.data) { lib in
                    lockedFile = nil
                    confirmRestore = lib
                }
            }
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

private struct LockedFile: Identifiable {
    let data: Data
    var id: Int { data.hashValue }
}

/// Choose a passphrase, then save or share the sealed backup.
struct SaveBackupSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pass = ""
    @State private var again = ""
    @State private var file: URL?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let file {
                    Section {
                        Label("Backup ready", systemImage: "checkmark.circle").foregroundStyle(Theme.right)
                        ShareLink(item: file) { Label("Save or share it", systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text("Keep the passphrase somewhere safe, like a password manager. It can't be recovered.")
                    }
                } else {
                    Section {
                        SecureField("Passphrase (at least 8 characters)", text: $pass)
                        SecureField("Type it again", text: $again)
                        if !again.isEmpty && pass != again { Text("The two don't match.").foregroundStyle(Theme.wrong) }
                        if let error { Text(error).foregroundStyle(Theme.wrong) }
                    } footer: {
                        Text("You'll need this passphrase to open the backup. Nobody can open it without it, and it can't be reset.")
                    }
                    Section {
                        Button(working ? "Locking…" : "Make the backup") { make() }
                            .disabled(pass.count < 8 || pass != again || working)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Encrypted backup")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 300)
        #endif
    }

    private func make() {
        working = true
        let lib = store.library, pass = self.pass
        Task.detached {
            do {
                let data = try Backup.seal(lib, passphrase: pass)
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DashCards backup \(Date().formatted(.iso8601.year().month().day())).json")
                try data.write(to: url, options: .atomic)
                await MainActor.run { file = url; working = false }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; working = false }
            }
        }
    }
}

/// Ask for the passphrase of an encrypted backup.
struct UnlockBackupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let data: Data
    let onOpen: (Library) -> Void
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
        let data = self.data, pass = self.pass
        Task.detached {
            do {
                let lib = try Backup.open(data, passphrase: pass)
                await MainActor.run { working = false; onOpen(lib) }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; working = false }
            }
        }
    }
}
