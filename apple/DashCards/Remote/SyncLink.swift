import Foundation
import Observation
import DashCardsCore

/// Keeps two devices' libraries in step over the camera link. When they
/// connect, each sends what it has (a manifest) and gets back what it's
/// missing. Later changes on either side sync a few seconds after they're
/// made. Nothing syncs while a question is open, so card reads stay quick.
@MainActor @Observable
final class SyncLink {
    enum Status: Equatable {
        case idle
        case syncing
        case synced(changes: Int, at: Date)
        case failed(String)
    }

    private(set) var status: Status = .idle

    /// Sends one chunk; returns false if the link is busy (the chunk is kept and retried).
    var sendChunk: ((Data) -> Bool)?
    /// Longest chunk the link takes right now (before sealing overhead is removed).
    var maxChunk: (() -> Int)?
    /// False while a question is open.
    var mayRun: (() -> Bool)?

    private weak var store: LibraryStore?
    private var chunker = SyncChunker()
    private var waiting: Data?
    private var connected = false
    private var received = 0
    private var debounce: Task<Void, Never>?
    private let observerId = UUID()

    func attach(_ store: LibraryStore) {
        guard self.store !== store else { return }
        self.store?.localChangeHandlers[observerId] = nil
        self.store = store
        store.localChangeHandlers[observerId] = { [weak self] in self?.localChanged() }
    }

    /// The link is up: swap manifests.
    func didConnect() {
        chunker = SyncChunker()
        waiting = nil
        connected = true
        received = 0
        send(.manifest(store?.library.manifest() ?? SyncManifest(), replyWithManifest: false))
        status = .syncing
    }

    func didDisconnect() {
        connected = false
        debounce?.cancel()
        chunker = SyncChunker()
        waiting = nil
        if status == .syncing { status = .idle }
    }

    /// A chunk arrived (already unsealed).
    func receive(_ chunk: Data) {
        guard let whole = chunker.receive(chunk) else { return }
        guard let store else { return }
        do {
            switch try SyncMessage(whole) {
            case let .manifest(theirs, reply):
                let bundle = store.library.changes(for: theirs)
                send(.bundle(bundle))
                if reply { send(.manifest(store.library.manifest(), replyWithManifest: false)) }
            case let .bundle(bundle):
                received += store.mergeRemote(bundle)
                status = .synced(changes: received, at: Date())
            }
        } catch {
            status = .failed("Couldn't read synced data: \(error.localizedDescription)")
        }
    }

    /// Send whatever is waiting, as fast as the link allows. Call again when the link is ready for more.
    func pump() {
        guard connected, let sendChunk, let maxChunk, mayRun?() ?? true else { return }
        while true {
            guard let chunk = waiting ?? chunker.nextChunk(maxLength: maxChunk()) else { return }
            if sendChunk(chunk) {
                waiting = nil
            } else {
                waiting = chunk
                return
            }
        }
    }

    private func send(_ message: SyncMessage) {
        do {
            chunker.send(try message.encoded())
            pump()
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
