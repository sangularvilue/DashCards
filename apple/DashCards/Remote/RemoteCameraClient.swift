import CoreBluetooth
import Foundation
import Observation
import DashCardsCore
#if os(iOS)
import UIKit
#endif

/// The phone side of the camera link: finds the host from a pairing code,
/// connects, and sends each frame's card reads. It remembers the last code,
/// so the next time it reconnects on its own.
@MainActor @Observable
final class RemoteCameraClient: NSObject {
    enum State: Equatable {
        /// No code yet: look for a QR code.
        case unpaired
        case unavailable(String)
        /// Have a code; looking for the host nearby.
        case searching
        case connecting
        /// Connected and the host accepted the key.
        case connected
    }

    private(set) var state: State = .unpaired
    private(set) var code: PairingCode?
    /// Latest word from the host.
    private(set) var status = HostStatus()
    /// Host sends a new status: apply it to the camera.
    var onStatus: ((HostStatus) -> Void)?
    /// Courses, quizzes and results sync with the host while connected.
    let sync = SyncLink()

    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var toHost: CBCharacteristic?
    private static let codeKey = "remote.hostCode"

    override init() {
        super.init()
        sync.sendChunk = { [weak self] chunk in
            guard let self, let peripheral = self.peripheral, let toHost = self.toHost, let code = self.code,
                  peripheral.canSendWriteWithoutResponse else { return false }
            peripheral.writeValue(code.seal(chunk), for: toHost, type: .withoutResponse)
            return true
        }
        sync.maxChunk = { [weak self] in (self?.peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 182) - 28 }
        sync.mayRun = { [weak self] in !(self?.status.active ?? false) }
        if let data = UserDefaults.standard.data(forKey: Self.codeKey), let saved = try? JSONDecoder().decode(PairingCode.self, from: data) {
            code = saved
        }
    }

    /// Start (or resume) looking for the paired host. Asks for Bluetooth permission the first time.
    func start() {
        if manager == nil { manager = CBCentralManager(delegate: self, queue: .main) } else { scan() }
    }

    func attach(_ store: LibraryStore) { sync.attach(store) }

    func stop() {
        sync.didDisconnect()
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
        manager?.stopScan()
        manager = nil
        peripheral = nil
        toHost = nil
        status = HostStatus()
        state = code == nil ? .unpaired : .searching
    }

    /// Pair with the code from a QR code. Returns false if it isn't a DashCards code.
    @discardableResult
    func pair(text: String) -> Bool {
        guard let c = PairingCode(text: text) else { return false }
        guard c != code else { return true }
        disconnect()
        code = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: Self.codeKey) }
        start()
        scan()
        return true
    }

    /// Forget the host; the next QR code pairs again.
    func forget() {
        disconnect()
        code = nil
        UserDefaults.standard.removeObject(forKey: Self.codeKey)
        state = .unpaired
    }

    /// One frame's reads. Dropped if the link is busy: the next frame is a few tens of ms away.
    func send(_ reads: [(card: Int, answer: Int)], fps: Double) {
        guard state == .connected, let peripheral, let toHost, peripheral.canSendWriteWithoutResponse else { return }
        guard let code else { return }
        let room = max(0, (peripheral.maximumWriteValueLength(for: .withoutResponse) - 3 - 28) / 2)
        let msg = CameraMessage.frame(reads: reads.prefix(room).map { CardRead(card: $0.card, answer: $0.answer) }, fps: Int(fps.rounded()))
        peripheral.writeValue(code.seal(msg.encoded()), for: toHost, type: .withoutResponse)
    }

    private func disconnect() {
        sync.didDisconnect()
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
        manager?.stopScan()
        peripheral = nil
        toHost = nil
        status = HostStatus()
    }

    private func scan() {
        guard let manager, manager.state == .poweredOn, let code, peripheral == nil else { return }
        state = .searching
        manager.scanForPeripherals(withServices: [CBUUID(nsuuid: code.service)])
    }

    private static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }
}

extension RemoteCameraClient: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                state = code == nil ? .unpaired : .searching
                scan()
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

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard self.peripheral == nil else { return }
            central.stopScan()
            self.peripheral = peripheral
            peripheral.delegate = self
            state = .connecting
            central.connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard let code else { return }
            peripheral.discoverServices([CBUUID(nsuuid: code.service)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost() }
    }

    private func lost() {
        sync.didDisconnect()
        peripheral = nil
        toHost = nil
        status = HostStatus()
        onStatus?(status)
        state = .searching
        scan()
        if code == nil { state = .unpaired }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first else { manager?.cancelPeripheralConnection(peripheral); return }
            peripheral.discoverCharacteristics([RemoteCameraHost.toHostUUID, RemoteCameraHost.toCameraUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let chars = service.characteristics ?? []
            guard let toHost = chars.first(where: { $0.uuid == RemoteCameraHost.toHostUUID }),
                  let toCamera = chars.first(where: { $0.uuid == RemoteCameraHost.toCameraUUID }), let code else {
                manager?.cancelPeripheralConnection(peripheral)
                return
            }
            self.toHost = toHost
            peripheral.setNotifyValue(true, for: toCamera)
            peripheral.writeValue(code.seal(CameraMessage.hello(name: Self.deviceName).encoded()), for: toHost, type: .withResponse)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let v = characteristic.value, let plain = code?.open(v) else { return }
            if SyncChunker.isChunk(plain) {
                sync.receive(plain)
                return
            }
            guard let s = HostStatus(plain), s.accepted || state != .connected else { return }
            let wasActive = status.active
            status = s
            if s.accepted && state != .connected {
                state = .connected
                sync.didConnect()
            }
            if wasActive && !s.active { sync.pump() } // syncing waits while a question is open
            onStatus?(s)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated { sync.pump() }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        // Ask once in case the host's first status arrived before notifications were on.
        MainActor.assumeIsolated { peripheral.readValue(for: characteristic) }
    }
}
