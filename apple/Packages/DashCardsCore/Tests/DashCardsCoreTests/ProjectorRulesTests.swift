import XCTest
@testable import DashCardsCore

final class ProjectorRulesTests: XCTestCase {
    private let mac = "Built-in Retina Display"
    private let tv = "65\" The Frame (AirPlay)"
    private let lg = "LG TV"

    func testSessionStartCoversTheOtherDisplayEveryTime() {
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv], teacher: mac), .cover(tv))
        // The teacher's window on the TV: the Mac's own screen is the "other" one.
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv], teacher: tv), .cover(mac))
        // Only the teacher's screen: nothing is taken over.
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac], teacher: mac), .keep)
        // No "already there" shortcut: asking again re-applies (it may have been swiped away).
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv], teacher: mac), .cover(tv))
    }

    /// Settings ▸ Projector ▸ Preferred display: used when it's connected, ignored when it isn't
    /// (or when it's the teacher's own screen).
    func testPreferredDisplay() {
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv, lg], teacher: mac, preferred: lg), .cover(lg))
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv], teacher: mac, preferred: lg), .cover(tv))
        XCTAssertEqual(ProjectorRules.forSession(displays: [mac, tv], teacher: mac, preferred: mac), .cover(tv))
        XCTAssertEqual(ProjectorRules.others([mac, tv, lg], teacher: mac, preferred: lg), [lg, tv])
    }

    func testCoveredDisplayGoesAndComesBack() {
        // The TV sleeps / AirPlay drops: nowhere else to go, so it's hidden, not moved onto the teacher's screen.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: tv, windowOn: nil, hiddenFrom: nil, before: [mac, tv], now: [mac], teacher: mac), .hide)
        // Another projector is still there: it moves.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: tv, windowOn: nil, hiddenFrom: nil, before: [mac, tv, lg], now: [mac, lg], teacher: mac), .cover(lg))
        // AirPlay reconnects: straight back onto the TV.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: nil, hiddenFrom: tv, before: [mac], now: [mac, tv], teacher: mac), .cover(tv))
        // A different display appears instead.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: nil, hiddenFrom: tv, before: [mac], now: [mac, lg], teacher: mac), .cover(lg))
        // Still nothing.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: nil, hiddenFrom: tv, before: [mac], now: [mac], teacher: mac), .keep)
    }

    func testRearrangedDisplaysKeepCovering() {
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: tv, windowOn: nil, hiddenFrom: nil, before: [mac, tv], now: [mac, tv], teacher: mac), .cover(tv))
    }

    func testPluggingInAProjectorMovesAWindowOffTheTeachersScreen() {
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: mac, hiddenFrom: nil, before: [mac], now: [mac, tv], teacher: mac), .cover(tv))
        // A window the teacher put on the TV themselves stays as it is.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: tv, hiddenFrom: nil, before: [mac, tv], now: [mac, tv, lg], teacher: mac), .keep)
        // No window at all: nothing.
        XCTAssertEqual(ProjectorRules.displaysChanged(covering: nil, windowOn: nil, hiddenFrom: nil, before: [mac], now: [mac, tv], teacher: mac), .keep)
    }
}
