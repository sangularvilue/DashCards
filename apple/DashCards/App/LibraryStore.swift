import Foundation
import Observation
import DashCardsCore

/// The teacher's data, kept in memory and saved as JSON in Application Support.
/// Nothing leaves the device.
@MainActor @Observable
final class LibraryStore {
    private(set) var library = Library()
    var lastError: String?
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
            let result = try change(&library)
            scheduleSave()
            lastError = nil
            return result
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func replace(with lib: Library) {
        library = lib
        scheduleSave()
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

    /// A copy of all data for backup (Files, AirDrop, etc.).
    func exportURL() throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("DashCards backup \(Date().formatted(.iso8601.year().month().day())).json")
        try library.encoded().write(to: out, options: .atomic)
        return out
    }
}
