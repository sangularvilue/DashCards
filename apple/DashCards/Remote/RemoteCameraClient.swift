import CoreBluetooth
import Foundation
import Observation
import DashCardsCore
#if os(iOS)
import UIKit
#endif

/// The phone side of the camera link. After seeing a pairing code, the phone
/// advertises the service the code names; the Mac or iPad finds it and
/// connects. The phone sends each frame's card reads. It remembers the last
/// code, so next time the Mac reconnects on its own.
@MainActor @Observable
final class RemoteCameraClient: NSObject {
    enum State: Equatable {
        /// No code yet: look for a QR code.
        case unpaired
        case unavailable(String)
        /// Have a code; waiting for the Mac or iPad to find this phone.
        case searching
        /// The Mac or iPad connected; waiting for it to accept the hello.
        case connecting
        /// Connected and the host accepted this phone.
        case connected
    }

    private(set) var state: State = .unpaired
    private(set) var code: PairingCode?
    /// Latest word from the host.
    private(set) var status = HostStatus()
    /// What the link is doing, for the screen when something's slow.
    private(set) var detail = ""
    /// Host sends a new status: apply it to the camera.
    @ObservationIgnored var onStatus: ((HostStatus) -> Void)?
    /// Courses, quizzes and results sync with the host while connected.
    let sync = SyncLink()

    @ObservationIgnored private var manager: CBPeripheralManager?
    @ObservationIgnored private var toHost: CBMutableCharacteristic?
    @ObservationIgnored private var host: CBCentral?
    @ObservationIgnored private var out = OutQueue()
    @ObservationIgnored private var joiner = PacketJoiner()
    /// The newest laser pointer update not yet sent. One slot: a newer one replaces it, so pointer
    /// updates never queue up behind each other. It goes straight to the link as one packet,
    /// between whole messages, ahead of everything else.
    @ObservationIgnored private var pendingPointer: Data?
    /// The teacher is holding the pointer: syncing waits and card frames thin out, so the dot keeps up.
    @ObservationIgnored private var pointing = false
    /// Low connection latency asked for (while pointing, and a little after).
    @ObservationIgnored private var lowLatency = false
    @ObservationIgnored private var latencyRestore: Task<Void, Never>?
    /// Card frames while pointing: the last one sent, and when (only changes go at once).
    @ObservationIgnored private var lastFrameReads = Set<Int>()
    @ObservationIgnored private var lastFrameAt: TimeInterval = 0
    /// For the log on release: how the pointer's trip to the link went.
    @ObservationIgnored private var pointerStats = PointerSendStats()
    private static let codeKey = "remote.hostCode"

    override init() {
        super.init()
        sync.onReadyToSend = { [weak self] in self?.pump() }
        sync.mayRun = { [weak self] in !(self?.status.active ?? false) && !(self?.pointing ?? false) }
        if let data = UserDefaults.standard.data(forKey: Self.codeKey), let saved = try? JSONDecoder().decode(PairingCode.self, from: data) {
            code = saved
        }
    }

    func attach(_ store: LibraryStore) { sync.attach(store) }

    /// Start advertising for the paired host. Asks for Bluetooth permission the first time.
    func start() {
        if manager == nil { manager = CBPeripheralManager(delegate: self, queue: .main) } else { publish() }
    }

    func stop() {
        dropHost()
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        state = code == nil ? .unpaired : .searching
    }

    /// Pair with the code from a QR code. Returns false if it isn't a DashCards code.
    @discardableResult
    func pair(text: String) -> Bool {
        guard let c = PairingCode(text: text) else { return false }
        guard c != code else { return true }
        step("Paired with a new code")
        dropHost()
        code = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: Self.codeKey) }
        start()
        return true
    }

    /// Forget the host; the next QR code pairs again.
    func forget() {
        dropHost()
        manager?.stopAdvertising()
        manager?.removeAllServices()
        code = nil
        UserDefaults.standard.removeObject(forKey: Self.codeKey)
        state = .unpaired
    }

    /// One frame's reads. Dropped if anything else is waiting to go: the next frame is a few tens of ms away.
    /// While the laser is held, only frames with a new read (a card, or a changed answer) go at once;
    /// repeats go a few times a second (often enough for the answer tracker's steadiness checks).
    func send(_ reads: [(card: Int, answer: Int)], fps: Double) {
        guard state == .connected, out.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let keys = Set(reads.map { $0.card * 4 + $0.answer })
        if pointing, keys.isSubset(of: lastFrameReads), now - lastFrameAt < (status.active ? 0.2 : 0.35) { return }
        lastFrameReads = keys
        lastFrameAt = now
        let msg = CameraMessage.frame(reads: reads.prefix(80).map { CardRead(card: $0.card, answer: $0.answer) }, fps: Int(fps.rounded()))
        enqueue(msg.encoded())
    }

    /// A button pressed on the phone, for the Mac or iPad's session.
    func sendControl(_ c: RemoteControl) {
        guard state == .connected else { return }
        enqueue(CameraMessage.control(c).encoded())
    }

    /// The laser pointer moved (or was let go). Sent at once if the link has room; otherwise it waits
    /// in a single slot, replacing any older update, and goes ahead of sync chunks.
    func sendPointer(_ p: LaserPoint) {
        guard state == .connected, status.companion?.features.contains(.pointer) == true else { return }
        if p.on != pointing {
            pointing = p.on
            setLowLatency(p.on)
            if p.on { pointerStats = PointerSendStats() } else { pointerStats.log() }
        }
        if pendingPointer != nil { pointerStats.replaced += 1 }
        pointerStats.heard(p)
        pendingPointer = CameraMessage.pointer(p).encoded()
        pump() // after a release, syncing may go on again here too
    }

    /// While pointing, ask the Mac or iPad for the shortest connection interval, so updates go
    /// every few ms rather than in bunches; back to medium a few seconds after the release.
    private func setLowLatency(_ on: Bool) {
        latencyRestore?.cancel()
        guard let manager, let host else { return }
        if on {
            guard !lowLatency else { return }
            manager.setDesiredConnectionLatency(.low, for: host)
            lowLatency = true
        } else if lowLatency {
            latencyRestore = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled, !self.pointing, self.lowLatency, let m = self.manager, let h = self.host else { return }
                m.setDesiredConnectionLatency(.medium, for: h)
                self.lowLatency = false
            }
        }
    }

    private func enqueue(_ plain: Data) {
        guard let code, let host else { return }
        out.add(code.seal(plain), maxLength: host.maximumUpdateValueLength)
        pump()
    }

    /// Send the pointer first (between whole messages), then queued packets until the link is
    /// full; then sync chunks if there's room. When the link is full, the newest pointer update
    /// waits in its slot and goes first when `peripheralManagerIsReady` says there's room again.
    private func pump() {
        guard let manager, let toHost, let host, let code else { return }
        while true {
            if let p = pendingPointer, state == .connected, !out.midMessage {
                let packets = Packets.split(code.seal(p), maxLength: host.maximumUpdateValueLength)
                if packets.count == 1 {
                    guard manager.updateValue(packets[0], for: toHost, onSubscribedCentrals: [host]) else {
                        pointerStats.linkFull += 1
                        return
                    }
                    pendingPointer = nil
                    continue
                }
                // A link that never agreed on a bigger packet size: the message goes in pieces, in line.
                pendingPointer = nil
                out.add(code.seal(p), maxLength: host.maximumUpdateValueLength)
            }
            if out.isEmpty {
                guard state == .connected, let chunk = sync.nextChunk() else { return }
                out.add(code.seal(chunk), maxLength: host.maximumUpdateValueLength)
            }
            guard let packet = out.first else { return }
            guard manager.updateValue(packet, for: toHost, onSubscribedCentrals: [host]) else { return } // resumes in peripheralManagerIsReady
            out.pop()
        }
    }

    private func publish() {
        guard let manager, manager.state == .poweredOn, let code else { return }
        manager.stopAdvertising()
        manager.removeAllServices()
        let toHost = CBMutableCharacteristic(type: RemoteCameraHost.toHostUUID, properties: [.notify], value: nil, permissions: [.readable])
        let toCamera = CBMutableCharacteristic(type: RemoteCameraHost.toCameraUUID, properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable])
        let service = CBMutableService(type: CBUUID(nsuuid: code.service), primary: true)
        service.characteristics = [toHost, toCamera]
        self.toHost = toHost
        manager.add(service)
        state = .searching
    }

    private func dropHost() {
        sync.didDisconnect()
        host = nil
        out.clear()
        pendingPointer = nil
        pointing = false
        lowLatency = false
        latencyRestore?.cancel()
        joiner.reset()
        status = HostStatus()
        onStatus?(status)
    }

    private func step(_ s: String) {
        detail = s
        linkLog.info("phone: \(s, privacy: .public)")
        print("[link] \(s)") // shows in `devicectl ... --console`
    }

    private static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }
}

extension RemoteCameraClient: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            linkLog.info("phone: bluetooth state \(peripheral.state.rawValue, privacy: .public)")
            switch peripheral.state {
            case .poweredOn:
                state = code == nil ? .unpaired : .searching
                publish()
            case .unauthorized:
                state = .unavailable("Bluetooth is off for DashCards. Turn it on in Settings → DashCards.")
            case .poweredOff:
                state = .unavailable("Bluetooth is turned off.")
            case .unsupported:
                state = .unavailable("This device doesn't support Bluetooth LE.")
            default:
                break
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                step("Bluetooth error: \(error.localizedDescription)")
                return
            }
            peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service.uuid]])
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        MainActor.assumeIsolated {
            if let error { step("Couldn't advertise: \(error.localizedDescription)") } else { step("Waiting for the Mac or iPad to connect") }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            dropHost()
            host = central
            state = .connecting
            step("The Mac or iPad connected; saying hello (packets up to \(central.maximumUpdateValueLength) bytes)")
            enqueue(CameraMessage.hello(name: Self.deviceName).encoded())
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            guard central.identifier == host?.identifier else { return }
            step("The Mac or iPad disconnected")
            dropHost()
            state = code == nil ? .unpaired : .searching
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        MainActor.assumeIsolated {
            for r in requests where r.central.identifier == host?.identifier {
                if let v = r.value { handle(v) }
            }
            if let first = requests.first { peripheral.respond(to: first, withResult: .success) }
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated { pump() }
    }

    private func handle(_ packet: Data) {
        guard let whole = joiner.receive(packet) else { return }
        guard let plain = code?.open(whole) else {
            step("Got a message this code can't open. Point at the QR code again.")
            return
        }
        if SyncChunker.isChunk(plain) {
            sync.receive(plain)
            return
        }
        guard let s = HostStatus(plain) else { return }
        let wasActive = status.active
        status = s
        if s.accepted && state != .connected {
            state = .connected
            step("Connected")
            sync.didConnect()
        }
        if wasActive && !s.active { pump() } // syncing waits while a question is open
        onStatus?(s)
    }
}

/// How the pointer's updates went from the motion engine to the link during one press, for the
/// log ("laser: ..."), so a stall can be told apart from a slow main thread or a full link.
struct PointerSendStats {
    var count = 0
    /// Updates replaced in the slot before they could go (the link was full).
    var replaced = 0
    /// Times the link said it was full.
    var linkFull = 0
    /// From the pose being taken to reaching the link code (ms): mostly the main thread's delay.
    var worstHop = 0
    var totalHop = 0
    var longestGap = 0.0
    var lastAt: TimeInterval?

    mutating func heard(_ p: LaserPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if let l = lastAt { longestGap = max(longestGap, now - l) }
        lastAt = now
        count += 1
        guard let stamp = p.stamp else { return }
        let hop = Int(PointerClock.stamp(now) &- stamp)
        worstHop = max(worstHop, hop)
        totalHop += hop
    }

    func log() {
        guard count > 0 else { return }
        linkLog.info("laser: link took \(count, privacy: .public) updates; replaced in the slot \(replaced, privacy: .public), link full \(linkFull, privacy: .public)×, main-thread hop avg \(totalHop / count, privacy: .public) ms / worst \(worstHop, privacy: .public) ms, longest gap \(Int(longestGap * 1000), privacy: .public) ms")
    }
}
