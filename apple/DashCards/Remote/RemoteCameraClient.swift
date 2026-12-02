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
    /// updates never queue up behind each other (or ahead of card reads).
    @ObservationIgnored private var pendingPointer: Data?
    /// The teacher is holding the pointer: syncing waits, so the dot keeps up.
    @ObservationIgnored private var pointing = false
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
    func send(_ reads: [(card: Int, answer: Int)], fps: Double) {
        guard state == .connected, out.isEmpty else { return }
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
        pointing = p.on
        pendingPointer = CameraMessage.pointer(p).encoded()
        pump() // after a release, syncing may go on again here too
    }

    private func enqueue(_ plain: Data) {
        guard let code, let host else { return }
        out.add(code.seal(plain), maxLength: host.maximumUpdateValueLength)
        pump()
    }

    /// Send queued packets until the link is full; then sync chunks if there's room.
    private func pump() {
        guard let manager, let toHost, let host, let code else { return }
        while true {
            if out.isEmpty {
                if let p = pendingPointer, state == .connected {
                    pendingPointer = nil
                    out.add(code.seal(p), maxLength: host.maximumUpdateValueLength)
                } else {
                    guard state == .connected, let chunk = sync.nextChunk() else { return }
                    out.add(code.seal(chunk), maxLength: host.maximumUpdateValueLength)
                }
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
