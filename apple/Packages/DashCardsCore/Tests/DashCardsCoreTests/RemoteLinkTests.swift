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

    // MARK: Companion: laser pointer, blank screen, now / next / notes

    func testLaserPointer() {
        let p = LaserPoint(x: 0.25, y: 0.8)
        let msg = CameraMessage.pointer(p)
        let data = msg.encoded()
        // Tiny: one Bluetooth packet even on the smallest link, sealed.
        XCTAssertEqual(data.count, 6)
        XCTAssertLessThanOrEqual(data.count + 28 + 1, 182)
        guard case let .pointer(back)? = CameraMessage(data) else { return XCTFail("not a pointer") }
        XCTAssertEqual(back, p.quantized)
        XCTAssertEqual(back.x, 0.25, accuracy: 1.0 / 65535)
        XCTAssertEqual(back.y, 0.8, accuracy: 1.0 / 65535)
        XCTAssertTrue(back.on)
        // Corners and off survive; out-of-range values clamp to the picture.
        for q in [LaserPoint(x: 0, y: 0), LaserPoint(x: 1, y: 1), LaserPoint.off(at: 0.3, 0.6)] {
            XCTAssertEqual(CameraMessage(CameraMessage.pointer(q).encoded()), .pointer(q.quantized))
        }
        XCTAssertEqual(LaserPoint(x: -2, y: 7), LaserPoint(x: 0, y: 1))
        XCTAssertEqual(LaserPoint(x: .nan, y: .infinity), LaserPoint(x: 0.5, y: 0.5))
        // Truncated, it's ignored; extra bytes from a later version are skipped.
        XCTAssertNil(CameraMessage(Data([4, 1, 0, 0])))
        XCTAssertEqual(CameraMessage(data + Data([9, 9, 9])), .pointer(p.quantized))
    }

    func testNewControlsAreIgnoredByOlderHosts() {
        XCTAssertEqual(CameraMessage(CameraMessage.control(.blankOn).encoded()), .control(.blankOn))
        XCTAssertEqual(CameraMessage(CameraMessage.control(.blankOff).encoded()), .control(.blankOff))
        // An older host's decoder knows messages 1–3 and controls 1–4: anything else is nil (ignored).
        func oldHostReads(_ d: Data) -> Bool {
            let b = [UInt8](d)
            guard let t = b.first else { return false }
            if t == 3 { return b.count >= 2 && (1...4).contains(b[1]) }
            return (1...3).contains(t)
        }
        XCTAssertFalse(oldHostReads(CameraMessage.control(.blankOn).encoded()))
        XCTAssertFalse(oldHostReads(CameraMessage.pointer(LaserPoint(x: 0.5, y: 0.5)).encoded()))
        XCTAssertTrue(oldHostReads(CameraMessage.control(.callOn).encoded()))
        // And this decoder ignores types and controls from later versions.
        XCTAssertNil(CameraMessage(Data([5, 1, 2, 3])))
        XCTAssertNil(CameraMessage(Data([3, 7])))
    }

    private func companionStatus(teacher: Bool) -> HostStatus {
        var s = HostStatus(accepted: true, active: false, roster: Array(1...26), counted: Set(1...18), answered: 18, expected: 26,
                           button: "Next slide", caption: "Biology · 4 of 12", inSession: true, canGoBack: true)
        if teacher { s.teacher = TeacherView(phase: .slide) }
        s.companion = CompanionInfo(features: [.pointer, .blank], blanked: true, endsAt: nil,
                                    now: "4. Photosynthesis", next: "Poll: which gas do plants take in?",
                                    notes: "Ask who has a plant at home. Light + water + CO₂ → sugar + O₂.")
        return s
    }

    func testCompanionInfoRoundTrip() {
        for withTeacher in [true, false] {
            let s = companionStatus(teacher: withTeacher)
            XCTAssertEqual(HostStatus(s.encoded()), s)
        }
        // The countdown crosses as time left, so the phone's clock needn't match the host's.
        let hostNow = Date(timeIntervalSince1970: 1_000_000), phoneNow = Date(timeIntervalSince1970: 5_000)
        let c = CompanionInfo(features: [.pointer], endsAt: hostNow.addingTimeInterval(42.34))
        let back = CompanionInfo.decode([UInt8](c.encoded(clock: hostNow)), from: 0, clock: phoneNow)
        XCTAssertEqual(back?.endsAt?.timeIntervalSince(phoneNow) ?? 0, 42.3, accuracy: 0.01)
        XCTAssertEqual(back?.features, [.pointer])
        XCTAssertFalse(back?.blanked ?? true)
        // A countdown that already ran out reads as zero, never negative.
        let over = CompanionInfo(endsAt: hostNow.addingTimeInterval(-5))
        XCTAssertEqual(CompanionInfo.decode([UInt8](over.encoded(clock: hostNow)), from: 0, clock: phoneNow)?.endsAt, phoneNow)
        // No countdown.
        XCTAssertNil(CompanionInfo.decode([UInt8](CompanionInfo().encoded()), from: 0)?.endsAt)
    }

    func testCompanionInfoIsSkippedByOlderPhones() {
        // A phone from before the companion info reads the teacher view from where it starts to the
        // end of the message, and ignores what follows it.
        let withTeacher = companionStatus(teacher: true)
        var plain = withTeacher
        plain.companion = nil
        plain.teacher = nil
        let start = plain.encoded().count
        let bytes = [UInt8](withTeacher.encoded())
        XCTAssertEqual(TeacherView(bytes[start...]), withTeacher.teacher)
        // With no teacher view, the companion block's marker isn't a teacher view's: nothing shown.
        let noTeacher = [UInt8](companionStatus(teacher: false).encoded())
        XCTAssertNil(TeacherView(noTeacher[start...]))
        // And older hosts send neither: the new phone gets nil and shows only what it has.
        XCTAssertNil(HostStatus(plain.encoded())?.companion)
        var teacherOnly = withTeacher
        teacherOnly.companion = nil
        XCTAssertEqual(HostStatus(teacherOnly.encoded()), teacherOnly)
        // A later version's companion block with more bytes after it still reads.
        let later = withTeacher.encoded() + Data([1, 2, 3, 4])
        XCTAssertEqual(HostStatus(later)?.companion, withTeacher.companion)
        // A cut-off companion block reads what's there rather than failing the whole status.
        let cut = withTeacher.encoded().dropLast(20)
        XCTAssertEqual(HostStatus(Data(cut))?.teacher, withTeacher.teacher)
        XCTAssertEqual(HostStatus(Data(cut))?.companion?.now, "4. Photosynthesis")
    }

    func testCompanionSizeBudget() {
        // Worst case: a full roster, long texts everywhere, notes far over budget.
        var s = HostStatus(accepted: true, active: true, roster: Array(1...120), counted: Set(1...64), answered: 64, expected: 120,
                           button: String(repeating: "B", count: 300), caption: String(repeating: "C", count: 300), inSession: true, canGoBack: true)
        s.teacher = TeacherView(phase: .revealed, number: 2, total: 8, letters: [0, 1, 2, 3], counts: [3, 17, 5, 2], key: 1,
                                canCallOn: true, callOn: String(repeating: "n", count: 200), callOnAnswer: 2, callOnNote: String(repeating: "w", count: 200))
        s.companion = CompanionInfo(features: [.pointer, .blank], endsAt: Date().addingTimeInterval(9_999),
                                    now: String(repeating: "é", count: 200), next: String(repeating: "👋", count: 200),
                                    notes: String(repeating: "Speaker notes go here. ", count: 200))
        let companion = s.companion!.encoded()
        XCTAssertLessThanOrEqual(companion.count, 6 + 2 * (1 + CompanionInfo.textBudget) + 2 + CompanionInfo.notesBudget)
        XCTAssertLessThan(s.encoded().count, 1_000)
        guard let back = HostStatus(s.encoded())?.companion else { return XCTFail() }
        // Cut on character boundaries, marked with an ellipsis.
        XCTAssertTrue(back.now.hasSuffix("…") && back.now.dropLast().allSatisfy { $0 == "é" })
        XCTAssertTrue(back.next.hasSuffix("…") && back.next.dropLast().allSatisfy { $0 == "👋" })
        XCTAssertLessThanOrEqual(back.notes.utf8.count, CompanionInfo.notesBudget)
        XCTAssertEqual(CompanionInfo.clip("short", to: 60), "short")
        // A slide's status, notes included, stays within a few packets on a typical link.
        let slide = companionStatus(teacher: true)
        XCTAssertLessThan(PairingCode.random().seal(slide.encoded()).count, 3 * 181)
    }
}
