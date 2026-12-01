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

    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var toHost: CBCharacteristic?
    @ObservationIgnored private var out = OutQueue()
    @ObservationIgnored private var joiner = PacketJoiner()
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    private static let codeKey = "remote.hostCode"

    override init() {
        super.init()
        sync.onReadyToSend = { [weak self] in self?.pump() }
        sync.mayRun = { [weak self] in !(self?.status.active ?? false) }
        if let data = UserDefaults.standard.data(forKey: Self.codeKey), let saved = try? JSONDecoder().decode(PairingCode.self, from: data) {
            code = saved
        }
    }

    func attach(_ store: LibraryStore) { sync.attach(store) }

    /// Start (or resume) looking for the paired host. Asks for Bluetooth permission the first time.
    func start() {
        if manager == nil { manager = CBCentralManager(delegate: self, queue: .main) } else { scan() }
    }

    func stop() {
        disconnect()
        manager = nil
        state = code == nil ? .unpaired : .searching
    }

    /// Pair with the code from a QR code. Returns false if it isn't a DashCards code.
    @discardableResult
    func pair(text: String) -> Bool {
        guard let c = PairingCode(text: text) else { return false }
        guard c != code else { return true }
        linkLog.info("phone: paired with a new code")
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

    /// One frame's reads. Dropped if anything else is waiting to go: the next frame is a few tens of ms away.
    func send(_ reads: [(card: Int, answer: Int)], fps: Double) {
        guard state == .connected, out.isEmpty, let peripheral, peripheral.canSendWriteWithoutResponse else { return }
        let msg = CameraMessage.frame(reads: reads.prefix(80).map { CardRead(card: $0.card, answer: $0.answer) }, fps: Int(fps.rounded()))
        enqueue(msg.encoded())
    }

    private func enqueue(_ plain: Data) {
        guard let code, let peripheral else { return }
        out.add(code.seal(plain), maxLength: peripheral.maximumWriteValueLength(for: .withoutResponse))
        pump()
    }

    /// Send queued packets until the link is full; then sync chunks if there's room.
    private func pump() {
        guard let peripheral, let toHost, let code, peripheral.state == .connected else { return }
        while peripheral.canSendWriteWithoutResponse {
            if out.isEmpty {
                guard state == .connected, let chunk = sync.nextChunk() else { return }
                out.add(code.seal(chunk), maxLength: peripheral.maximumWriteValueLength(for: .withoutResponse))
            }
            guard let packet = out.first else { return }
            peripheral.writeValue(packet, for: toHost, type: .withoutResponse)
            out.pop()
        }
    }

    private func disconnect() {
        watchdog?.cancel()
        sync.didDisconnect()
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
        manager?.stopScan()
        peripheral = nil
        toHost = nil
        out.clear()
        joiner.reset()
        status = HostStatus()
    }

    private func scan() {
        guard let manager, manager.state == .poweredOn, let code, peripheral == nil else { return }
        state = .searching
        detail = "Looking for the Mac or iPad"
        manager.scanForPeripherals(withServices: [CBUUID(nsuuid: code.service)])
    }

    /// If connecting stalls, start over rather than wait forever.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.state == .connecting else { return }
            linkLog.error("phone: connecting stalled at '\(self.detail, privacy: .public)'; retrying")
            let stalled = self.detail
            self.disconnect()
            self.state = .searching
            self.scan()
            self.detail = "Retrying (stalled: \(stalled.lowercased()))"
        }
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

extension RemoteCameraClient: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            linkLog.info("phone: bluetooth state \(central.state.rawValue, privacy: .public)")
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
            step("Found it (signal \(RSSI)); connecting")
            startWatchdog()
            central.connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard let code else { return }
            step("Connected; finding the DashCards service")
            peripheral.discoverServices([CBUUID(nsuuid: code.service)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            linkLog.error("phone: failed to connect: \(error?.localizedDescription ?? "", privacy: .public)")
            lost()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            linkLog.info("phone: disconnected: \(error?.localizedDescription ?? "", privacy: .public)")
            lost()
        }
    }

    private func lost() {
        watchdog?.cancel()
        sync.didDisconnect()
        peripheral = nil
        toHost = nil
        out.clear()
        joiner.reset()
        status = HostStatus()
        onStatus?(status)
        state = code == nil ? .unpaired : .searching
        scan()
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first else {
                step("The Mac or iPad isn't offering DashCards (\(error?.localizedDescription ?? "no service"))")
                manager?.cancelPeripheralConnection(peripheral)
                return
            }
            step("Found the service; finding its parts")
            peripheral.discoverCharacteristics([RemoteCameraHost.toHostUUID, RemoteCameraHost.toCameraUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let chars = service.characteristics ?? []
            guard let toHost = chars.first(where: { $0.uuid == RemoteCameraHost.toHostUUID }),
                  let toCamera = chars.first(where: { $0.uuid == RemoteCameraHost.toCameraUUID }) else {
                step("The service is missing parts (\(error?.localizedDescription ?? "")); retrying")
                manager?.cancelPeripheralConnection(peripheral)
                return
            }
            self.toHost = toHost
            step("Saying hello (packets up to \(peripheral.maximumWriteValueLength(for: .withoutResponse)) bytes)")
            peripheral.setNotifyValue(true, for: toCamera)
            enqueue(CameraMessage.hello(name: Self.deviceName).encoded())
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error { step("Couldn't listen to the Mac or iPad: \(error.localizedDescription)") } else if state == .connecting { step("Listening; waiting for the Mac or iPad to accept") }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let v = characteristic.value, let whole = joiner.receive(v) else { return }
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
                watchdog?.cancel()
                state = .connected
                step("Connected")
                sync.didConnect()
            }
            if wasActive && !s.active { pump() } // syncing waits while a question is open
            onStatus?(s)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated { pump() }
    }
}
