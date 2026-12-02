import Foundation
import Observation
import DashCardsCore

/// The teacher's data, kept in memory and saved as JSON in Application Support.
/// It leaves the device only to sync with the teacher's own devices over Bluetooth.
@MainActor @Observable
final class LibraryStore {
    private(set) var library = Library()
    var lastError: String?
    /// Something the teacher should know that isn't an error (e.g. cards that changed after syncing).
    var notice: String?
    /// Told about every change made on this device (so a connected device can sync it).
    @ObservationIgnored var localChangeHandlers = [UUID: () -> Void]()
    private let url: URL
    private var saveTask: Task<Void, Never>?

    init(fileName: String = UserDefaults.standard.string(forKey: "libraryFile") ?? "library.json") {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("DashCards", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent(fileName)
        if let data = try? Data(contentsOf: url), let lib = try? Library.decode(data) {
            library = lib
        } else if UserDefaults.standard.bool(forKey: "seedSample") {
            library = .sample() // for demos and screenshots: launch with -seedSample YES
        }
    }

    /// Change the library; saves shortly afterwards. Errors are shown to the teacher.
    @discardableResult
    func update<T>(_ change: (inout Library) throws -> T) -> T? {
        do {
            let old = library
            let result = try change(&library)
            library.stampChanges(from: old)
            changed()
            lastError = nil
            return result
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Settings carried over from this device's old preferences (stamped old, so real edits win). See AppSettings.
    func adoptMigratedSettings(_ s: TeachingSettings) {
        guard !library.hasSettings else { return }
        library.adoptMigratedSettings(s)
        changed()
    }

    func replace(with lib: Library) {
        let old = library
        library = lib
        library.stampChanges(from: old)
        changed()
    }

    /// Records from another of the teacher's devices. Returns how many changed here.
    func mergeRemote(_ bundle: SyncBundle) -> Int {
        let n = library.merge(bundle)
        if n > 0 {
            // Two devices may have given the same card to different students in one class.
            let before = library
            let moved = library.fixCardClashes()
            if !moved.isEmpty {
                library.stampChanges(from: before)
                notice = Self.describe(moved, why: "Two devices gave the same card to different students, so")
                changed()
            }
            scheduleSave()
        }
        return n
    }

    static func describe(_ changes: [CardChange], why: String) -> String {
        let list = changes.map { "\($0.name): card \($0.new)" }.joined(separator: ", ")
        return "\(why) \(changes.count == 1 ? "this student has" : "these students have") a new card. Reprint: \(list)."
    }

    private func changed() {
        scheduleSave()
        localChangeHandlers.values.forEach { $0() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        do {
            try library.encoded().write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            lastError = "Couldn't save: \(error.localizedDescription)"
        }
    }
}
