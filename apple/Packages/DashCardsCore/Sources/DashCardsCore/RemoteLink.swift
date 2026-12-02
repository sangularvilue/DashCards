// The Bluetooth link between a phone acting as the camera and the device
// running the session (a Mac or an iPad). Video never crosses it: the phone
// reads the cards itself and sends only card numbers and answers. The host
// sends card numbers, not the roster's names; the one name that crosses is
// the student the teacher is calling on (first name or nickname), for the
// phone's teacher view, and only while it's showing.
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
    /// Suggest someone (else) to call on. Sent only to hosts whose status has a teacher view that offers it.
    case callOn = 4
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
    /// A compact teacher's view of the question, for a phone used as camera and clicker.
    /// nil from hosts that don't send one (older versions): the phone shows only the camera.
    public var teacher: TeacherView?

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
        // Added later, at the end: older phones stop reading after the caption.
        if let teacher { d.append(contentsOf: teacher.encoded()) }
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
        if i < b.count { teacher = TeacherView(b[i...]) }
    }
}

/// What a phone shows the teacher beside its camera (host → phone, inside HostStatus).
/// Small: counts as bytes, short texts.
public struct TeacherView: Equatable, Sendable {
    public enum Phase: UInt8, Sendable {
        case ready = 1, open, locked, revealed, scores, slide
    }
    public var phase: Phase
    /// Question number (from 1) and how many; 0 when there's no question (a slide).
    public var number: Int
    public var total: Int
    /// Card letter shown for each option, in the order shown (0 = A … 3 = D).
    public var letters: [Int]
    /// Answers per option, in the same order. Empty until answers are locked.
    public var counts: [Int]
    /// The right option's place in `letters`, once revealed.
    public var key: Int?
    /// The host can suggest someone to call on (the question is locked and the phone may ask).
    public var canCallOn: Bool
    /// The student suggested to explain, first name or nickname; empty = none.
    public var callOn: String
    /// Their answer's place in `letters`.
    public var callOnAnswer: Int?
    /// Why them ("Got it right"), or why nobody ("Nobody changed their answer.").
    public var callOnNote: String

    public init(phase: Phase, number: Int = 0, total: Int = 0, letters: [Int] = [], counts: [Int] = [], key: Int? = nil,
                canCallOn: Bool = false, callOn: String = "", callOnAnswer: Int? = nil, callOnNote: String = "") {
        self.phase = phase
        self.number = number
        self.total = total
        self.letters = letters
        self.counts = counts
        self.key = key
        self.canCallOn = canCallOn
        self.callOn = callOn
        self.callOnAnswer = callOnAnswer
        self.callOnNote = callOnNote
    }

    /// Marks the block, so a later addition after it can be told apart.
    static let marker: UInt8 = 0x54 // "T"

    func encoded() -> Data {
        var d = Data([Self.marker, phase.rawValue, UInt8(clamping: number), UInt8(clamping: total), canCallOn ? 1 : 0])
        let n = min(4, letters.count)
        d.append(UInt8(n))
        for k in 0..<n {
            d.append(UInt8(clamping: letters[k]))
            d.append(UInt8(clamping: counts.indices.contains(k) ? counts[k] : 0))
        }
        d.append(UInt8(counts.isEmpty ? 0 : 1))
        d.append(key.map { UInt8(clamping: $0) } ?? 255)
        d.append(callOnAnswer.map { UInt8(clamping: $0) } ?? 255)
        for text in [callOn, callOnNote] {
            // Cut on a character boundary so the text never ends in half a letter.
            var t = text
            while t.utf8.count > 60 { t.removeLast() }
            d.append(UInt8(t.utf8.count))
            d.append(contentsOf: Array(t.utf8))
        }
        return d
    }

    init?<B: Collection>(_ bytes: B) where B.Element == UInt8 {
        let b = Array(bytes)
        guard b.count >= 6, b[0] == Self.marker, let p = Phase(rawValue: b[1]) else { return nil }
        let n = Int(b[5])
        guard n <= 4, b.count >= 6 + 2 * n + 3 else { return nil }
        phase = p
        number = Int(b[2])
        total = Int(b[3])
        canCallOn = b[4] & 1 != 0
        letters = (0..<n).map { Int(b[6 + 2 * $0]) }
        let hasCounts = b[6 + 2 * n] == 1
        counts = hasCounts ? (0..<n).map { Int(b[7 + 2 * $0]) } : []
        key = b[7 + 2 * n] == 255 ? nil : Int(b[7 + 2 * n])
        callOnAnswer = b[8 + 2 * n] == 255 ? nil : Int(b[8 + 2 * n])
        var i = 9 + 2 * n
        var texts = [String]()
        for _ in 0..<2 {
            guard i < b.count, i + 1 + Int(b[i]) <= b.count else { texts.append(""); continue }
            texts.append(String(decoding: b[(i + 1)..<(i + 1 + Int(b[i]))], as: UTF8.self))
            i += 1 + Int(b[i])
        }
        callOn = texts[0]
        callOnNote = texts[1]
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
