import Foundation
import Observation
import os
import DashCardsCore

let linkLog = Logger(subsystem: "xyz.grannis.dashcards", category: "link")

/// Keeps two devices' libraries in step over the camera link. When they
/// connect, each sends what it has (a manifest) and gets back what it's
/// missing. Later changes on either side sync a few seconds after they're
/// made. Nothing syncs while a question is open, so card reads stay quick.
///
/// The link owner pulls chunks with `nextChunk` whenever it has room.
@MainActor @Observable
final class SyncLink {
    enum Status: Equatable {
        case idle
        case syncing
        case synced(changes: Int, at: Date)
        case failed(String)
    }

    private(set) var status: Status = .idle

    /// Called when there's something new to send.
    @ObservationIgnored var onReadyToSend: (() -> Void)?
    /// False while a question is open.
    @ObservationIgnored var mayRun: (() -> Bool)?

    @ObservationIgnored private weak var store: LibraryStore?
    @ObservationIgnored private var chunker = SyncChunker()
    @ObservationIgnored private var connected = false
    @ObservationIgnored private var received = 0
    @ObservationIgnored private var debounce: Task<Void, Never>?
    private let observerId = UUID()

    /// Chunks are split into Bluetooth packets by the link, so they can be fairly big.
    static let chunkSize = 2048

    func attach(_ store: LibraryStore) {
        guard self.store !== store else { return }
        self.store?.localChangeHandlers[observerId] = nil
        self.store = store
        store.localChangeHandlers[observerId] = { [weak self] in self?.localChanged() }
    }

    /// The link is up: swap manifests.
    func didConnect() {
        chunker = SyncChunker()
        connected = true
        received = 0
        status = .syncing
        send(.manifest(store?.library.manifest() ?? SyncManifest(), replyWithManifest: false))
        sendScanList()
    }

    /// Scanned answer images this device has, so the other can send what's missing here and vice versa.
    private func localScans() -> Set<String> {
        guard let store else { return [] }
        return store.library.scanImagePaths.filter { FileManager.default.fileExists(atPath: TestScanStore.url(for: $0).path) }
    }

    private func sendScanList() {
        send(.scanList(localScans().sorted()))
        sendMediaList()
    }

    /// Question pictures this device has. Sent only when the library uses pictures (older versions don't know the message).
    private func localMedia() -> Set<String> {
        guard let store else { return [] }
        return MediaStore.shared.present(store.library.mediaNames)
    }

    private func sendMediaList() {
        guard let store, !store.library.mediaNames.isEmpty else { return }
        send(.mediaList(localMedia().sorted()))
    }

    func didDisconnect() {
        connected = false
        debounce?.cancel()
        chunker = SyncChunker()
        if status == .syncing { status = .idle }
    }

    /// The next chunk to send, if any and if syncing may run now.
    func nextChunk() -> Data? {
        guard connected, mayRun?() ?? true else { return nil }
        return chunker.nextChunk(maxLength: Self.chunkSize)
    }

    /// A chunk arrived (already unsealed).
    func receive(_ chunk: Data) {
        guard let whole = chunker.receive(chunk), let store else { return }
        do {
            switch try SyncMessage(whole) {
            case let .manifest(theirs, reply):
                let bundle = store.library.changes(for: theirs)
                linkLog.info("sync: got manifest (\(theirs.live.count, privacy: .public) records), sending \(bundle.count, privacy: .public)")
                send(.bundle(bundle))
                if reply { send(.manifest(store.library.manifest(), replyWithManifest: false)) }
            case let .bundle(bundle):
                received += store.mergeRemote(bundle)
                linkLog.info("sync: merged bundle of \(bundle.count, privacy: .public)")
                status = .synced(changes: received, at: Date())
            case let .scanList(theirs):
                // Send every scan we have that they don't (images are big, so only the missing ones).
                let missing = localScans().subtracting(theirs)
                linkLog.info("sync: sending \(missing.count, privacy: .public) scans")
                for path in missing.sorted() {
                    if let data = try? Data(contentsOf: TestScanStore.url(for: path)) { send(.scanImage(path: path, data: data)) }
                }
            case let .mediaList(theirs):
                let missing = localMedia().subtracting(theirs)
                linkLog.info("sync: sending \(missing.count, privacy: .public) pictures")
                for name in missing.sorted() {
                    if let data = MediaStore.shared.data(name) { send(.mediaFile(name: name, data: data)) }
                }
            case let .mediaFile(name, data):
                if (try? MediaStore.shared.write(data, name: name)) != nil {
                    MediaRevision.shared.bump()
                    received += 1
                    status = .synced(changes: received, at: Date())
                }
            case let .slideFile(path, data):
                // Slide pictures only come when the other device's teacher sends them.
                if SlideStore.shared.write(data, relativePath: path) {
                    received += 1
                    status = .synced(changes: received, at: Date())
                }
            case let .scanImage(path, data):
                let url = TestScanStore.url(for: path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil {
                    received += 1
                    status = .synced(changes: received, at: Date())
                }
            }
        } catch {
            status = .failed("Couldn't read synced data: \(error.localizedDescription)")
        }
    }

    /// Is the other device there to send to?
    var isConnected: Bool { connected }

    /// Sends a lesson's slide pictures to the other device (on request: they can take minutes over Bluetooth).
    /// Returns how many bytes are on their way.
    @discardableResult
    func sendSlides(of lesson: Lesson) -> Int {
        guard connected else { return 0 }
        var bytes = 0
        for file in lesson.slideFiles.sorted() {
            let path = "\(lesson.id.uuidString)/\(file)"
            guard SyncMessage.isValidSlidePath(path), let data = try? Data(contentsOf: SlideStore.shared.url(lesson.id, file)) else { continue }
            send(.slideFile(path: path, data: data))
            bytes += data.count
        }
        return bytes
    }

    private func send(_ message: SyncMessage) {
        do {
            chunker.send(try message.encoded())
            onReadyToSend?()
        } catch {
            status = .failed("Couldn't prepare data to sync.")
        }
    }

    /// Something changed here: once things settle, offer our manifest and ask for theirs.
    private func localChanged() {
        guard connected else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.connected, let store = self.store else { return }
            self.send(.manifest(store.library.manifest(), replyWithManifest: true))
            self.sendScanList()
        }
    }

    var summary: String? {
        switch status {
        case .idle: nil
        case .syncing: "Syncing courses, quizzes and results…"
        case let .synced(n, _): n == 0 ? "Up to date with the other device" : "Synced \(n) change\(n == 1 ? "" : "s") from the other device"
        case let .failed(why): why
        }
    }
}

/// Packets waiting to go out on one side of the link. Whole messages are
/// queued at once so their packets stay together.
struct OutQueue {
    private(set) var packets: [Data] = []
    /// Part of a message has gone and the rest hasn't: nothing else may go in between.
    private(set) var midMessage = false
    var isEmpty: Bool { packets.isEmpty }
    mutating func add(_ sealed: Data, maxLength: Int) { packets += Packets.split(sealed, maxLength: maxLength) }
    mutating func pop() {
        // A packet whose first byte has 0x80 set has more of its message after it.
        midMessage = (packets.first?.first ?? 0) & 0x80 != 0
        packets.removeFirst()
    }
    var first: Data? { packets.first }
    mutating func clear() {
        packets = []
        midMessage = false
    }
}
