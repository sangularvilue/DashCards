import XCTest
import DashCardsCore

final class CameraChoiceTests: XCTestCase {
    func size(_ w: Int, _ h: Int) -> PixelSize { PixelSize(width: w, height: h) }

    func testLargestPhoto() {
        XCTAssertNil(CameraChoice.largestPhoto([]))
        XCTAssertEqual(CameraChoice.largestPhoto([size(1920, 1080), size(4032, 3024), size(3840, 2160)]), size(4032, 3024))
        // 24 MP is the most worth taking; 48 MP is skipped while something smaller is there.
        XCTAssertEqual(CameraChoice.largestPhoto([size(4032, 3024), size(8064, 6048), size(5712, 4284)]), size(5712, 4284))
        // Only oversized ones: the smallest of them.
        XCTAssertEqual(CameraChoice.largestPhoto([size(8064, 6048), size(6000, 5000)]), size(6000, 5000))
    }

    /// Roughly what a recent iPhone's wide camera lists.
    let iPhone: [CameraChoice.Format] = [
        .init(video: PixelSize(width: 1280, height: 720), maxFrameRate: 60, photoSizes: [PixelSize(width: 1280, height: 720)]),
        .init(video: PixelSize(width: 1920, height: 1080), maxFrameRate: 60, photoSizes: [PixelSize(width: 1920, height: 1080), PixelSize(width: 4032, height: 2268)]),
        .init(video: PixelSize(width: 1920, height: 1440), maxFrameRate: 30, photoSizes: [PixelSize(width: 4032, height: 3024), PixelSize(width: 5712, height: 4284), PixelSize(width: 8064, height: 6048)]),
        .init(video: PixelSize(width: 3840, height: 2160), maxFrameRate: 30, photoSizes: [PixelSize(width: 3840, height: 2160), PixelSize(width: 4032, height: 2268)]),
        .init(video: PixelSize(width: 4032, height: 3024), maxFrameRate: 30, photoSizes: [PixelSize(width: 4032, height: 3024), PixelSize(width: 8064, height: 6048)]),
        .init(video: PixelSize(width: 1920, height: 1080), maxFrameRate: 240, photoSizes: [PixelSize(width: 1920, height: 1080)]),
    ]

    func testPicksTheBiggestStillsWithAUsableVideoStream() {
        // 24 MP stills from a 1440p stream beat 9 MP stills from 4K video; the 12 MP video stream is too big to read live.
        XCTAssertEqual(CameraChoice.bestFormatForStills(iPhone), 2)
        // Without the 24 MP mode: 4032x2268 stills with 4K video beat the same stills from 1080p video.
        var older = iPhone
        older.remove(at: 2)
        XCTAssertEqual(older[CameraChoice.bestFormatForStills(older)!].video, PixelSize(width: 3840, height: 2160))
    }

    func testWebcams() {
        // A Mac's built-in camera: 1080p at most, stills the size of the video. The 1080p mode wins.
        let mac: [CameraChoice.Format] = [
            .init(video: PixelSize(width: 640, height: 480), maxFrameRate: 30, photoSizes: []),
            .init(video: PixelSize(width: 1920, height: 1080), maxFrameRate: 30, photoSizes: [PixelSize(width: 1920, height: 1080)]),
            .init(video: PixelSize(width: 1280, height: 720), maxFrameRate: 30, photoSizes: []),
        ]
        XCTAssertEqual(CameraChoice.bestFormatForStills(mac), 1)
        // An old 720p camera: its biggest mode, even below 1080p.
        XCTAssertEqual(CameraChoice.bestFormatForStills(Array(mac.prefix(1)) + [mac[2]]), 1)
        // A 5 fps mode isn't usable however big.
        let slow: [CameraChoice.Format] = [
            .init(video: PixelSize(width: 1920, height: 1080), maxFrameRate: 30, photoSizes: []),
            .init(video: PixelSize(width: 3840, height: 2160), maxFrameRate: 5, photoSizes: [PixelSize(width: 8000, height: 3000)]),
        ]
        XCTAssertEqual(CameraChoice.bestFormatForStills(slow), 0)
        XCTAssertNil(CameraChoice.bestFormatForStills([]))
    }
}
