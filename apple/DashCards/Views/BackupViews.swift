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

extension UTType {
    /// A complete backup: the library with its scans and slides (version 3, see BackupArchive.swift).
    static let dashcardsBackup = UTType(exportedAs: "xyz.grannis.dashcards.backup")
}

extension BackupFolders {
    /// This device's scan and slide folders.
    static var here: BackupFolders { BackupFolders(scans: TestScanStore.folder, slides: SlideStore.shared.folder, media: MediaStore.shared.folder) }
}

extension View {
    /// Saving a backup, and restoring one (choose the file, unlock it if it's locked, then add or replace).
    func backupFlows(saving: Binding<Bool>, restoring: Binding<Bool>) -> some View {
        modifier(BackupFlows(saving: saving, restoring: restoring))
    }
}

/// An opened backup, and the copy of its file it reads the scans and slides from.
struct OpenedBackup: Identifiable {
    let archive: BackupArchive
    let file: URL
    var id: URL { file }
}

private struct BackupFlows: ViewModifier {
    @Binding var saving: Bool
    @Binding var restoring: Bool
    @Environment(LibraryStore.self) private var store
    @State private var confirmRestore: OpenedBackup?
    @State private var lockedFile: URL?
    /// The file being restored from, so it isn't cleaned up underneath the restore.
    @State private var restoringFile: URL?
    @State private var progress: Double?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $restoring, allowedContentTypes: [.dashcardsBackup, .json]) { result in
                guard case .success(let url) = result else { return }
                open(url)
            }
            .confirmationDialog("Bring in this backup?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { dropConfirm() } }), titleVisibility: .visible) {
                Button("Add it to what's here") { if let b = confirmRestore { restore(b, mode: .add) } }
                Button("Replace everything on this device", role: .destructive) { if let b = confirmRestore { restore(b, mode: .replace) } }
            } message: {
                Text("Adding keeps everything here and brings in what's new from the backup. Replacing makes this device match the backup exactly."
                     + (confirmRestore?.archive.filesDescription.map { " It has \($0)." } ?? ""))
            }
            .sheet(isPresented: $saving) { SaveBackupSheet() }
            .sheet(item: Binding(get: { lockedFile.map(LockedFile.init) }, set: { if $0 == nil { dropLocked() } })) { file in
                UnlockBackupSheet(file: file.url) { archive in
                    confirmRestore = OpenedBackup(archive: archive, file: file.url)
                    lockedFile = nil
                }
            }
            .sheet(isPresented: Binding(get: { progress != nil }, set: { _ in })) {
                RestoringView(progress: progress ?? 0)
            }
    }

    /// Copies the chosen file (it's read twice: the library now, the files after the teacher chooses), then opens it.
    private func open(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        Task.detached {
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("Restoring \(UUID().uuidString)").appendingPathExtension(url.pathExtension)
            do {
                try FileManager.default.copyItem(at: url, to: copy)
                if try Backup.isEncrypted(fileAt: copy) {
                    await MainActor.run { lockedFile = copy }
                } else {
                    let archive = try Backup.read(at: copy, passphrase: nil)
                    await MainActor.run { confirmRestore = OpenedBackup(archive: archive, file: copy) }
                }
            } catch {
                try? FileManager.default.removeItem(at: copy)
                let message = (error as? BackupError)?.localizedDescription ?? "Couldn't read that file."
                await MainActor.run { store.lastError = message }
            }
        }
    }

    private func dropConfirm() {
        let file = confirmRestore?.file
        confirmRestore = nil
        // After the dialog's button (if any) has run: remove the copy unless it's being restored.
        DispatchQueue.main.async { if let file, restoringFile != file { try? FileManager.default.removeItem(at: file) } }
    }

    private func dropLocked() {
        let file = lockedFile
        lockedFile = nil
        DispatchQueue.main.async { if let file, confirmRestore?.file != file { try? FileManager.default.removeItem(at: file) } }
    }

    /// Writes the backup's scans and slides (off the main thread, with progress), then brings in its library.
    /// Adding writes only files this device doesn't have, except for submissions and lessons whose
    /// copy from the backup wins: their files replace the ones here. Replacing writes every file the backup
    /// has; files here that the restored library no longer refers to are left on disk (see the report).
    private func restore(_ opened: OpenedBackup, mode: RestoreMode) {
        restoringFile = opened.file
        confirmRestore = nil
        progress = 0
        let current = store.library, folders = BackupFolders.here
        Task.detached {
            let plan = Backup.plan(current: current, backup: opened.archive.library, mode: mode)
            var last = 0.0
            let result = Result {
                try opened.archive.restore(into: folders, plan: plan) { p in
                    guard p - last >= 0.01 || p == 1 else { return }
                    last = p
                    Task { @MainActor in if progress != nil { progress = p } }
                }
            }
            try? FileManager.default.removeItem(at: opened.file)
            await MainActor.run {
                progress = nil
                restoringFile = nil
                switch result {
                case .failure(let error):
                    store.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                case .success(let r):
                    SlideStore.shared.forgetPictures()
                    MediaRevision.shared.bump()
                    let files = r.written == 0 ? "" : " Brought in \(r.written) scan, slide and picture file\(r.written == 1 ? "" : "s")."
                    switch mode {
                    case .add:
                        if let m = store.update({ $0.importBackup(opened.archive.library) }) {
                            store.notice = "Imported \(m.records) change\(m.records == 1 ? "" : "s"). Where both had the same item, the newer one was kept." + files
                                + (m.cardChanges.isEmpty ? "" : " " + LibraryStore.describe(m.cardChanges, why: "Some cards clashed, so"))
                        }
                    case .replace:
                        store.replace(with: opened.archive.library)
                        if !files.isEmpty { store.notice = "Restored the backup." + files }
                    }
                }
            }
        }
    }
}

/// Shown while a backup's files are written.
private struct RestoringView: View {
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Restoring the backup…").font(.system(size: 13, weight: .semibold))
            ProgressView(value: progress)
            Text("Bringing in scanned answers and slides. \(Int(progress * 100))%")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
        }
        .padding(20)
        .frame(minWidth: 320)
        .interactiveDismissDisabled()
        .presentationDetents([.height(140)])
    }
}

/// Save a backup: locked with a passphrase (the default) or as a plain file, with or without scans and slides.
struct SaveBackupSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Settings ▸ Backups: locked with a passphrase by default (on unless turned off).
    @State private var locked = UserDefaults.standard.bool(forKey: AppSettings.Key.backupLocked)
    @State private var pass = ""
    @State private var again = ""
    @State private var includeFiles = true
    @State private var inventory: BackupInventory?
    @State private var file: BackupFile?
    @State private var exporting = false
    @State private var progress: Double?
    @State private var error: String?

    private var working: Bool { progress != nil }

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
                    Section { contents } footer: {
                        if let inventory, includeFiles, inventory.missing > 0 {
                            Text("\(inventory.missing) picture\(inventory.missing == 1 ? " is" : "s are") on another device, so \(inventory.missing == 1 ? "it isn't" : "they aren't") in this backup.")
                        }
                    }
                    Section {
                        if let progress {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: progress)
                                Text("Saving… \(Int(progress * 100))%").font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                            }
                        } else {
                            Button("Make the backup") { make() }
                                .disabled(locked && (pass.count < 8 || pass != again))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Backup")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(working) } }
            .fileExporter(isPresented: $exporting, document: file, contentType: file?.type ?? .json,
                          defaultFilename: file?.url.lastPathComponent ?? "DashCards backup") { result in
                if case .success = result {
                    AppSettings.noteBackupSaved()
                    dismiss()
                }
            }
            .task {
                let lib = store.library
                inventory = await Task.detached(priority: .userInitiated) { Backup.inventory(of: lib, in: .here) }.value
            }
        }
        .interactiveDismissDisabled(working)
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
    }

    /// What goes in: "Includes 412 scanned answers and 3 lessons' slides · about 64 MB".
    @ViewBuilder private var contents: some View {
        if let inventory {
            if inventory.hasFiles { Toggle("Include scans and slides", isOn: $includeFiles).disabled(working) }
            Text(inventory.summary(includingFiles: includeFiles)).font(.system(size: 12)).foregroundStyle(Theme.textMuted).monospacedDigit()
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Counting scans and slides…").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            }
        }
    }

    private func make() {
        progress = 0
        error = nil
        let lib = store.library, pass = locked ? self.pass : nil, include = includeFiles, known = inventory
        Task.detached {
            let day = Date().formatted(.iso8601.year().month().day())
            do {
                let files = include ? (known ?? Backup.inventory(of: lib, in: .here)).items : []
                let url: URL
                if pass == nil && files.isEmpty {
                    // Just the library, unlocked: the plain library file, as before.
                    url = FileManager.default.temporaryDirectory.appendingPathComponent("DashCards backup \(day).json")
                    try lib.encoded().write(to: url, options: .atomic)
                } else {
                    url = FileManager.default.temporaryDirectory.appendingPathComponent("DashCards backup \(day).dashcardsbackup")
                    var last = 0.0
                    try Backup.write(lib, files: files, from: .here, to: url, passphrase: pass) { p in
                        guard p - last >= 0.01 || p == 1 else { return }
                        last = p
                        Task { @MainActor in if progress != nil { progress = p } }
                    }
                }
                await MainActor.run {
                    file = BackupFile(url: url)
                    progress = nil
                    exporting = true
                }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; progress = nil }
            }
        }
    }
}

/// A backup on disk, for the Save dialog.
struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.dashcardsBackup, .json] }
    let url: URL
    var type: UTType { url.pathExtension == "json" ? .json : .dashcardsBackup }
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}
