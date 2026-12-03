import CoreBluetooth
import Foundation
import Observation
import DashCardsCore

/// The Mac or iPad side of the phone camera link. The phone advertises the
/// service named in this device's QR code; this side finds it and connects
/// (the Bluetooth central). A phone counts only once its hello opens with
/// the pairing key. Then this side keeps it told about the roster and which
/// cards have counted.
@MainActor @Observable
final class RemoteCameraHost: NSObject {
    enum State: Equatable {
        case off
        case unavailable(String)
        case waiting
        case connected(name: String)
    }

    /// Phone → host: hello, frames, sync chunks (notifications).
    static let toHostUUID = CBUUID(string: "6A4E0001-0D5C-4B8E-9E43-6C1B7E7C0D01")
    /// Host → phone: status, sync chunks (writes).
    static let toCameraUUID = CBUUID(string: "6A4E0002-0D5C-4B8E-9E43-6C1B7E7C0D01")

    private(set) var state: State = .off
    private(set) var code: PairingCode
    /// Last frame from the phone.
    private(set) var cardsInView = 0
    private(set) var fps = 0
    private(set) var lastFrameAt: Date?

    /// Reads from the phone, timed on arrival (SessionController.now() clock).
    @ObservationIgnored var onReads: (([(card: Int, answer: Int)], Double) -> Void)?
    /// The teacher pressed a button on the phone.
    @ObservationIgnored var onControl: ((RemoteControl) -> Void)?
    /// Courses, quizzes and results sync with the phone while it's connected.
    let sync = SyncLink()

    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var phone: CBPeripheral?
    @ObservationIgnored private var toCamera: CBCharacteristic?
    @ObservationIgnored private var status = HostStatus()
    @ObservationIgnored private var out = OutQueue()
    @ObservationIgnored private var joiner = PacketJoiner()
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    private static let codeKey = "remote.pairingCode"
    private static let pairedKey = "remote.pairedPhone"

    /// The last phone that connected with this code: while it's away, it's "reconnecting"
    /// rather than "not paired". Forgotten with a new code.
    private(set) var pairedPhone: String? = UserDefaults.standard.string(forKey: RemoteCameraHost.pairedKey) {
        didSet { UserDefaults.standard.set(pairedPhone, forKey: Self.pairedKey) }
    }

    /// The phone's state in three words: connected, reconnecting, or not paired.
    enum Link: Equatable { case connected(String), reconnecting(String), notPaired, unavailable(String) }
    var link: Link {
        switch state {
        case .connected(let name): .connected(name)
        case .unavailable(let why): .unavailable(why)
        case .off, .waiting: pairedPhone.map { .reconnecting($0) } ?? .notPaired
        }
    }

    override init() {
        if let data = UserDefaults.standard.data(forKey: Self.codeKey), let saved = try? JSONDecoder().decode(PairingCode.self, from: data) {
            code = saved
        } else {
            code = .random()
        }
        super.init()
        save()
        sync.onReadyToSend = { [weak self] in self?.pump() }
        // Syncing waits while a question is open, and while the phone's laser dot shows (its
        // writes would share the link's time with the pointer's updates).
        sync.mayRun = { [weak self] in !(self?.status.active ?? false) && !ProjectorOverlayFeed.shared.laserLive }
        ProjectorOverlayFeed.shared.onBlankChanged = { [weak self] in self?.sendStatus() }
        ProjectorOverlayFeed.shared.onLaserGone = { [weak self] in self?.pump() }
    }

    func attach(_ store: LibraryStore) { sync.attach(store) }

    var isConnected: Bool { if case .connected = state { true } else { false } }

    /// Start looking for the phone. Asks for Bluetooth permission the first time.
    func start() {
        guard manager == nil else { return }
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        dropPhone()
        manager?.stopScan()
        manager = nil
        state = .off
    }

    /// A new code: phones paired with the old one can no longer connect.
    func newCode() {
        code = .random()
        save()
        pairedPhone = nil
        if manager != nil {
            stop()
            start()
        }
    }

    /// What the phone should know. Sent only when something changed.
    func update(roster: Set<Int>, active: Bool, counted: Set<Int>, button: String, caption: String, inSession: Bool, canGoBack: Bool = false,
                answered: Int? = nil, teacher: TeacherView? = nil, companion: CompanionInfo? = nil) {
        var s = status
        s.canGoBack = canGoBack
        s.teacher = teacher
        s.companion = companion
        s.button = button
        s.caption = caption
        s.inSession = inSession
        s.roster = roster.sorted()
        s.active = active
        s.counted = counted
        s.answered = answered ?? counted.count
        s.expected = roster.count
        guard s != status else { return }
        let ended = status.inSession && !s.inSession
        status = s
        if ended, ProjectorOverlayFeed.shared.blanked {
            // A session ended: the projector comes back if the phone had blanked it (and the phone hears).
            ProjectorOverlayFeed.shared.setBlanked(false)
        } else {
            sendStatus()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(code) { UserDefaults.standard.set(data, forKey: Self.codeKey) }
    }

    private func scan() {
        guard let manager, manager.state == .poweredOn, phone == nil else { return }
        state = .waiting
        manager.scanForPeripherals(withServices: [CBUUID(nsuuid: code.service)])
        linkLog.info("host: scanning for the phone")
    }

    private func sendStatus() {
        guard isConnected else { return }
        var s = status
        s.accepted = true
        // What the phone may do here (older phones skip this block), and whether the projector is black.
        var c = s.companion ?? CompanionInfo()
        c.features = [.pointer, .blank]
        c.blanked = ProjectorOverlayFeed.shared.blanked
        s.companion = c
        enqueue(s.encoded())
    }

    private func enqueue(_ plain: Data) {
        guard let phone else { return }
        out.add(code.seal(plain), maxLength: phone.maximumWriteValueLength(for: .withoutResponse))
        pump()
    }

    /// Send queued packets until the link is full; then sync chunks if there's room.
    private func pump() {
        guard let phone, let toCamera, phone.state == .connected else { return }
        while phone.canSendWriteWithoutResponse {
            if out.isEmpty {
                guard isConnected, let chunk = sync.nextChunk() else { return }
                out.add(code.seal(chunk), maxLength: phone.maximumWriteValueLength(for: .withoutResponse))
            }
            guard let packet = out.first else { return }
            phone.writeValue(packet, for: toCamera, type: .withoutResponse)
            out.pop()
        }
    }

    /// Drops the current link (if any) and looks for the phone again: for a link that has gone quiet.
    func reconnect() {
        if let phone { manager?.cancelPeripheralConnection(phone) }
        dropPhone()
        scan()
    }

    private func dropPhone() {
        watchdog?.cancel()
        if let phone { manager?.cancelPeripheralConnection(phone) }
        phone = nil
        toCamera = nil
        joiner.reset()
        out.clear()
        cardsInView = 0
        fps = 0
        sync.didDisconnect()
        // No phone, no pointer, and never a projector left black with no way back from the phone.
        ProjectorOverlayFeed.shared.reset()
    }

    private func handle(_ packet: Data) {
        guard let whole = joiner.receive(packet) else { return }
        // Anything not sealed with this code's key is ignored.
        guard let plain = code.open(whole) else {
            linkLog.error("host: message that doesn't open with this code (\(whole.count, privacy: .public) bytes)")
            return
        }
        if SyncChunker.isChunk(plain) {
            if isConnected { sync.receive(plain) }
            return
        }
        guard let msg = CameraMessage(plain) else { return }
        switch msg {
        case let .hello(name):
            linkLog.info("host: hello from \(name, privacy: .public)")
            watchdog?.cancel()
            state = .connected(name: name.isEmpty ? "Phone" : name)
            pairedPhone = name.isEmpty ? "Phone" : name
            sendStatus()
            sync.didConnect()
        case let .frame(reads, fps):
            guard isConnected else { return }
            self.fps = fps
            cardsInView = reads.count
            lastFrameAt = Date()
            onReads?(reads.map { (card: $0.card, answer: $0.answer) }, SessionController.now())
        case let .control(c):
            guard isConnected else { return }
            linkLog.info("host: control \(c.rawValue, privacy: .public) from the phone")
            switch c {
            case .blankOn: ProjectorOverlayFeed.shared.setBlanked(true) // tells the phone back
            case .blankOff: ProjectorOverlayFeed.shared.setBlanked(false)
            default: onControl?(c)
            }
        case let .pointer(p):
            guard isConnected else { return }
            ProjectorOverlayFeed.shared.point(p)
        }
    }
}

extension RemoteCameraHost: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            linkLog.info("host: bluetooth state \(central.state.rawValue, privacy: .public)")
            switch central.state {
            case .poweredOn:
                scan()
            case .unauthorized:
                state = .unavailable("Bluetooth is off for DashCards. Turn it on in System Settings → Privacy & Security → Bluetooth.")
            case .unsupported:
                state = .unavailable("This device can't use a phone camera over Bluetooth.")
            case .poweredOff:
                state = .unavailable("Bluetooth is turned off.")
            default:
                state = .off
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard phone == nil else { return }
            linkLog.info("host: found the phone (signal \(RSSI.intValue, privacy: .public)); connecting")
            central.stopScan()
            phone = peripheral
            peripheral.delegate = self
            central.connect(peripheral)
            watchdog?.cancel()
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled, let self, !self.isConnected else { return }
                linkLog.error("host: connecting stalled; retrying")
                self.dropPhone()
                self.scan()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            linkLog.info("host: connected; finding the service")
            peripheral.discoverServices([CBUUID(nsuuid: code.service)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            linkLog.error("host: failed to connect: \(error?.localizedDescription ?? "", privacy: .public)")
            dropPhone()
            scan()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            linkLog.info("host: phone disconnected: \(error?.localizedDescription ?? "", privacy: .public)")
            dropPhone()
            scan()
        }
    }

    /// The phone rebuilt its DashCards service (its app restarted the link, or it scanned the code again).
    /// The old connection is now a dead end that never reports a disconnect, so drop it and look again.
    nonisolated func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        MainActor.assumeIsolated {
            guard invalidatedServices.contains(where: { $0.uuid == CBUUID(nsuuid: code.service) }) else { return }
            linkLog.info("host: the phone restarted its link; reconnecting")
            reconnect()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first else {
                linkLog.error("host: phone has no DashCards service")
                manager?.cancelPeripheralConnection(peripheral)
                return
            }
            peripheral.discoverCharacteristics([Self.toHostUUID, Self.toCameraUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let chars = service.characteristics ?? []
            guard let toHost = chars.first(where: { $0.uuid == Self.toHostUUID }),
                  let toCamera = chars.first(where: { $0.uuid == Self.toCameraUUID }) else {
                linkLog.error("host: phone's service is missing parts")
                manager?.cancelPeripheralConnection(peripheral)
                return
            }
            self.toCamera = toCamera
            linkLog.info("host: listening to the phone (packets up to \(peripheral.maximumWriteValueLength(for: .withoutResponse), privacy: .public) bytes)")
            // Subscribing makes the phone send its hello.
            peripheral.setNotifyValue(true, for: toHost)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let v = characteristic.value { handle(v) }
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated { pump() }
    }
}
