import Foundation

/// Where scanned answer images live: Application Support/DashCards/Scans/<submission>/<item>.jpg.
/// `ItemResponse.image` holds the path relative to this folder. Images stay on the
/// device that scanned them; grades sync, pictures don't (they're too big for Bluetooth).
enum TestScanStore {
    static let folder: URL = {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("DashCards/Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// The file for a stored relative path.
    static func url(for relativePath: String) -> URL { folder.appendingPathComponent(relativePath) }

    /// Save JPEG data for one item of one submission; returns the relative path to store in `ItemResponse.image`.
    static func save(_ jpeg: Data, submission: UUID, item: UUID) throws -> String {
        let rel = "\(submission.uuidString)/\(item.uuidString).jpg"
        let url = url(for: rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
        return rel
    }
}
