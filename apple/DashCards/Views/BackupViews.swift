import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

/// Save Backup… and Restore Backup… from the DashCards menu, shown on the main window.
@MainActor @Observable
final class BackupMenu {
    static let shared = BackupMenu()
    var saving = false
    var restoring = false
}

extension View {
    /// Saving a backup, and restoring one (choose the file, unlock it if it's locked, then add or replace).
    func backupFlows(saving: Binding<Bool>, restoring: Binding<Bool>) -> some View {
        modifier(BackupFlows(saving: saving, restoring: restoring))
    }
}

private struct BackupFlows: ViewModifier {
    @Binding var saving: Bool
    @Binding var restoring: Bool
    @Environment(LibraryStore.self) private var store
    @State private var confirmRestore: Library?
    @State private var lockedFile: Data?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $restoring, allowedContentTypes: [.json]) { result in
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
            .sheet(isPresented: $saving) { SaveBackupSheet() }
            .sheet(item: Binding(get: { lockedFile.map(LockedFile.init) }, set: { if $0 == nil { lockedFile = nil } })) { file in
                UnlockBackupSheet(data: file.data) { lib in
                    lockedFile = nil
                    confirmRestore = lib
                }
            }
    }
}

/// Save a backup: locked with a passphrase (the default) or as a plain file.
struct SaveBackupSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var locked = true
    @State private var pass = ""
    @State private var again = ""
    @State private var file: BackupFile?
    @State private var exporting = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let file {
                    Section {
                        Label("Backup ready", systemImage: "checkmark.circle").foregroundStyle(Theme.right)
                        Button { exporting = true } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                        ShareLink(item: file.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                    } footer: {
                        if locked { Text("Keep the passphrase somewhere safe, like a password manager. It can't be recovered.") }
                    }
                } else {
                    Section {
                        Toggle("Lock it with a passphrase", isOn: $locked)
                        if locked {
                            SecureField("Passphrase (at least 8 characters)", text: $pass)
                            SecureField("Type it again", text: $again)
                            if !again.isEmpty && pass != again { Text("The two don't match.").foregroundStyle(Theme.wrong) }
                        }
                        if let error { Text(error).foregroundStyle(Theme.wrong) }
                    } footer: {
                        Text(locked ? "You'll need this passphrase to open the backup. Nobody can open it without it, and it can't be reset."
                                    : "Anyone with the file can read your classes, students and results. Keep it somewhere private.")
                    }
                    Section {
                        Button(working ? "Saving…" : "Make the backup") { make() }
                            .disabled(locked && (pass.count < 8 || pass != again) || working)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Backup")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: file, contentType: .json, defaultFilename: file?.url.lastPathComponent ?? "DashCards backup") { result in
                if case .success = result { dismiss() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 300)
        #endif
    }

    private func make() {
        working = true
        let lib = store.library, pass = locked ? self.pass : nil
        Task.detached {
            do {
                let data = try pass.map { try Backup.seal(lib, passphrase: $0) } ?? lib.encoded()
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DashCards backup \(Date().formatted(.iso8601.year().month().day())).json")
                try data.write(to: url, options: .atomic)
                await MainActor.run {
                    file = BackupFile(url: url)
                    working = false
                    exporting = true
                }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; working = false }
            }
        }
    }
}

/// A backup on disk, for the Save dialog.
struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}
