import CoreGraphics
import Foundation
import ImageIO
import DashCardsCore

/// Reads photographed pages of a paper test and records them. The reading
/// itself (corner codes, straightening, bubbles, cut-outs) is PaperPageReader
/// in DashCardsCore, where it's tested against printed pages.
///
/// Privacy: frames are read and thrown away. Only the written-answer boxes (and
/// bubbled questions the scanner wasn't sure of, so the teacher can see the marks)
/// are kept, as JPEGs in TestScanStore, on this device.
enum TestPageReader {
    /// What a read page belongs to: the test (by its number in the course), the class (by period)
    /// and the student (by card in that class), with the layout their copy was printed with.
    struct Owner {
        var test: PaperTest
        var classId: UUID
        var enrollment: Enrollment
        var layout: TestLayout
    }

    static func owner(of id: TestPageID, courseId: UUID, in lib: Library) -> Owner? {
        guard let test = lib.test(number: id.testNumber, in: courseId),
              let cls = lib.classGroup(period: id.period, in: courseId),
              let e = lib.roster(cls.id).first(where: { $0.card == id.card }) else { return nil }
        return Owner(test: test, classId: cls.id, enrollment: e, layout: TestPDF.layout(test, studentId: e.studentId, in: lib))
    }

    /// Reads one camera frame or photo of a page of any test in the course.
    /// - withImages: also cut out the written answers (slower; do it once a read is steady).
    static func read(_ image: CGImage, courseId: UUID, library lib: Library, withImages: Bool = true) -> Result<TestPageRead, TestPageReadFailure> {
        PaperPageReader.read(image, layout: { owner(of: $0, courseId: courseId, in: lib)?.layout }, withImages: withImages)
    }

    /// Saves a read page: written answers become images on this device, bubbles become choices
    /// (scored against the key). Rescanning a page replaces its pictures and bubbles; grades
    /// the teacher already gave stay unless what was read changed.
    @MainActor @discardableResult
    static func record(_ read: TestPageRead, owner: Owner, store: LibraryStore) -> TestSubmission? {
        let test = owner.test, layout = owner.layout, classId = owner.classId, enrollmentId = owner.enrollment.id
        return store.update { lib -> TestSubmission in
            let submission: TestSubmission
            if let s = lib.submission(test: test.id, enrollment: enrollmentId) {
                submission = s
            } else {
                submission = TestSubmission(testId: test.id, classId: classId, enrollmentId: enrollmentId)
                lib.save(submission)
            }
            var images = [UUID: String]()
            for (itemId, jpeg) in read.images {
                let partCount = layout.pages.reduce(0) { n, p in n + p.regions.filter { $0.itemId == itemId }.count }
                if partCount <= 1 {
                    images[itemId] = try TestScanStore.save(jpeg, submission: submission.id, item: itemId)
                } else {
                    images[itemId] = try saveLongAnswer(jpeg, part: read.parts[itemId] ?? 0, of: partCount, submission: submission.id, item: itemId)
                }
            }
            return lib.recordScan(test: test, enrollmentId: enrollmentId, classId: classId, page: read.page,
                                  choices: read.choices.mapValues { (choice: $0.choice, needsReview: $0.needsReview) }, images: images)
        }
    }

    /// An answer that runs over several pages: keeps each page's part, and stores all the parts
    /// scanned so far stacked top to bottom as the item's one picture.
    private static func saveLongAnswer(_ jpeg: Data, part: Int, of count: Int, submission: UUID, item: UUID) throws -> String {
        func partPath(_ i: Int) -> String { "\(submission.uuidString)/\(item.uuidString)-part\(i + 1).jpg" }
        let url = TestScanStore.url(for: partPath(part))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
        let parts: [CGImage] = (0..<count).compactMap { i in
            guard let data = try? Data(contentsOf: TestScanStore.url(for: partPath(i))),
                  let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard parts.count > 1, let stacked = stack(parts), let data = PaperPageReader.jpeg(stacked) else {
            return try TestScanStore.save(jpeg, submission: submission, item: item)
        }
        return try TestScanStore.save(data, submission: submission, item: item)
    }

    /// Parts scanned at different resolutions (an older 144 dpi part, a 216 dpi one) are drawn the same width.
    private static func stack(_ images: [CGImage]) -> CGImage? {
        let w = images.map(\.width).max() ?? 0
        func height(_ img: CGImage) -> Int { img.width > 0 ? Int((Double(img.height) * Double(w) / Double(img.width)).rounded()) : 0 }
        let h = images.reduce(0) { $0 + height($1) }
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var top = h // CoreGraphics is bottom-up: the first part goes at the top.
        ctx.interpolationQuality = .high
        for img in images {
            top -= height(img)
            ctx.draw(img, in: CGRect(x: 0, y: top, width: w, height: height(img)))
        }
        return ctx.makeImage()
    }
}
