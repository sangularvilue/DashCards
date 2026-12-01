import CoreGraphics
import CoreImage
import XCTest
@testable import DashCardsCore

/// Prints a page into a bitmap, fills bubbles like a student would, photographs it
/// (a perspective warp onto a desk), and checks the scanner reads it back.
final class TestPageScanTests: XCTestCase {
    let test = TestLayoutTests.sampleTest()
    lazy var layout = TestLayout(test: test)
    let student = UUID()

    /// Page 1 with marks drawn on: item index → (option, ink grey 0 black…1 white, radius as a share of the bubble).
    func printed(page n: Int = 1, marks: [Int: [(option: Int, gray: CGFloat, size: CGFloat)]], scribble: Bool = true) -> CGImage {
        let page = layout.page(n)!
        return TestPageArt.render(page: page, of: layout, studentName: "Ada Lovelace", enrollmentId: student, scale: 2) { ctx in
            for (index, list) in marks {
                guard let region = page.region(for: self.test.items[index].id) else { continue }
                for m in list {
                    let b = region.bubbles[m.option]
                    ctx.setFillColor(gray: m.gray, alpha: 1)
                    let r = b.radius * m.size
                    // A slightly off-centre, slightly oval fill, as a pencil leaves it.
                    ctx.fillEllipse(in: CGRect(x: b.center.x - r + 0.6, y: b.center.y - r * 0.92, width: 2 * r, height: 1.84 * r))
                }
            }
            if scribble {
                // Handwriting in the written answers.
                ctx.setStrokeColor(gray: 0.1, alpha: 1)
                ctx.setLineWidth(1.2)
                for r in page.regions where r.answerRect != nil {
                    let box = r.answerRect!
                    var x = box.minX + 14
                    while x < box.minX + 200 {
                        ctx.move(to: CGPoint(x: x, y: box.minY + 18))
                        ctx.addLine(to: CGPoint(x: x + 6, y: box.minY + 8))
                        x += 9
                    }
                    ctx.strokePath()
                }
            }
        }!
    }

    /// The page photographed at an angle on a grey desk, with uneven light.
    func photograph(_ page: CGImage, corners: [CGPoint], size: CGSize, coverCorner: Int? = nil) -> CGImage {
        let ci = CIImage(cgImage: page)
        // CoreImage is bottom-left origin.
        func v(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: size.height - p.y) }
        let warp = CIFilter(name: "CIPerspectiveTransform")!
        warp.setValue(ci, forKey: kCIInputImageKey)
        warp.setValue(v(corners[0]), forKey: "inputTopLeft")
        warp.setValue(v(corners[1]), forKey: "inputTopRight")
        warp.setValue(v(corners[2]), forKey: "inputBottomLeft")
        warp.setValue(v(corners[3]), forKey: "inputBottomRight")
        let desk = CIImage(color: CIColor(red: 0.35, green: 0.33, blue: 0.3)).cropped(to: CGRect(origin: .zero, size: size))
        var photo = warp.outputImage!.composited(over: desk)
        // Light falls off towards one side.
        let shade = CIFilter(name: "CILinearGradient")!
        shade.setValue(CIVector(x: 0, y: 0), forKey: "inputPoint0")
        shade.setValue(CIVector(x: size.width, y: size.height), forKey: "inputPoint1")
        shade.setValue(CIColor(red: 1, green: 1, blue: 1), forKey: "inputColor0")
        shade.setValue(CIColor(red: 0.8, green: 0.8, blue: 0.8), forKey: "inputColor1")
        photo = photo.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: shade.outputImage!.cropped(to: photo.extent)])
        photo = photo.applyingGaussianBlur(sigma: 0.7).cropped(to: CGRect(origin: .zero, size: size))
        let ctx = CIContext()
        var cg = ctx.createCGImage(photo, from: CGRect(origin: .zero, size: size))!
        if let c = coverCorner {
            // A thumb over one corner code.
            let bitmap = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            bitmap.setFillColor(red: 0.8, green: 0.6, blue: 0.5, alpha: 1)
            let p = corners[c]
            let mid = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
            let at = CGPoint(x: p.x + (mid.x - p.x) * 0.09, y: p.y + (mid.y - p.y) * 0.07)
            bitmap.fillEllipse(in: CGRect(x: at.x - 70, y: size.height - at.y - 70, width: 140, height: 140))
            cg = bitmap.makeImage()!
        }
        return cg
    }

    let warped = [CGPoint(x: 210, y: 150), CGPoint(x: 1530, y: 230), CGPoint(x: 120, y: 1880), CGPoint(x: 1620, y: 1790)]
    let frame = CGSize(width: 1800, height: 2000)

    func read(_ image: CGImage, withImages: Bool = true) throws -> TestPageRead {
        try PaperPageReader.read(image, layout: { $0 == self.test.id ? self.layout : nil }, withImages: withImages).get()
    }

    func id(_ i: Int) -> UUID { test.items[i].id }

    func testReadsAFlatPage() throws {
        let page = printed(marks: [0: [(2, 0.12, 0.85)], 1: [(1, 0.1, 0.9)], 2: [(1, 0.15, 0.8)]])
        let r = try read(page)
        XCTAssertEqual(r.testId, test.id)
        XCTAssertEqual(r.enrollmentId, student)
        XCTAssertEqual(r.page, 1)
        XCTAssertEqual(r.corners, 4)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 2, needsReview: false))
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 1, needsReview: false))
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: 1, needsReview: false))
    }

    func testReadsAPhotographedPage() throws {
        let page = printed(marks: [0: [(3, 0.2, 0.8)], 1: [(0, 0.15, 0.85)], 2: [(0, 0.1, 0.9)]])
        let photo = photograph(page, corners: warped, size: frame)
        let r = try read(photo)
        XCTAssertEqual(r.enrollmentId, student)
        XCTAssertEqual(r.corners, 4)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 3, needsReview: false), "\(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 0, needsReview: false), "\(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: 0, needsReview: false), "\(r.darkness[id(2)] ?? [])")
        // Written answers on this page come out as pictures of just their boxes.
        let written = layout.page(1)!.regions.filter { !$0.kind.isBubbled }
        XCTAssertFalse(written.isEmpty)
        for w in written {
            let jpeg = try XCTUnwrap(r.images[w.itemId])
            let img = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual(CGFloat(img.width), (w.answerRect!.width + 16) * PaperPageReader.scale, accuracy: 2)
            XCTAssertEqual(CGFloat(img.height), (w.answerRect!.height + 16) * PaperPageReader.scale, accuracy: 2)
        }
    }

    func testReadsWithOneCornerCovered() throws {
        let page = printed(marks: [0: [(1, 0.15, 0.85)], 1: [(1, 0.15, 0.85)], 2: [(3, 0.15, 0.85)]])
        let mild = [CGPoint(x: 160, y: 120), CGPoint(x: 1560, y: 150), CGPoint(x: 140, y: 1900), CGPoint(x: 1600, y: 1870)]
        let photo = photograph(page, corners: mild, size: frame, coverCorner: 3)
        let r = try read(photo, withImages: false)
        XCTAssertEqual(r.corners, 3)
        XCTAssertEqual(r.choices[id(0)]?.choice, 1, "\(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)]?.choice, 1, "\(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)]?.choice, 3, "\(r.darkness[id(2)] ?? [])")
        XCTAssertTrue(r.images.isEmpty)
    }

    func testReadsAnUpsideDownPage() throws {
        let page = printed(marks: [0: [(0, 0.15, 0.85)], 1: [(1, 0.15, 0.85)]])
        // Corners rotated half a turn: the page's top left is now bottom right.
        let turned = [warped[3], warped[2], warped[1], warped[0]]
        let r = try read(photograph(page, corners: turned, size: frame), withImages: false)
        XCTAssertEqual(r.choices[id(0)]?.choice, 0)
        XCTAssertEqual(r.choices[id(1)]?.choice, 1)
    }

    func testBlankDoubleAndFaintMarks() throws {
        let page = printed(marks: [0: [(0, 0.15, 0.85), (2, 0.15, 0.85)], 1: [(0, 0.72, 0.7)]])
        let r = try read(photograph(page, corners: warped, size: frame), withImages: false)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: nil, needsReview: true), "two filled: \(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 0, needsReview: true), "faint: \(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: nil, needsReview: false), "blank: \(r.darkness[id(2)] ?? [])")
    }

    func testLaterPagesAndOtherTests() throws {
        XCTAssertGreaterThan(layout.pageCount, 1)
        let last = layout.pageCount
        let lastItems = layout.page(last)!.regions.filter(\.kind.isBubbled)
        let index = test.items.firstIndex { $0.id == lastItems.first?.itemId }
        let page = printed(page: last, marks: index.map { [$0: [(1, 0.15, 0.85)]] } ?? [:])
        let r = try read(photograph(page, corners: warped, size: frame))
        XCTAssertEqual(r.page, last)
        if let index { XCTAssertEqual(r.choices[id(index)]?.choice, 1) }
        // A page of a test we aren't scanning.
        let result = PaperPageReader.read(page, layout: { _ in nil })
        guard case .failure(.otherTest(let other)) = result else { return XCTFail("expected another test") }
        XCTAssertEqual(other, test.id)
        // Nothing in view.
        let blank = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: 0)!
        blank.setFillColor(gray: 1, alpha: 1)
        blank.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        guard case .failure(.noCodes) = PaperPageReader.read(blank.makeImage()!, layout: { _ in self.layout }) else { return XCTFail() }
    }

    func testClassify() {
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.1, 0.1, 0.1]), BubbleRead(choice: nil, needsReview: false))
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.7, 0.1, 0.11]), BubbleRead(choice: 1, needsReview: false))
        XCTAssertEqual(PaperPageReader.classify([0.7, 0.1, 0.65, 0.1]), BubbleRead(choice: nil, needsReview: true))
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.25, 0.1, 0.1]), BubbleRead(choice: 1, needsReview: true))
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.7, 0.1, 0.25]), BubbleRead(choice: 1, needsReview: true))
        XCTAssertEqual(PaperPageReader.classify([0.75, 0.7]), BubbleRead(choice: nil, needsReview: true))
    }

    func testTransforms() throws {
        let src = (0..<4).map { TestLayout.qrCenter(corner: $0) }
        let dst = [CGPoint(x: 100, y: 80), CGPoint(x: 900, y: 120), CGPoint(x: 60, y: 1100), CGPoint(x: 950, y: 1000)]
        let h = try XCTUnwrap(PageTransform(from: src, to: dst))
        for (s, d) in zip(src, dst) {
            XCTAssertEqual(h.apply(s).x, d.x, accuracy: 0.001)
            XCTAssertEqual(h.apply(s).y, d.y, accuracy: 0.001)
        }
        let a = try XCTUnwrap(PageTransform(from: Array(src.prefix(3)), to: Array(dst.prefix(3))))
        for (s, d) in zip(src.prefix(3), dst.prefix(3)) { XCTAssertEqual(a.apply(s).x, d.x, accuracy: 0.001) }
    }
}
