// Picks the camera mode for scanning paper tests: the biggest still photos the camera
// can take while it keeps a live video stream good enough to find a page in.
// Plain numbers in, so it can be tested without a camera (the app passes AVCaptureDevice formats).

import Foundation

public struct PixelSize: Hashable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var pixels: Int { width * height }
    public var long: Int { max(width, height) }
    public var short: Int { min(width, height) }
    public var description: String { "\(width)x\(height)" }
}

public enum CameraChoice {
    /// One mode a camera offers.
    public struct Format: Sendable {
        /// Size of the live video frames.
        public var video: PixelSize
        /// Fastest frame rate it runs at.
        public var maxFrameRate: Double
        /// Still photo sizes it can take (empty if it takes none bigger than its video).
        public var photoSizes: [PixelSize]
        public init(video: PixelSize, maxFrameRate: Double, photoSizes: [PixelSize]) {
            self.video = video
            self.maxFrameRate = maxFrameRate
            self.photoSizes = photoSizes
        }
    }

    /// Biggest still worth taking of a test page: about 24 MP. A page cut out at 216 dpi needs
    /// under 5 MP of it, and 48 MP stills take a second or more each (too slow for turning pages)
    /// and need some 200 MB to decode.
    public static let maxUsefulPhotoPixels = 25_000_000

    /// The live video a page is found in: at least 1080p, at most 4K (a bigger stream gains
    /// nothing for finding the page and costs battery and time on every frame).
    public static let minVideo = PixelSize(width: 1920, height: 1080)
    public static let maxVideoPixels = 3840 * 2160

    /// The largest photo size up to `maxPixels`; if every size is bigger than that, the smallest.
    public static func largestPhoto(_ sizes: [PixelSize], maxPixels: Int = maxUsefulPhotoPixels) -> PixelSize? {
        let fits = sizes.filter { $0.pixels <= maxPixels }
        if let best = fits.max(by: { ($0.pixels, $0.long) < ($1.pixels, $1.long) }) { return best }
        return sizes.min { $0.pixels < $1.pixels }
    }

    /// The format to scan tests with, as an index into `formats`: the biggest useful stills,
    /// then the most detailed live video (up to 4K), then the smoother frame rate. Formats
    /// slower than `minFrameRate` or with video bigger than `maxVideoPixels` aren't used; a
    /// camera without a 1080p mode gets its biggest one. Nil if there's nothing usable.
    public static func bestFormatForStills(_ formats: [Format], minFrameRate: Double = 24,
                                           maxPhotoPixels: Int = maxUsefulPhotoPixels) -> Int? {
        // A still is never smaller than the video it's taken from.
        func photo(_ f: Format) -> Int {
            max(min(largestPhoto(f.photoSizes, maxPixels: maxPhotoPixels)?.pixels ?? 0, maxPhotoPixels), f.video.pixels)
        }
        let usable = formats.indices.filter { formats[$0].maxFrameRate >= minFrameRate && formats[$0].video.pixels <= maxVideoPixels }
        func key(_ i: Int) -> (Int, Int, Int, Double) {
            let f = formats[i]
            let bigEnough = f.video.long >= minVideo.long && f.video.short >= minVideo.short
            return (bigEnough ? 1 : 0, photo(f), f.video.pixels, f.maxFrameRate)
        }
        return usable.max { key($0) < key($1) }
    }
}
