import CoreBluetooth
import Foundation
import Observation
import DashCardsCore

/// The Mac or iPad side of the phone camera link. It advertises a Bluetooth
/// service, accepts reads from a phone whose messages are sealed with the
/// pairing key, and keeps that phone told about the roster and which cards have counted.
@MainActor @Observable
final class RemoteCameraHost: NSObject {
    enum State: Equatable {
        case off
        case unavailable(String)
        case waiting
        case connected(name: String)
    }

    static let toHostUUID = CBUUID(string: "6A4E0001-0D5C-4B8E-9E43-6C1B7E7C0D01")
    static let toCameraUUID = CBUUID(string: "6A4E0002-0D5C-4B8E-9E43-6C1B7E7C0D01")

    private(set) var state: State = .off
    private(set) var code: PairingCode
    /// Last frame from the phone.
    private(set) var cardsInView = 0
    private(set) var fps = 0
    private(set) var lastFrameAt: Date?

    /// Reads from the phone, timed on arrival (SessionController.now() clock).
    var onReads: (([(card: Int, answer: Int)], Double) -> Void)?
    /// Courses, quizzes and results sync with the phone while it's connected.
    let sync = SyncLink()

    private var manager: CBPeripheralManager?
    private var toCamera: CBMutableCharacteristic?
    private var camera: CBCentral?
    private var subscribers = [CBCentral]()
    private var status = HostStatus()
    private var pendingStatus = false

    private static let codeKey = "remote.pairingCode"

    override init() {
        if let data = UserDefaults.standard.data(forKey: Self.codeKey), let saved = try? JSONDecoder().decode(PairingCode.self, from: data) {
            code = saved
        } else {
            code = .random()
        }
        super.init()
        save()
        sync.sendChunk = { [weak self] chunk in
            guard let self, let manager = self.manager, let toCamera = self.toCamera, let camera = self.camera else { return false }
            return manager.updateValue(self.code.seal(chunk), for: toCamera, onSubscribedCentrals: [camera])
        }
        sync.maxChunk = { [weak self] in (self?.camera?.maximumUpdateValueLength ?? 182) - 28 }
        sync.mayRun = { [weak self] in !(self?.status.active ?? false) }
    }

    func attach(_ store: LibraryStore) { sync.attach(store) }

    var isConnected: Bool { if case .connected = state { true } else { false } }

    /// Start advertising. Asks for Bluetooth permission the first time.
    func start() {
        guard manager == nil else { return }
        manager = CBPeripheralManager(delegate: self, queue: .main)
    }

    func stop() {
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        camera = nil
        subscribers = []
        state = .off
        sync.didDisconnect()
    }

    /// A new code: phones paired with the old one can no longer connect.
    func newCode() {
        code = .random()
        save()
        if manager != nil {
            stop()
            start()
        }
    }

    /// What the phone should know. Sent only when something changed.
    func update(roster: Set<Int>, active: Bool, counted: Set<Int>) {
        var s = status
        s.roster = roster.sorted()
        s.active = active
        s.counted = counted
        s.answered = counted.count
        s.expected = roster.count
        guard s != status else { return }
        status = s
        sendStatus()
        if !s.active { sync.pump() } // syncing waits while a question is open
    }

    private func save() {
        if let data = try? JSONEncoder().encode(code) { UserDefaults.standard.set(data, forKey: Self.codeKey) }
    }

    private func publishService() {
        guard let manager else { return }
        manager.removeAllServices()
        let toHost = CBMutableCharacteristic(type: Self.toHostUUID, properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable])
        let toCamera = CBMutableCharacteristic(type: Self.toCameraUUID, properties: [.notify, .read], value: nil, permissions: [.readable])
        let service = CBMutableService(type: CBUUID(nsuuid: code.service), primary: true)
        service.characteristics = [toHost, toCamera]
        self.toCamera = toCamera
        manager.add(service)
    }

    private func sendStatus() {
        guard let manager, let toCamera, let camera, subscribers.contains(where: { $0.identifier == camera.identifier }) else { return }
        var s = status
        s.accepted = true
        if !manager.updateValue(code.seal(s.encoded()), for: toCamera, onSubscribedCentrals: [camera]) {
            pendingStatus = true // resent from peripheralManagerIsReady
        }
    }

    private func handle(_ data: Data, from central: CBCentral) {
        // Anything not sealed with this code's key is ignored.
        guard let plain = code.open(data) else { return }
        if SyncChunker.isChunk(plain) {
            if central.identifier == camera?.identifier { sync.receive(plain) }
            return
        }
        guard let msg = CameraMessage(plain) else { return }
        switch msg {
        case let .hello(name):
            camera = central
            state = .connected(name: name.isEmpty ? "Phone" : name)
            sendStatus()
            sync.didConnect()
        case let .frame(reads, fps):
            guard central.identifier == camera?.identifier else { return }
            self.fps = fps
            cardsInView = reads.count
            lastFrameAt = Date()
            onReads?(reads.map { (card: $0.card, answer: $0.answer) }, SessionController.now())
        }
    }
}

extension RemoteCameraHost: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            switch peripheral.state {
            case .poweredOn:
                state = .waiting
                publishService()
            case .unauthorized:
                state = .unavailable("Bluetooth is off for DashCards. Turn it on in System Settings → Privacy & Security → Bluetooth.")
            case .unsupported:
                state = .unavailable("This device can't host a phone camera over Bluetooth.")
            case .poweredOff:
                state = .unavailable("Bluetooth is turned off.")
            default:
                state = .off
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                state = .unavailable("Bluetooth error: \(error.localizedDescription)")
                return
            }
            peripheral.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [service.uuid],
                CBAdvertisementDataLocalNameKey: "DashCards",
            ])
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            subscribers.append(central)
            if central.identifier == camera?.identifier { sendStatus() }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            subscribers.removeAll { $0.identifier == central.identifier }
            // Unsubscribing is how a disconnect shows up on this side.
            if central.identifier == camera?.identifier {
                camera = nil
                cardsInView = 0
                fps = 0
                state = .waiting
                sync.didDisconnect()
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        MainActor.assumeIsolated {
            for r in requests {
                if let v = r.value { handle(v, from: r.central) }
            }
            // Writes with a response need one answer for the whole batch.
            if let first = requests.first { peripheral.respond(to: first, withResult: .success) }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        MainActor.assumeIsolated {
            var s = status
            s.accepted = request.central.identifier == camera?.identifier
            request.value = code.seal(s.encoded())
            peripheral.respond(to: request, withResult: .success)
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            if pendingStatus {
                pendingStatus = false
                sendStatus()
            }
            sync.pump()
        }
    }
}
