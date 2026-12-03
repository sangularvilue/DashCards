import CoreGraphics
import CoreImage
import CoreText
import XCTest
@testable import DashCardsCore

/// Prints a page into a bitmap, fills bubbles like a student would, photographs it
/// (a perspective warp onto a desk), and checks the scanner reads it back.
final class TestPageScanTests: XCTestCase {
    let test = TestLayoutTests.sampleTest()
    lazy var layout = TestLayout(test: test)
    /// Test 4 of the course, for the student with card 17 in period 3.
    let copy = (testNumber: 4, card: 17, period: 3)

    typealias Mark = (option: Int, gray: CGFloat, size: CGFloat)

    /// A page with marks drawn on: item index → (option, ink grey 0 black…1 white, radius as a share of the bubble).
    func printed(page n: Int = 1, of layout: TestLayout? = nil, numbers: (testNumber: Int, card: Int?, period: Int?)? = nil,
                 marks: [Int: [Mark]], scribble: Bool = true) -> CGImage {
        let layout = layout ?? self.layout
        let page = layout.page(n)!
        let numbers = numbers ?? (copy.testNumber, copy.card, copy.period)
        return try! TestPageArt.render(page: page, of: layout, testNumber: numbers.testNumber, card: numbers.card, period: numbers.period,
                                       studentName: "Ada Lovelace", className: "3rd Period", scale: 2) { ctx in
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

    /// The page photographed at an angle on a grey desk, with uneven light. `corners` are where the page's
    /// top left, top right, bottom left and bottom right land. `extra` draws on the photo (top-down pixels).
    func photograph(_ page: CGImage, corners: [CGPoint], size: CGSize, extra: ((CGContext) -> Void)? = nil) -> CGImage {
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
        let cg = CIContext().createCGImage(photo, from: CGRect(origin: .zero, size: size))!
        guard let extra else { return cg }
        let bitmap = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        bitmap.translateBy(x: 0, y: size.height)
        bitmap.scaleBy(x: 1, y: -1)
        extra(bitmap)
        return bitmap.makeImage()!
    }

    /// A loose DashCards card lying on the desk: white card, code in the middle, turned `degrees` clockwise.
    func drawCard(_ card: Int, center: CGPoint, side: CGFloat, degrees: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: degrees * .pi / 180)
        ctx.setFillColor(gray: 0.97, alpha: 1)
        ctx.fill(CGRect(x: -side, y: -side, width: 2 * side, height: 2 * side))
        TestPageArt.drawCode(card, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), ctx: ctx)
        ctx.restoreGState()
    }

    let warped = [CGPoint(x: 210, y: 150), CGPoint(x: 1530, y: 230), CGPoint(x: 120, y: 1880), CGPoint(x: 1620, y: 1790)]
    let frame = CGSize(width: 1800, height: 2000)

    func layoutFor(_ id: TestPageID) -> TestLayout? {
        id.testNumber == copy.testNumber && id.card == copy.card && id.period == copy.period ? layout : nil
    }

    func read(_ image: CGImage, withImages: Bool = true) throws -> TestPageRead {
        try PaperPageReader.read(image, layout: layoutFor, withImages: withImages).get()
    }

    func id(_ i: Int) -> UUID { test.items[i].id }

    func testReadsAFlatPage() throws {
        let page = printed(marks: [0: [(2, 0.12, 0.85)], 1: [(1, 0.1, 0.9)], 2: [(1, 0.15, 0.8)]])
        let r = try read(page)
        XCTAssertEqual(r.id, TestPageID(testNumber: 4, card: 17, period: 3, page: 1))
        XCTAssertEqual(r.testId, test.id)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 2, needsReview: false))
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 1, needsReview: false))
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: 1, needsReview: false))
    }

    func testReadsAPhotographedPage() throws {
        let page = printed(marks: [0: [(3, 0.2, 0.8)], 1: [(0, 0.15, 0.85)], 2: [(0, 0.1, 0.9)]])
        let photo = photograph(page, corners: warped, size: frame)
        let r = try read(photo)
        XCTAssertEqual(r.card, 17)
        XCTAssertEqual(r.period, 3)
        XCTAssertEqual(r.page, 1)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 3, needsReview: false), "\(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 0, needsReview: false), "\(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: 0, needsReview: false), "\(r.darkness[id(2)] ?? [])")
        // Written answers on this page come out as pictures of just their boxes.
        let written = layout.page(1)!.regions.filter { !$0.kind.isBubbled }
        XCTAssertFalse(written.isEmpty)
        for w in written {
            let jpeg = try XCTUnwrap(r.images[w.itemId])
            let img = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual(CGFloat(img.width), (w.answerRect!.width + 16) * r.imageScale, accuracy: 2)
            XCTAssertEqual(CGFloat(img.height), (w.answerRect!.height + 16) * r.imageScale, accuracy: 2)
        }
    }

    func testFindsThePageWhereItIs() throws {
        let photo = photograph(printed(marks: [:]), corners: warped, size: frame)
        let found = try PaperPageReader.findPage(among: PaperPageReader.findCodes(in: photo)).get()
        // The page's own corners land where they were photographed.
        for (p, q) in zip(found.outline, [warped[0], warped[1], warped[3], warped[2]]) {
            XCTAssertEqual(p.x, q.x, accuracy: 6)
            XCTAssertEqual(p.y, q.y, accuracy: 6)
        }
    }

    func testReadsAHugePhoto() throws {
        // A 12 MP photo: codes are found in a smaller copy; answers are cut from the full one.
        let big = CGSize(width: 3024, height: 4032)
        let corners = warped.map { CGPoint(x: $0.x * 1.68, y: $0.y * 1.95) }
        let r = try read(photograph(printed(marks: [0: [(1, 0.15, 0.85)]]), corners: corners, size: big))
        XCTAssertEqual(r.page, 1)
        XCTAssertEqual(r.choices[id(0)]?.choice, 1)
        XCTAssertFalse(r.images.isEmpty)
    }

    func testReadsTurnedPages() throws {
        let page = printed(marks: [0: [(0, 0.15, 0.85)], 1: [(1, 0.15, 0.85)], 2: [(3, 0.15, 0.85)]])
        // Upside down: the page's top left is now bottom right.
        let upsideDown = [warped[3], warped[2], warped[1], warped[0]]
        // A quarter turn clockwise, in a landscape photo: the page's top runs down the right side.
        let wide = CGSize(width: 2200, height: 1700)
        let quarter = [CGPoint(x: 2040, y: 130), CGPoint(x: 2080, y: 1590), CGPoint(x: 160, y: 90), CGPoint(x: 130, y: 1620)]
        // And a quarter turn the other way, a little skewed.
        let otherWay = [CGPoint(x: 190, y: 1580), CGPoint(x: 120, y: 160), CGPoint(x: 2010, y: 1620), CGPoint(x: 2090, y: 80)]
        for (corners, size) in [(upsideDown, frame), (quarter, wide), (otherWay, wide)] {
            let r = try read(photograph(page, corners: corners, size: size), withImages: false)
            XCTAssertEqual(r.id, TestPageID(testNumber: 4, card: 17, period: 3, page: 1))
            XCTAssertEqual(r.choices[id(0)]?.choice, 0, "\(r.darkness[id(0)] ?? [])")
            XCTAssertEqual(r.choices[id(1)]?.choice, 1, "\(r.darkness[id(1)] ?? [])")
            XCTAssertEqual(r.choices[id(2)]?.choice, 3, "\(r.darkness[id(2)] ?? [])")
        }
    }

    func testReadsAStronglySkewedPage() throws {
        // Photographed from low down and to one side: the far edge is much narrower than the near one.
        let page = printed(marks: [0: [(2, 0.15, 0.85)], 2: [(1, 0.15, 0.85)]])
        let skewed = [CGPoint(x: 520, y: 260), CGPoint(x: 1350, y: 330), CGPoint(x: 90, y: 1900), CGPoint(x: 1720, y: 1850)]
        let r = try read(photograph(page, corners: skewed, size: frame), withImages: false)
        XCTAssertEqual(r.page, 1)
        XCTAssertEqual(r.choices[id(0)]?.choice, 2, "\(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(2)]?.choice, 1, "\(r.darkness[id(2)] ?? [])")
    }

    func testIgnoresStrayCards() throws {
        // Loose cards on the desk: one upright like the page's codes, one turned.
        let page = printed(marks: [0: [(1, 0.15, 0.85)], 1: [(0, 0.15, 0.85)]])
        let mild = [CGPoint(x: 360, y: 140), CGPoint(x: 1640, y: 170), CGPoint(x: 340, y: 1820), CGPoint(x: 1680, y: 1800)]
        let photo = photograph(page, corners: mild, size: CGSize(width: 2000, height: 2000)) { ctx in
            self.drawCard(9, center: CGPoint(x: 160, y: 1000), side: 90, degrees: 0, in: ctx)
            self.drawCard(30, center: CGPoint(x: 170, y: 1600), side: 80, degrees: 27, in: ctx)
            self.drawCard(4, center: CGPoint(x: 1850, y: 1930), side: 70, degrees: 0, in: ctx)
        }
        let codes = PaperPageReader.findCodes(in: photo)
        XCTAssertGreaterThanOrEqual(codes.count, 6, "\(codes.map(\.number))")
        let r = try read(photo, withImages: false)
        XCTAssertEqual(r.id, TestPageID(testNumber: 4, card: 17, period: 3, page: 1))
        XCTAssertEqual(r.choices[id(0)]?.choice, 1)
        XCTAssertEqual(r.choices[id(1)]?.choice, 0)
    }

    func testSameNumberInSeveralCorners() throws {
        // Test 1, card 1, period 1, page 1: card 1's code in every corner.
        let page = printed(numbers: (1, 1, 1), marks: [0: [(3, 0.15, 0.85)]])
        let r = try PaperPageReader.read(photograph(page, corners: warped, size: frame), layout: { _ in self.layout }, withImages: false).get()
        XCTAssertEqual(r.id, TestPageID(testNumber: 1, card: 1, period: 1, page: 1))
        XCTAssertEqual(r.choices[id(0)]?.choice, 3)
    }

    func testLargePrintAndDyslexicPages() throws {
        _ = TestLayoutTests.registerFonts
        for style in [StudentPrintStyle(largePrint: true), StudentPrintStyle(dyslexicFont: true), StudentPrintStyle(largePrint: true, dyslexicFont: true)] {
            let styled = TestLayout(test: test, settings: TestPrintSettings(density: .compact), style: style)
            let page = printed(of: styled, marks: [0: [(1, 0.15, 0.85)], 1: [(1, 0.15, 0.85)]])
            // The scanner lays the page out again from the student's style; the standard layout would put bubbles elsewhere.
            let r = try PaperPageReader.read(photograph(page, corners: warped, size: frame), layout: { _ in styled }, withImages: false).get()
            XCTAssertEqual(r.id.page, 1)
            XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 1, needsReview: false), "\(style): \(r.darkness[id(0)] ?? [])")
            if styled.page(1)!.region(for: id(1)) != nil {
                XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 1, needsReview: false), "\(style): \(r.darkness[id(1)] ?? [])")
            }
        }
    }

    func testBlankDoubleAndFaintMarks() throws {
        let page = printed(marks: [0: [(0, 0.15, 0.85), (2, 0.15, 0.85)], 1: [(0, 0.72, 0.7)]])
        let r = try read(photograph(page, corners: warped, size: frame), withImages: false)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: nil, needsReview: true), "two filled: \(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 0, needsReview: true), "faint: \(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: nil, needsReview: false), "blank: \(r.darkness[id(2)] ?? [])")
        // With pictures: the two unclear questions are cut out (prompt and bubbles) for the teacher; the clear one isn't.
        let full = try read(photograph(page, corners: warped, size: frame))
        for i in [0, 1] {
            let region = try XCTUnwrap(layout.page(1)?.region(for: id(i)))
            let jpeg = try XCTUnwrap(full.images[id(i)], "question \(i + 1)")
            let img = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual(CGFloat(img.width), (region.frame.width + 16) * full.imageScale, accuracy: 2)
        }
        XCTAssertNil(full.images[id(2)])
    }

    func testTicksAndCrossesCount() throws {
        let page = layout.page(1)!
        func bubble(_ item: Int, _ option: Int) -> TestLayout.Bubble { page.region(for: id(item))!.bubbles[option] }
        let image = try XCTUnwrap(try TestPageArt.render(page: page, of: layout, testNumber: copy.testNumber, card: copy.card, period: copy.period,
                                                         studentName: "Ada Lovelace", className: "3rd Period", scale: 2) { ctx in
            ctx.setStrokeColor(gray: 0.25, alpha: 1)
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            func tick(_ b: TestLayout.Bubble) {
                let c = b.center, r = b.radius
                ctx.move(to: CGPoint(x: c.x - r * 0.8, y: c.y - r * 0.1))
                ctx.addLine(to: CGPoint(x: c.x - r * 0.15, y: c.y + r * 0.75))
                ctx.addLine(to: CGPoint(x: c.x + r * 1.1, y: c.y - r * 1.3))
                ctx.strokePath()
            }
            func cross(_ b: TestLayout.Bubble) {
                let c = b.center, r = b.radius
                ctx.move(to: CGPoint(x: c.x - r, y: c.y - r)); ctx.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
                ctx.move(to: CGPoint(x: c.x - r, y: c.y + r)); ctx.addLine(to: CGPoint(x: c.x + r, y: c.y - r))
                ctx.strokePath()
            }
            tick(bubble(0, 1))
            cross(bubble(1, 1))
            tick(bubble(2, 0)); tick(bubble(2, 1))
        })
        let r = try read(photograph(image, corners: warped, size: frame), withImages: false)
        XCTAssertEqual(r.choices[id(0)], BubbleRead(choice: 1, needsReview: false), "tick: \(r.darkness[id(0)] ?? [])")
        XCTAssertEqual(r.choices[id(1)], BubbleRead(choice: 1, needsReview: false), "cross: \(r.darkness[id(1)] ?? [])")
        XCTAssertEqual(r.choices[id(2)], BubbleRead(choice: nil, needsReview: true), "two ticks: \(r.darkness[id(2)] ?? [])")
    }

    func testClassifyStrokes() {
        // A filled bubble decides as before, whatever else is ticked; a lone tick is an answer; ticks in two need a look.
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.7, 0.1], strokes: [0.2, 0.9, 0]), BubbleRead(choice: 1, needsReview: false))
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.12, 0.1], strokes: [0, 0.15, 0]), BubbleRead(choice: 1, needsReview: false))
        XCTAssertEqual(PaperPageReader.classify([0.12, 0.12, 0.1], strokes: [0.15, 0.12, 0]), BubbleRead(choice: nil, needsReview: true))
        XCTAssertEqual(PaperPageReader.classify([0.1, 0.1, 0.1], strokes: [0, 0.01, 0]), BubbleRead(choice: nil, needsReview: false))
    }

    func testLaterPagesAndOtherPages() throws {
        XCTAssertGreaterThan(layout.pageCount, 1)
        let last = layout.pageCount
        let lastItems = layout.page(last)!.regions.filter(\.kind.isBubbled)
        let index = test.items.firstIndex { $0.id == lastItems.first?.itemId }
        let page = printed(page: last, marks: index.map { [$0: [(1, 0.15, 0.85)]] } ?? [:])
        let r = try read(photograph(page, corners: warped, size: frame))
        XCTAssertEqual(r.page, last)
        if let index { XCTAssertEqual(r.choices[id(index)]?.choice, 1) }
        // A page nobody is scanning.
        guard case .failure(.noLayout(let other)) = PaperPageReader.read(page, layout: { _ in nil }) else { return XCTFail("expected no layout") }
        XCTAssertEqual(other, TestPageID(testNumber: 4, card: 17, period: 3, page: last))
        // A page the test doesn't have (it was shortened after printing).
        let short = TestLayout(test: PaperTest(courseId: UUID(), name: "Short"))
        guard case .failure(.noSuchPage(let missing)) = PaperPageReader.read(page, layout: { _ in short }) else { return XCTFail("expected no page") }
        XCTAssertEqual(missing.page, last)
        // Nothing in view.
        let blank = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: 0)!
        blank.setFillColor(gray: 1, alpha: 1)
        blank.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        guard case .failure(.noCodes) = PaperPageReader.read(blank.makeImage()!, layout: { _ in self.layout }) else { return XCTFail() }
    }

    func testNeedsAllFourCorners() throws {
        // A thumb over one corner code.
        let page = printed(marks: [0: [(1, 0.15, 0.85)]])
        let photo = photograph(page, corners: warped, size: frame) { ctx in
            ctx.setFillColor(red: 0.8, green: 0.6, blue: 0.5, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: self.warped[3].x - 150, y: self.warped[3].y - 160, width: 150, height: 150))
        }
        guard case .failure(.tooFewCorners(found: 3)) = PaperPageReader.read(photo, layout: layoutFor) else { return XCTFail("expected 3 corners") }
        // An unnamed preview copy has no card or period codes, so it can't be scanned.
        let preview = printed(numbers: (4, nil, nil), marks: [:])
        guard case .failure(.tooFewCorners(found: 2)) = PaperPageReader.read(preview, layout: layoutFor) else { return XCTFail("expected 2 corners") }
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
        let src = TestLayout.Corner.allCases.map { CGPoint(x: TestLayout.codeRect($0).midX, y: TestLayout.codeRect($0).midY) }
        let dst = [CGPoint(x: 100, y: 80), CGPoint(x: 900, y: 120), CGPoint(x: 60, y: 1100), CGPoint(x: 950, y: 1000)]
        let h = try XCTUnwrap(PageTransform(from: src, to: dst))
        for (s, d) in zip(src, dst) {
            XCTAssertEqual(h.apply(s).x, d.x, accuracy: 0.001)
            XCTAssertEqual(h.apply(s).y, d.y, accuracy: 0.001)
        }
        let a = try XCTUnwrap(PageTransform(from: Array(src.prefix(3)), to: Array(dst.prefix(3))))
        for (s, d) in zip(src.prefix(3), dst.prefix(3)) { XCTAssertEqual(a.apply(s).x, d.x, accuracy: 0.001) }
    }

    /// A camera still (12 MP, page filling most of it, with sensor noise) of pages whose answer boxes are
    /// written full: the written answers come out at 216 dpi, small enough to sync over Bluetooth.
    /// Measured (KB, fill-in / short answer / full essay box): 144 dpi at quality 0.75 was 17 / 90 / 262 with
    /// noise and 13 / 47 / 164 without; 216 dpi, paper whitened, quality 0.6 is 15 / 60 / 201 and 16 / 56 / 189.
    func testWrittenAnswersFromACameraStill() throws {
        let size = CGSize(width: 3024, height: 4032)
        let corners = [CGPoint(x: 260, y: 230), CGPoint(x: 2800, y: 290), CGPoint(x: 200, y: 3640), CGPoint(x: 2860, y: 3700)]
        for pageNo in 1...layout.pageCount {
            let page = layout.page(pageNo)!
            let printed = try XCTUnwrap(TestPageArt.render(page: page, of: layout, testNumber: 4, card: 17, period: 3,
                                                           studentName: "Ada Lovelace", className: "3rd Period", scale: 5) { ctx in
                let font = CTFontCreateWithName("Noteworthy-Light" as CFString, 13, nil)
                for r in page.regions where r.answerRect != nil {
                    let box = r.answerRect!
                    var y = box.minY + 16, line = 0
                    while y < box.maxY - 4 {
                        let text = line % 2 == 0 ? "Because the senate lost control of the army and Caesar crossed" : "the Rubicon, then Augustus kept the old titles but held power."
                        let s = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                              NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.15, alpha: 1)])
                        ctx.saveGState()
                        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                        ctx.textPosition = CGPoint(x: box.minX + 8, y: y)
                        CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
                        ctx.restoreGState()
                        y += 22; line += 1
                    }
                }
            })
            let clean = photograph(printed, corners: corners, size: size)
            let noisy = CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.04, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.04, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0.04, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -0.02, y: -0.02, z: -0.02, w: 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: CIImage(cgImage: clean)])
            let photo = try XCTUnwrap(CIContext().createCGImage(noisy, from: CGRect(origin: .zero, size: size)))
            let r = try PaperPageReader.read(photo, layout: { _ in self.layout }, withImages: true).get()
            XCTAssertEqual(r.imageScale, PaperPageReader.maxImageScale)
            for region in page.regions where region.answerRect != nil {
                let jpeg = try XCTUnwrap(r.images[region.itemId])
                let img = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
                XCTAssertEqual(CGFloat(img.width), (region.answerRect!.width + 16) * 3, accuracy: 2)
                XCTAssertLessThan(jpeg.count, 250_000, "page \(pageNo) \(region.kind): \(jpeg.count / 1024) KB")
                print("CUTOUT page \(pageNo) \(region.kind): \(img.width)x\(img.height) px, \(jpeg.count / 1024) KB")
            }
        }
    }

    func testImageScaleFollowsThePhoto() throws {
        let s = TestLayout.pageSize
        let page = [CGPoint(x: 0, y: 0), CGPoint(x: s.width, y: 0), CGPoint(x: 0, y: s.height), CGPoint(x: s.width, y: s.height)]
        func scale(_ k: CGFloat) -> CGFloat {
            PaperPageReader.imageScale(for: PageTransform(from: page, to: page.map { CGPoint(x: $0.x * k + 40, y: $0.y * k + 30) })!)
        }
        XCTAssertEqual(scale(1.5), 2)   // a small frame: no smaller than the bubbles' page
        XCTAssertEqual(scale(2.6), 2.5) // in quarters
        XCTAssertEqual(scale(4.4), 3)   // a still: capped at 216 dpi
    }
}
