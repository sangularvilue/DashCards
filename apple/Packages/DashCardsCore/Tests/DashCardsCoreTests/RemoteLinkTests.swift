import XCTest
@testable import DashCardsCore

final class RemoteLinkTests: XCTestCase {
    func testPairingCodeRoundTrip() {
        let code = PairingCode.random()
        XCTAssertEqual(PairingCode(text: code.text), code)
        XCTAssertNil(PairingCode(text: "https://example.com"))
        XCTAssertNil(PairingCode(text: "dashcards:pair:not-a-uuid:12"))
        XCTAssertNil(PairingCode(text: "dashcards:pair:\(UUID().uuidString):AAAA"))
        // Small enough for a QR code a phone reads from across a desk.
        XCTAssertLessThan(code.text.count, 100)
    }

    func testSealing() {
        let code = PairingCode.random(), other = PairingCode.random()
        let msg = CameraMessage.frame(reads: [CardRead(card: 3, answer: 2)], fps: 20).encoded()
        let sealed = code.seal(msg)
        XCTAssertEqual(sealed.count, msg.count + 28)
        XCTAssertEqual(code.open(sealed), msg)
        XCTAssertNil(other.open(sealed))
        var tampered = sealed
        tampered[14] ^= 1
        XCTAssertNil(code.open(tampered))
        XCTAssertNil(code.open(msg))
    }

    func testCameraMessages() {
        let hello = CameraMessage.hello(name: "Will’s iPhone")
        XCTAssertEqual(CameraMessage(hello.encoded()), hello)
        let frame = CameraMessage.frame(reads: [CardRead(card: 1, answer: 0), CardRead(card: 64, answer: 3)], fps: 24)
        XCTAssertEqual(CameraMessage(frame.encoded()), frame)
        XCTAssertEqual(CameraMessage(CameraMessage.frame(reads: [], fps: 0).encoded()), .frame(reads: [], fps: 0))
        // A frame of 40 cards fits in one Bluetooth packet.
        let many = CameraMessage.frame(reads: (1...40).map { CardRead(card: $0, answer: $0 % 4) }, fps: 30)
        XCTAssertLessThanOrEqual(many.encoded().count + 28, 182)
        XCTAssertEqual(CameraMessage(CameraMessage.control(.advance).encoded()), .control(.advance))
        XCTAssertEqual(CameraMessage(CameraMessage.control(.endSession).encoded()), .control(.endSession))
        XCTAssertEqual(CameraMessage(CameraMessage.control(.back).encoded()), .control(.back))
        XCTAssertNil(CameraMessage(Data([3, 9])))
        XCTAssertNil(CameraMessage(Data([2, 30, 5, 1])))
        XCTAssertNil(CameraMessage(Data()))
    }

    func testHostStatus() {
        let s = HostStatus(accepted: true, active: true, roster: Array(1...30), counted: [1, 5, 30, 64], answered: 4, expected: 30,
                           button: "Lock answers", caption: "Question 2 of 8", inSession: true)
        XCTAssertEqual(HostStatus(s.encoded()), s)
        XCTAssertEqual(HostStatus(HostStatus().encoded()), HostStatus())
        let lesson = HostStatus(accepted: true, button: "Next slide", caption: "Slide 3 of 12", inSession: true, canGoBack: true)
        XCTAssertEqual(HostStatus(lesson.encoded()), lesson)
        XCTAssertFalse(HostStatus(s.encoded())!.canGoBack) // quizzes don't go back
        XCTAssertNil(HostStatus(Data([1, 0, 0])))
    }

    func testTeacherViewInHostStatus() {
        var s = HostStatus(accepted: true, roster: Array(1...30), answered: 27, expected: 30,
                           button: "Reveal answer", caption: "Question 2 of 8", inSession: true, canGoBack: true)
        let old = s.encoded()
        s.teacher = TeacherView(phase: .revealed, number: 2, total: 8, letters: [0, 1, 2, 3], counts: [3, 17, 5, 2], key: 1,
                                canCallOn: true, callOn: "Zoë", callOnAnswer: 2, callOnNote: "Common wrong answer")
        let new = s.encoded()
        XCTAssertEqual(HostStatus(new), s)
        // Older phones read everything they know and skip the rest.
        var asOld = s
        asOld.teacher = nil
        XCTAssertEqual(HostStatus(new.prefix(old.count)), asOld)
        // Older hosts send no teacher view.
        XCTAssertNil(HostStatus(old)?.teacher)
        // Before the lock: no counts, no key, nobody to call on.
        var open = s
        open.teacher = TeacherView(phase: .open, number: 3, total: 8, letters: [0, 2])
        XCTAssertEqual(HostStatus(open.encoded()), open)
        // A slide in a lesson: no question at all.
        open.teacher = TeacherView(phase: .slide)
        XCTAssertEqual(HostStatus(open.encoded()), open)
        // Long names are cut, never into half a letter.
        s.teacher?.callOn = String(repeating: "é", count: 50)
        XCTAssertEqual(HostStatus(s.encoded())?.teacher?.callOn, String(repeating: "é", count: 30))
        // Small enough for a couple of Bluetooth packets.
        XCTAssertLessThan(new.count, 120)
        XCTAssertEqual(CameraMessage(CameraMessage.control(.callOn).encoded()), .control(.callOn))
    }

    func testPacketsFitTinyLinks() {
        let code = PairingCode.random()
        let msg = code.seal(HostStatus(accepted: true, roster: Array(1...30)).encoded())
        for size in [20, 23, 182, 512] {
            let packets = Packets.split(msg, maxLength: size)
            XCTAssertTrue(packets.allSatisfy { $0.count <= size })
            var j = PacketJoiner()
            let out = packets.compactMap { j.receive($0) }
            XCTAssertEqual(out, [msg])
            XCTAssertEqual(code.open(out[0]).flatMap(HostStatus.init)?.roster, Array(1...30))
        }
        var j = PacketJoiner()
        XCTAssertEqual(Packets.split(Data(), maxLength: 20).compactMap { j.receive($0) }, [Data()])
    }
}
