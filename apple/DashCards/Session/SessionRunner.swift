import Foundation
import Observation
import DashCardsCore
#if os(iOS)
import UIKit
#endif

/// Starts and ends sessions and wires them to the cameras and the phone.
/// One per app; the Mac's class page and the iPhone/iPad Run tab both use it.
@MainActor @Observable
final class SessionRunner {
    private(set) var controller: SessionController?
    /// The session that just ended, for a summary.
    private(set) var finished: Session?

    private let store: LibraryStore
    private let scanner: CameraScanner
    private let remoteHost: RemoteCameraHost

    init(store: LibraryStore, scanner: CameraScanner, remoteHost: RemoteCameraHost) {
        self.store = store
        self.scanner = scanner
        self.remoteHost = remoteHost
        remoteHost.onControl = { [weak self] control in self?.handle(control) }
    }

    var inSession: Bool { controller.map { $0.phase != .done } ?? false }

    func start(_ config: SessionController.Config) {
        let c = SessionController(config: config, store: store)
        scanner.setRoster(c.rosterCards)
        scanner.setActive(false)
        c.onActiveChange = { [weak scanner] active in scanner?.setActive(active) }
        scanner.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        remoteHost.onReads = { [weak c] reads, t in c?.ingest(reads, at: t) }
        c.onPublish = { [weak self, weak c] in
            guard let self, let c else { return }
            if c.phase == .done {
                self.wrapUp()
            } else {
                self.remoteHost.update(roster: c.rosterCards, active: c.phase == .open, counted: c.countedCards,
                                       button: c.advanceLabel,
                                       caption: c.phase == .ready ? c.config.title
                                           : "Question \(c.index + 1) of \(c.total)" + (c.lockedByTimer && c.phase == .results ? " · time's up, answers locked" : ""),
                                       inSession: true)
            }
        }
        finished = nil
        controller = c
        c.publish()
        // With a phone as the camera, this device's camera stays off.
        if !remoteHost.isConnected { Task { await scanner.start() } }
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    func end() {
        guard let c = controller else { return }
        if c.phase != .done { c.finish() } // publishes .done, which wraps up
        wrapUp()
    }

    private func wrapUp() {
        guard let c = controller else { return }
        finished = c.session
        controller = nil
        scanner.stop()
        scanner.onReads = nil
        remoteHost.onReads = nil
        pushIdleStatus()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    /// A phone took over as the camera mid-session: this device's camera isn't needed.
    func phoneConnectionChanged(_ connected: Bool) {
        if connected, inSession { scanner.stop() }
        if !inSession { pushIdleStatus() }
    }

    /// Between sessions the phone's button starts one with the class and quiz chosen here.
    func pushIdleStatus() {
        guard !inSession else { return }
        let config = SessionSetupView.savedConfig(store.library)
        remoteHost.update(roster: [], active: false, counted: [],
                          button: config == nil ? "" : "Start",
                          caption: config?.title ?? "Choose a class and a quiz with questions on the Mac or iPad",
                          inSession: false)
    }

    /// A button pressed on the phone that's the camera.
    private func handle(_ control: RemoteControl) {
        switch control {
        case .advance:
            if let controller, inSession {
                controller.advance()
            } else if let config = SessionSetupView.savedConfig(store.library) {
                start(config)
            }
        case .endSession:
            if inSession { end() }
        }
    }
}
