// The Bluetooth link between a phone acting as the camera and the device
// running the session (a Mac or an iPad). Video never crosses it: the phone
// reads the cards itself and sends only card numbers and answers. Names
// never cross it either; the host sends card numbers only.
//
// Pairing: the host shows a QR code holding a Bluetooth service ID and a
// secret key. The phone pairs with the first one it sees and finds the host
// by the service ID. Every message both ways is sealed with the key
// (ChaChaPoly), so a nearby device can neither read answers nor send fake ones.

import CryptoKit
import Foundation

public struct PairingCode: Equatable, Codable, Sendable {
    /// The host advertises this Bluetooth service; it is different for every host.
    public var service: UUID
    /// 256-bit key that seals every message, so only a phone that saw the code can take part.
    public var key: Data

    public init(service: UUID, key: Data) {
        self.service = service
        self.key = key
    }

    public static func random() -> PairingCode {
        PairingCode(service: UUID(), key: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static let prefix = "dashcards:pair:"

    /// What the QR code holds.
    public var text: String {
        let k = key.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return Self.prefix + service.uuidString + ":" + k
    }

    public init?(text: String) {
        guard text.hasPrefix(Self.prefix) else { return nil }
        let parts = text.dropFirst(Self.prefix.count).split(separator: ":")
        guard parts.count == 2, let s = UUID(uuidString: String(parts[0])) else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let k = Data(base64Encoded: b64), k.count == 32 else { return nil }
        service = s
        key = k
    }

    /// Encrypt and authenticate a message (adds 28 bytes).
    public func seal(_ plain: Data) -> Data {
        // A fresh random nonce per message; sealing only fails for a bad key size, which `init` rules out.
        (try? ChaChaPoly.seal(plain, using: SymmetricKey(data: key)).combined) ?? Data()
    }

    /// nil if the message wasn't sealed with this code's key or was altered.
    public func open(_ sealed: Data) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed) else { return nil }
        return try? ChaChaPoly.open(box, using: SymmetricKey(data: key))
    }
}

/// Phone → host.
public enum CameraMessage: Equatable, Sendable {
    /// First message after connecting. Being able to seal it proves the phone saw the code.
    case hello(name: String)
    /// One camera frame's reads, plus how the camera is doing.
    case frame(reads: [CardRead], fps: Int)
    /// The teacher pressed a button on the phone.
    case control(RemoteControl)

    public func encoded() -> Data {
        var d = Data()
        switch self {
        case let .hello(name):
            d.append(1)
            d.append(contentsOf: Array(name.utf8.prefix(60)))
        case let .frame(reads, fps):
            d.append(2)
            d.append(UInt8(clamping: fps))
            let rs = reads.prefix(80)
            d.append(UInt8(rs.count))
            for r in rs {
                d.append(UInt8(clamping: r.card))
                d.append(UInt8(clamping: r.answer))
            }
        case let .control(c):
            d.append(3)
            d.append(c.rawValue)
        }
        return d
    }

    public init?(_ data: Data) {
        let b = [UInt8](data)
        guard let type = b.first else { return nil }
        switch type {
        case 1:
            self = .hello(name: String(decoding: b[1...], as: UTF8.self))
        case 2:
            guard b.count >= 3, b.count >= 3 + 2 * Int(b[2]) else { return nil }
            let reads = (0..<Int(b[2])).compactMap { i -> CardRead? in
                let card = Int(b[3 + 2 * i]), answer = Int(b[4 + 2 * i])
                return card >= 1 && answer < 4 ? CardRead(card: card, answer: answer) : nil
            }
            self = .frame(reads: reads, fps: Int(b[1]))
        case 3:
            guard b.count >= 2, let c = RemoteControl(rawValue: b[1]) else { return nil }
            self = .control(c)
        default:
            return nil
        }
    }
}

public enum RemoteControl: UInt8, Sendable {
    /// The big button: start the session, or go to its next step.
    case advance = 1
    case endSession = 2
    /// Back one step (in a lesson). Sent only to hosts that say they can go back.
    case back = 3
}

public struct CardRead: Equatable, Sendable {
    public var card: Int
    public var answer: Int
    public init(card: Int, answer: Int) {
        self.card = card
        self.answer = answer
    }
}

/// Host → phone: what the phone needs to read well and to show the person holding it.
public struct HostStatus: Equatable, Sendable {
    /// The host accepted this phone as its camera. Until then nothing else is meaningful.
    public var accepted: Bool
    /// A question is open: read every frame.
    public var active: Bool
    /// Cards to look for (the class roster). Empty = any card.
    public var roster: [Int]
    /// Cards whose answer has counted for the open question, so the phone can show who still needs a look.
    public var counted: Set<Int>
    public var answered: Int
    public var expected: Int
    /// What the big button on the phone does next ("Start", "Lock answers"…); empty = no button.
    public var button: String
    /// One line about where the session is ("Question 2 of 8").
    public var caption: String
    /// A session is running on the host (so the phone can offer to end it).
    public var inSession: Bool
    /// The host can go back a step (a lesson): one volume button goes on, the other goes back.
    public var canGoBack = false

    public init(accepted: Bool = false, active: Bool = false, roster: [Int] = [], counted: Set<Int> = [], answered: Int = 0, expected: Int = 0,
                button: String = "", caption: String = "", inSession: Bool = false) {
        self.accepted = accepted
        self.active = active
        self.roster = roster
        self.counted = counted
        self.answered = answered
        self.expected = expected
        self.button = button
        self.caption = caption
        self.inSession = inSession
    }

    public init(accepted: Bool = false, active: Bool = false, roster: [Int] = [], counted: Set<Int> = [], answered: Int = 0, expected: Int = 0,
                button: String = "", caption: String = "", inSession: Bool = false, canGoBack: Bool) {
        self.init(accepted: accepted, active: active, roster: roster, counted: counted, answered: answered, expected: expected,
                  button: button, caption: caption, inSession: inSession)
        self.canGoBack = canGoBack
    }

    public func encoded() -> Data {
        var d = Data([1, (accepted ? 1 : 0) | (active ? 2 : 0) | (inSession ? 4 : 0) | (canGoBack ? 8 : 0), UInt8(clamping: answered), UInt8(clamping: expected)])
        var mask: UInt64 = 0
        for c in counted where (1...64).contains(c) { mask |= 1 << UInt64(c - 1) }
        withUnsafeBytes(of: mask.bigEndian) { d.append(contentsOf: $0) }
        let r = roster.filter { (1...255).contains($0) }.prefix(120)
        d.append(UInt8(r.count))
        d.append(contentsOf: r.map { UInt8($0) })
        for text in [button, caption] {
            let t = Array(text.utf8.prefix(100))
            d.append(UInt8(t.count))
            d.append(contentsOf: t)
        }
        return d
    }

    public init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 13, b[0] == 1, b.count >= 13 + Int(b[12]) else { return nil }
        accepted = b[1] & 1 != 0
        active = b[1] & 2 != 0
        inSession = b[1] & 4 != 0
        canGoBack = b[1] & 8 != 0
        answered = Int(b[2])
        expected = Int(b[3])
        let mask = b[4...11].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        counted = Set((1...64).filter { mask >> UInt64($0 - 1) & 1 == 1 })
        roster = b[13..<(13 + Int(b[12]))].map(Int.init)
        var i = 13 + Int(b[12])
        var texts = [String]()
        for _ in 0..<2 {
            guard i < b.count, i + 1 + Int(b[i]) <= b.count else { texts.append(""); continue }
            texts.append(String(decoding: b[(i + 1)..<(i + 1 + Int(b[i]))], as: UTF8.self))
            i += 1 + Int(b[i])
        }
        button = texts[0]
        caption = texts[1]
    }
}

/// Bluetooth packets can be as small as 20 bytes until the two sides agree on
/// more, so every sealed message is split into packets that fit:
/// [0x80 if more follow | 0][bytes]. Packets on one characteristic arrive in order.
public enum Packets {
    public static func split(_ message: Data, maxLength: Int) -> [Data] {
        let size = max(1, maxLength - 1)
        var out = [Data]()
        var i = message.startIndex
        repeat {
            let end = min(message.endIndex, i + size)
            out.append(Data([end < message.endIndex ? 0x80 : 0]) + message[i..<end])
            i = end
        } while i < message.endIndex
        return out
    }
}

public struct PacketJoiner: Sendable {
    private var partial = Data()
    /// Longest message accepted, to stop a confused sender using up memory.
    public var limit = 1 << 20

    public init() {}

    /// Feed one packet; returns a whole message after its last packet.
    public mutating func receive(_ packet: Data) -> Data? {
        guard let flag = packet.first else { return nil }
        partial.append(packet.dropFirst())
        if partial.count > limit { partial = Data(); return nil }
        if flag & 0x80 != 0 { return nil }
        defer { partial = Data() }
        return partial
    }

    public mutating func reset() { partial = Data() }
}
