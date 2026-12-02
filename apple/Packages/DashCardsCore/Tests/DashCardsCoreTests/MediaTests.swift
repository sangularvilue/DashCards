import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DashCardsCore

/// Pictures on questions: bringing them in, storing them by content, laying them out on paper (and
/// scanning those pages), and carrying them through sync, shared files and backups.
final class MediaTests: XCTestCase {
    var root: URL!
    var saved: MediaStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("media-tests-\(UUID().uuidString)")
        saved = MediaStore.shared
        MediaStore.shared = MediaStore(folder: root.appendingPathComponent("Media"))
    }

    override func tearDownWithError() throws {
        MediaStore.shared = saved
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Pictures to work with

    static func bitmap(_ w: Int, _ h: Int, draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        draw(ctx)
        return ctx.makeImage()!
    }

    /// Line art: a triangle on white.
    static func diagram(_ w: Int = 1200, _ h: Int = 700) -> CGImage {
        bitmap(w, h) { ctx in
            ctx.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.49, blue: 0.48, alpha: 1))
            ctx.setLineWidth(8)
            ctx.move(to: CGPoint(x: w / 5, y: h / 5)); ctx.addLine(to: CGPoint(x: w * 4 / 5, y: h / 5)); ctx.addLine(to: CGPoint(x: w / 5, y: h * 4 / 5))
            ctx.closePath(); ctx.strokePath()
        }
    }

    /// Photo-like: gradients and grain everywhere.
    static func photo(_ w: Int = 900, _ h: Int = 1300, seed: UInt64 = 1) -> CGImage {
        bitmap(w, h) { ctx in
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.98, green: 0.7, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.1, green: 0.2, blue: 0.5, alpha: 1)] as CFArray,
                               locations: [0, 1])!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w / 3, y: h), options: [])
            var s = seed
            for _ in 0..<40000 {
                s = s &* 6364136223846793005 &+ 1442695040888963407
                let x = Int(s >> 33) % w, y = Int(s >> 13) % h
                ctx.setFillColor(gray: CGFloat(s & 0xFF) / 255, alpha: 0.15)
                ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
    }

    /// A JPEG with EXIF (GPS, a camera, a date) and an orientation tag, like a phone photo.
    static func cameraJPEG(_ image: CGImage, orientation: Int = 6) -> Data {
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "PhoneCo", kCGImagePropertyTIFFModel: "Phone 9"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:01 09:30:00"],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    func store(_ image: CGImage) throws -> QuestionImage {
        try MediaStore.shared.save(XCTUnwrap(MediaImport.prepare(image)))
    }

    // MARK: Model

    func testOldDataDecodesWithoutPictures() throws {
        let q = try JSONDecoder().decode(Question.self, from: Data(#"{"id":"\#(UUID())","text":"2+2?","options":["3","4"],"correct":1,"tags":[]}"#.utf8))
        XCTAssertNil(q.image)
        let item = try JSONDecoder().decode(TestItem.self, from: Data("""
            {"id":"\(UUID())","kind":"multipleChoice","prompt":"P","options":["a","b"],"correct":0,"acceptedAnswers":[],"points":1,
             "answerLines":0,"rubric":[],"topics":[]}
            """.utf8))
        XCTAssertNil(item.image)
    }

    func testPictureRoundTripsWithQuestionsAndItems() throws {
        let img = QuestionImage(name: String(repeating: "a", count: 64) + ".png", width: 800, height: 600, alt: "A right triangle")
        let q = Question(text: "Find c", options: ["5", "7"], correct: 0, image: img)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(q)), q)
        let item = TestItem(kind: .shortAnswer, prompt: "Explain", image: img)
        XCTAssertEqual(try JSONDecoder().decode(TestItem.self, from: JSONEncoder().encode(item)), item)
        var lib = Library()
        lib.questionSets = [QuestionSet(courseId: UUID(), name: "Q", questions: [q])]
        lib.tests = [PaperTest(courseId: UUID(), name: "T", items: [item])]
        lib.lessons = [Lesson(courseId: UUID(), name: "L", items: [.question(Question(text: "x", options: ["a", "b"], correct: nil, image: img))])]
        XCTAssertEqual(lib.mediaNames, [img.name])
        let again = try Library.decode(lib.encoded())
        XCTAssertEqual(again.questionSets[0].questions[0].image, img)
        XCTAssertEqual(img.altText, "A right triangle")
        XCTAssertEqual(img.aspect, 800.0 / 600.0, accuracy: 0.0001)
    }

    // MARK: Bringing pictures in

    func testDiagramsStayPNGAndPhotosBecomeJPEG() throws {
        let d = try XCTUnwrap(MediaImport.prepare(Self.diagram()))
        XCTAssertTrue(d.isPNG)
        XCTAssertTrue(d.name.hasSuffix(".png"))
        let p = try XCTUnwrap(MediaImport.prepare(Self.photo()))
        XCTAssertFalse(p.isPNG)
        XCTAssertTrue(p.name.hasSuffix(".jpg"))
        XCTAssertTrue(MediaName.matches(p.data, name: p.name))
    }

    func testBigPicturesAreScaledDown() throws {
        let p = try XCTUnwrap(MediaImport.prepare(Self.photo(4000, 3000)))
        XCTAssertEqual(p.width, 2400)
        XCTAssertEqual(p.height, 1800)
        let small = try XCTUnwrap(MediaImport.prepare(Self.diagram(300, 200)))
        XCTAssertEqual(small.width, 300)
    }

    func testCameraPhotosLoseTheirMetadataAndStandUpright() throws {
        let jpeg = Self.cameraJPEG(Self.photo(800, 600), orientation: 6) // stored landscape, shown portrait
        let src = CGImageSourceCreateWithData(jpeg as CFData, nil)!
        let before = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        XCTAssertNotNil(before[kCGImagePropertyGPSDictionary], "the test photo should carry GPS")

        let p = try XCTUnwrap(MediaImport.prepare(jpeg))
        XCTAssertEqual(p.width, 600)
        XCTAssertEqual(p.height, 800)
        let out = CGImageSourceCreateWithData(p.data as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(out, 0, nil) as! [CFString: Any]
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertNil((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake])
        XCTAssertNil((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual((props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, 1)
        XCTAssertNil(p.data.range(of: Data("PhoneCo".utf8)))
    }

    func testPDFFirstPageBecomesAPicture() throws {
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let ctx = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 50, y: 50, width: 100, height: 100))
        ctx.endPDFPage()
        ctx.closePDF()
        let p = try XCTUnwrap(MediaImport.prepare(pdf as Data))
        XCTAssertEqual(p.width, 2400)
        XCTAssertEqual(p.height, 1800)
        XCTAssertTrue(p.isPNG)
        XCTAssertNil(MediaImport.prepare(Data("not a picture".utf8)))
    }

    func testTheStoreKeepsOneCopyOfEachPicture() throws {
        let a = try store(Self.diagram())
        let b = try store(Self.diagram())
        XCTAssertEqual(a, b)
        let files = try FileManager.default.contentsOfDirectory(atPath: MediaStore.shared.folder.path)
        XCTAssertEqual(files, [a.name])
        XCTAssertNotNil(MediaStore.shared.image(a.name, maxPixels: 100))
        XCTAssertLessThanOrEqual(MediaStore.shared.image(a.name, maxPixels: 100).map { max($0.width, $0.height) } ?? 999, 128)
        XCTAssertEqual(MediaStore.shared.image(a.name)?.width, 1200)
    }

    func testTheStoreRefusesBadNamesAndWrongBytes() throws {
        let p = try XCTUnwrap(MediaImport.prepare(Self.diagram()))
        XCTAssertThrowsError(try MediaStore.shared.write(p.data, name: "../../evil.png"))
        XCTAssertThrowsError(try MediaStore.shared.write(p.data, name: String(repeating: "0", count: 64) + ".png"))
        XCTAssertThrowsError(try MediaStore.shared.write(p.data, name: p.name.uppercased()))
        XCTAssertNoThrow(try MediaStore.shared.write(p.data, name: p.name))
        for bad in ["", "x.png", "../" + p.name, p.name + "/x", p.name.replacingOccurrences(of: ".png", with: ".pdf"), "." + p.name] {
            XCTAssertFalse(MediaName.isValid(bad), bad)
        }
        XCTAssertNil(MediaStore.shared.data("../library.json"))
    }

    // MARK: Paper tests

    func pictureTest() throws -> PaperTest {
        let wide = try store(Self.diagram(1600, 900))
        let tall = try store(Self.photo(900, 1300))
        var t = PaperTest(courseId: UUID(), name: "Triangles", instructions: "Answer every question.")
        t.items = [
            TestItem(kind: .multipleChoice, prompt: "What is c?", options: ["5 cm", "7 cm", "12 cm", "25 cm"], correct: 0, image: wide),
            TestItem(kind: .trueFalse, prompt: "The sun is rising.", correct: 1, image: tall),
            TestItem(kind: .multipleChoice, prompt: "A right angle?", options: ["45°", "90°", "180°"], correct: 1),
            TestItem(kind: .shortAnswer, prompt: "How did you find c?", acceptedAnswers: ["Pythagoras"], points: 2, image: wide),
            TestItem(kind: .fillInBlank, prompt: "A triangle has ___ sides.", acceptedAnswers: ["3"], image: tall),
            TestItem(kind: .essay, prompt: "Prove it.", points: 6, image: wide),
            TestItem(kind: .multipleChoice, prompt: "Sides of a square?", options: ["2", "3", "4", "5"], correct: 2, image: tall),
        ]
        return t
    }

    /// Pictures sit inside the content area, between their prompt and their answers, and never touch a bubble
    /// (with the margin the reader samples paper from), an answer box (with its cut-out margin) or a corner code.
    func assertClear(_ layout: TestLayout, file: StaticString = #filePath, line: UInt = #line) {
        for page in layout.pages {
            for pic in page.pictures {
                XCTAssertTrue(TestLayout.contentRect.contains(pic.rect), "page \(page.number): \(pic.rect)", file: file, line: line)
                XCTAssertLessThanOrEqual(pic.rect.height, TestLayout.pictureMaxHeight * 1.3 + 0.5, file: file, line: line)
                for corner in TestLayout.Corner.allCases {
                    let code = TestLayout.codeRect(corner).insetBy(dx: -TestLayout.codeQuietZone, dy: -TestLayout.codeQuietZone)
                    XCTAssertFalse(pic.rect.intersects(code), file: file, line: line)
                }
                for region in page.regions {
                    for b in region.bubbles {
                        XCTAssertFalse(pic.rect.intersects(b.rect.insetBy(dx: -14, dy: -8)), "page \(page.number) picture over a bubble", file: file, line: line)
                    }
                    if let box = region.answerRect {
                        XCTAssertFalse(pic.rect.intersects(box.insetBy(dx: -8, dy: -8)), "page \(page.number) picture over an answer box", file: file, line: line)
                    }
                }
                for l in page.lines {
                    XCTAssertFalse(pic.rect.insetBy(dx: 0.5, dy: 0.5).intersects(l.frame(height: layout.metrics.lineHeight * 0.8).offsetBy(dx: 0, dy: layout.metrics.lineHeight * 0.1)),
                                   "page \(page.number) picture over “\(l.text)”", file: file, line: line)
                }
                // The picture belongs to its question: under its prompt, inside its frame.
                if let region = page.region(for: pic.itemId) {
                    XCTAssertTrue(region.frame.insetBy(dx: -0.5, dy: -0.5).contains(pic.rect), file: file, line: line)
                }
            }
        }
    }

    func testPicturesAreLaidOutClearOfAnswersAndCodes() throws {
        let t = try pictureTest()
        for density in TestPrintSettings.Density.allCases {
            for style in [StudentPrintStyle.standard, StudentPrintStyle(largePrint: true), StudentPrintStyle(dyslexicFont: true)] {
                let layout = TestLayout(test: t, settings: TestPrintSettings(density: density), style: style)
                assertClear(layout)
                // Every picture is printed once, on the page of its question's prompt.
                XCTAssertEqual(layout.pages.flatMap(\.pictures).map(\.itemId), t.items.filter { $0.image != nil }.map(\.id))
            }
        }
        let layout = TestLayout(test: t)
        let wide = try XCTUnwrap(layout.pages.flatMap(\.pictures).first)
        XCTAssertEqual(wide.rect.width / wide.rect.height, 1600.0 / 900.0, accuracy: 0.02)
        XCTAssertLessThanOrEqual(wide.rect.width, TestLayout.pictureMaxWidth)
        // Same test, same layout on another device (from the stored size, not the file).
        MediaStore.shared = MediaStore(folder: root.appendingPathComponent("Empty"))
        XCTAssertEqual(TestLayout(test: t).pages, layout.pages)
    }

    func testManyPicturesBreakOntoNewPages() throws {
        let tall = try store(Self.photo(900, 1300))
        let t = PaperTest(courseId: UUID(), name: "Pictures", items: (1...9).map {
            TestItem(kind: .multipleChoice, prompt: "Question \($0)", options: ["a", "b", "c", "d"], correct: 0, image: tall)
        })
        let layout = TestLayout(test: t)
        XCTAssertGreaterThanOrEqual(layout.pageCount, 4)
        assertClear(layout)
        for page in layout.pages {
            // A picture never leaves its bubbles behind on another page.
            for pic in page.pictures { XCTAssertNotNil(page.region(for: pic.itemId)) }
            XCTAssertLessThanOrEqual(page.regions.map(\.frame.maxY).max() ?? 0, TestLayout.contentRect.maxY)
        }
    }

    /// Print pages with pictures, fill bubbles, read them back: the pictures don't confuse the reader.
    func testPagesWithPicturesScanCorrectly() throws {
        let t = try pictureTest()
        let layout = TestLayout(test: t)
        let marks: [UUID: Int] = [t.items[0].id: 0, t.items[1].id: 1, t.items[2].id: 2, t.items[6].id: 3]
        var read = 0
        for page in layout.pages {
            let image = try XCTUnwrap(TestPageArt.render(page: page, of: layout, testNumber: 3, card: 12, period: 2, studentName: "Ada", scale: 2) { ctx in
                for r in page.regions { if let o = marks[r.itemId] {
                    let b = r.bubbles[o]
                    ctx.setFillColor(gray: 0.12, alpha: 1)
                    ctx.fillEllipse(in: b.rect.insetBy(dx: b.radius * 0.12, dy: b.radius * 0.16))
                } }
            })
            // The picture was really drawn (not the "not on this device" frame).
            if let pic = page.pictures.first {
                XCTAssertTrue(isColourful(image, in: pic.rect, scale: 2), "page \(page.number): the picture is drawn")
            }
            switch PaperPageReader.read(image, layout: { _ in layout }) {
            case .success(let r):
                XCTAssertEqual(r.id, TestPageID(testNumber: 3, card: 12, period: 2, page: page.number))
                for region in page.regions where region.kind.isBubbled {
                    XCTAssertEqual(r.choices[region.itemId], BubbleRead(choice: marks[region.itemId], needsReview: false), "question \(region.number)")
                    read += 1
                }
            case .failure(let e):
                XCTFail("page \(page.number): \(e)")
            }
        }
        XCTAssertEqual(read, 4)
    }

    /// Somewhere in the picture's rect is a clearly coloured pixel (the "not on this device" frame is grey).
    func isColourful(_ image: CGImage, in rect: CGRect, scale: CGFloat) -> Bool {
        let n = 48
        guard let crop = image.cropping(to: CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)),
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: n * n * 4)
        return (0..<(n * n)).contains { abs(Int(p[$0 * 4]) - Int(p[$0 * 4 + 2])) > 40 }
    }

    func testResultsSheetsWithPicturesStillDraw() throws {
        let t = try pictureTest()
        let url = root.appendingPathComponent("results.pdf")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try TestResultsSheet.write(test: t, title: t.name, className: "3rd", rows: [], to: url)
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 100)
    }

    // MARK: Travelling

    func testSyncMessagesCarryPicturesCheckedByName() throws {
        let p = try XCTUnwrap(MediaImport.prepare(Self.diagram()))
        let list = SyncMessage.mediaList([p.name, "../x.png"])
        XCTAssertEqual(try SyncMessage(list.encoded()), .mediaList([p.name]))
        let file = SyncMessage.mediaFile(name: p.name, data: p.data)
        XCTAssertEqual(try SyncMessage(file.encoded()), file)
        // Bytes that don't match their name are refused.
        var bad = p.data
        bad[bad.count / 2] ^= 0xFF
        XCTAssertThrowsError(try SyncMessage(SyncMessage.mediaFile(name: p.name, data: bad).encoded()))
    }

    func testSharedFilesCarryTheirPictures() throws {
        let wide = try store(Self.diagram())
        let tall = try store(Self.photo())
        let missing = QuestionImage(name: String(repeating: "b", count: 64) + ".jpg", width: 10, height: 10)
        var file = SharedFile(title: "Pack", contents: [
            .quiz(SharedQuiz(name: "Q", questions: [Question(text: "a", options: ["1", "2"], correct: 0, image: wide),
                                                    Question(text: "b", options: ["1", "2"], correct: 0, image: missing)])),
            .test(ModuleTest(name: "T", items: [TestItem(kind: .shortAnswer, prompt: "c", image: tall)])),
            .presentation(SharedPresentation(name: "P", folder: "p1", items: [PresentationItem(type: .question, question: Question(text: "d", options: ["x", "y"], correct: nil, image: wide))],
                                             quizzes: [])),
        ])
        // Writing without the pictures attached is refused rather than making a broken file.
        XCTAssertThrowsError(try file.archive())
        file.attachMedia { MediaStore.shared.data($0) }
        XCTAssertEqual(Set(file.media.keys), [wide.name, tall.name])
        XCTAssertNil(file.quizzes[0].questions[1].image, "a picture not on this device goes off its question")
        let data = try file.archive()
        let back = try SharedFile.read(data)
        XCTAssertEqual(back.media, file.media)
        XCTAssertEqual(back.contents, file.contents)
        XCTAssertEqual(back.mediaNames, [wide.name, tall.name])

        // Adding it to a course keeps the references (the app writes `media` into the store first).
        var lib = Library()
        let (course, _) = lib.addCourse(name: "Maths", firstClassName: "1", pastedNames: "")
        lib.addShared(back, to: course.id)
        XCTAssertEqual(lib.mediaNames, [wide.name, tall.name])
    }

    func testSharedFilesWithBadPicturesAreRefused() throws {
        let wide = try store(Self.diagram())
        func file(named name: String) -> SharedFile {
            SharedFile(title: "Pack", contents: [.quiz(SharedQuiz(name: "Q", questions: [
                Question(text: "a", options: ["1", "2"], correct: 0, image: QuestionImage(name: name, width: 1, height: 1))]))])
        }
        // A manifest naming a path outside the media folder.
        var evil = file(named: "../../evil.png")
        evil.media = ["../../evil.png": Data([1, 2, 3])]
        XCTAssertThrowsError(try evil.archive()) { XCTAssertEqual($0 as? SharedFileError, .badPath("../../evil.png")) }
        // Bytes that don't match their name.
        var good = file(named: wide.name)
        good.attachMedia { MediaStore.shared.data($0) }
        var archive = try good.archive()
        let pd = MediaStore.shared.data(wide.name)!
        let at = try XCTUnwrap(archive.range(of: pd.prefix(64)))
        archive[at.lowerBound + 40] ^= 0xFF
        XCTAssertThrowsError(try SharedFile.read(archive))
        // A picture missing from the archive.
        var noMedia = good
        noMedia.media = [:]
        XCTAssertThrowsError(try noMedia.archive())
    }

    func testModulesCantCarryPictures() throws {
        let img = QuestionImage(name: String(repeating: "c", count: 64) + ".png", width: 5, height: 5)
        let m = DashModule(id: "m", title: "M", summary: "", subject: "", level: nil, author: "", license: "CC BY 4.0", quizzes: [], tests: [ModuleTest(name: "T", items: [TestItem(kind: .essay, prompt: "p", image: img)])])
        XCTAssertTrue(SharedFile(module: m).mediaNames.isEmpty)
    }

    func testBackupsCarryPictures() throws {
        let folders = BackupFolders(scans: root.appendingPathComponent("Scans"), slides: root.appendingPathComponent("Slides"),
                                    media: MediaStore.shared.folder)
        let wide = try store(Self.diagram())
        let tall = try store(Self.photo())
        var lib = Library.sample()
        lib.questionSets[0].questions[0].image = wide
        lib.tests = [PaperTest(courseId: lib.courses[0].id, name: "T", items: [TestItem(kind: .essay, prompt: "p", image: tall),
                                                                             TestItem(kind: .essay, prompt: "q", image: wide)])]
        lib.stampChanges(from: Library(), at: 5)
        let inv = Backup.inventory(of: lib, in: folders)
        XCTAssertEqual(inv.pictures, 2)
        XCTAssertEqual(Set(inv.items.filter { $0.kind == .media }.map(\.path)), [wide.name, tall.name])
        XCTAssertTrue(inv.summary(includingFiles: true).contains("2 question pictures"), inv.summary(includingFiles: true))

        let url = root.appendingPathComponent("b.dashcardsbackup")
        XCTAssertEqual(try Backup.write(lib, files: inv.items, from: folders, to: url, passphrase: nil), 2)
        let archive = try Backup.read(at: url, passphrase: nil)
        XCTAssertEqual(archive.pictures, 2)
        let fresh = BackupFolders(scans: root.appendingPathComponent("new/Scans"), slides: root.appendingPathComponent("new/Slides"))
        XCTAssertEqual(fresh.media, root.appendingPathComponent("new/Media", isDirectory: true))
        let r = try archive.restore(into: fresh, plan: Backup.plan(current: Library(), backup: archive.library, mode: .replace))
        XCTAssertEqual(r, RestoreResult(written: 2, kept: 0, rejected: 0))
        XCTAssertEqual(try Data(contentsOf: fresh.url(.media, wide.name)), MediaStore.shared.data(wide.name))
        // Again: the pictures are already there (same name, same bytes), so they're kept.
        let again = try archive.restore(into: fresh, plan: Backup.plan(current: archive.library, backup: archive.library, mode: .add))
        XCTAssertEqual(again.written, 0)

        // A picture whose bytes don't match its name never gets written.
        try Data("not the picture".utf8).write(to: folders.url(.media, tall.name))
        let url2 = root.appendingPathComponent("b2.dashcardsbackup")
        try Backup.write(lib, files: Backup.inventory(of: lib, in: folders).items, from: folders, to: url2, passphrase: nil)
        let other = BackupFolders(scans: root.appendingPathComponent("o/Scans"), slides: root.appendingPathComponent("o/Slides"))
        let a2 = try Backup.read(at: url2, passphrase: nil)
        let r2 = try a2.restore(into: other, plan: Backup.plan(current: Library(), backup: a2.library, mode: .replace))
        XCTAssertEqual(r2.rejected, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.url(.media, tall.name).path))
    }

    func testCopiesShareTheSamePicture() throws {
        let wide = try store(Self.diagram())
        var lib = Library()
        let (course, _) = lib.addCourse(name: "Maths", firstClassName: "1", pastedNames: "")
        lib.addQuestionSet(to: course.id, name: "Q", questions: [Question(text: "a", options: ["1", "2"], correct: 0, image: wide)])
        var copy = lib.questionSets[0]
        copy.id = UUID()
        lib.questionSets.append(copy)
        XCTAssertEqual(lib.mediaNames, [wide.name])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: MediaStore.shared.folder.path).count, 1)
    }
}
