import AVFoundation
import SwiftUI
import DashCardsCore
#if os(iOS)
import AudioToolbox
#else
import AppKit
#endif

/// Scan a class's paper tests with this device's camera: hold each page in view
/// and it's read by itself. Shown as a sheet.
struct TestScanView: View {
    let testId: UUID
    let classId: UUID

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var scanner = CameraScanner()
    @State private var status = Status.looking
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    /// The last steady read, waiting for a second one that matches.
    @State private var pending: TestPageRead?
    /// The page just recorded, while it's still in view (so it isn't recorded again and again).
    @State private var holding: String?
    @State private var emptyReads = 0
    @State private var cameraId: String?

    enum Status: Equatable {
        case looking, partial(Int), reading, holding(String), otherTest, blankCopy, notInClass, noSuchPage
    }

    private var test: PaperTest? { store.library.test(testId) }
    private var roster: [Enrollment] { store.library.roster(classId) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let test {
                let layout = TestPDF.layout(test, studentId: nil, in: store.library)
                GeometryReader { geo in
                    if geo.size.width > 720 {
                        HStack(spacing: 0) {
                            camera
                            Divider()
                            rosterList(test: test, layout: layout).frame(width: 300)
                        }
                    } else {
                        VStack(spacing: 0) {
                            camera.frame(height: max(260, geo.size.height * 0.55))
                            Divider()
                            rosterList(test: test, layout: layout)
                        }
                    }
                }
                .task(id: cameraId) { await run(layout: layout) }
            } else {
                ContentUnavailableView("This test was deleted", systemImage: "doc.questionmark")
            }
        }
        .background(Theme.window)
        #if os(macOS)
        .frame(minWidth: 940, minHeight: 620)
        #endif
        .onDisappear {
            scanner.stop()
            // Hand the camera back as it was (reading answer cards).
            scanner.setKeepsLatestFrame(false)
            scanner.setReadsCards(true)
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Scan tests").font(.system(size: 17, weight: .bold))
                Text([test?.name, store.library.classGroup(classId).map(store.library.displayName)].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            }
            Spacer()
            if scanner.cameras.count > 1 {
                Picker("Camera", selection: Binding(get: { cameraId ?? scanner.currentCamera?.uniqueID ?? "" }, set: { cameraId = $0 })) {
                    ForEach(scanner.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                .fixedSize()
            }
            Button("Done") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var camera: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(scanner: scanner, showOverlay: false)
            VStack(spacing: 8) {
                if let toast {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(Theme.right))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Text(statusText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(.black.opacity(0.65)))
                Text(scanner.errorMessage ?? "Only the written answers are kept, as pictures on this device. Nothing leaves it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.black.opacity(0.45)))
            }
            .padding(14)
            .animation(.easeOut(duration: 0.2), value: toast)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var statusText: String {
        switch status {
        case .looking: "Hold a page flat, with all four corner codes in view."
        case .partial(let n): "\(n) of 4 corners in view. Show the whole page."
        case .reading: "Reading… hold still."
        case .holding(let s): "\(s) is saved. Show the next page."
        case .otherTest: "That page is from a different test."
        case .blankCopy: "That's the blank preview copy, not a student's."
        case .notInClass: "That student isn't in this class."
        case .noSuchPage: "That page doesn't match this test. Was it changed after printing?"
        }
    }

    private func rosterList(test: PaperTest, layout: TestLayout) -> some View {
        let subs = Dictionary(store.library.submissions(for: test.id, in: classId).map { ($0.enrollmentId, $0) }, uniquingKeysWith: { a, _ in a })
        let bubbled = Set(test.items.filter(\.kind.isBubbled).map(\.id))
        let done = roster.filter { (subs[$0.id]?.pagesScanned.count ?? 0) >= layout.pageCount }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel("Students")
                Spacer()
                Text("\(done) of \(roster.count) done").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            if roster.isEmpty {
                Text("This class has no students yet.").font(.system(size: 13)).foregroundStyle(Theme.textMuted).padding(16)
            }
            List(roster) { e in
                let s = subs[e.id]
                let pages = s?.pagesScanned.count ?? 0
                let review = s.map { sub in sub.responses.filter { bubbled.contains($0.key) && $0.value.needsReview }.count } ?? 0
                HStack(spacing: 10) {
                    CardChip(number: e.card)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.name).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                        if review > 0 {
                            Label("\(review) to check", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.wrong)
                        }
                    }
                    Spacer()
                    if pages >= layout.pageCount {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.right)
                            .accessibilityLabel("all pages scanned")
                    }
                    Text("\(pages)/\(layout.pageCount)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(pages == 0 ? Theme.textFaint : Theme.text)
                        .accessibilityLabel("\(pages) of \(layout.pageCount) pages")
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
        }
        .background(Theme.window)
    }

    // MARK: Reading

    /// Starts the camera and reads a few frames a second until the sheet closes.
    private func run(layout: TestLayout) async {
        scanner.preferredPresets = [.hd4K3840x2160, .hd1920x1080]
        scanner.setReadsCards(false)
        scanner.setKeepsLatestFrame(true)
        let chosen = cameraId.flatMap { id in CameraScanner.availableCameras().first { $0.uniqueID == id } }
        await scanner.start(camera: chosen)
        let scanner = self.scanner
        while !Task.isCancelled {
            let lib = store.library, courseId = test?.courseId ?? UUID()
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { break }
            let result = await Task.detached(priority: .userInitiated) { () -> (CGImage, Result<TestPageRead, TestPageReadFailure>)? in
                guard let frame = scanner.latestFrameImage() else { return nil }
                return (frame, TestPageReader.read(frame, courseId: courseId, library: lib, withImages: false))
            }.value
            guard let (frame, outcome) = result else { continue }
            await handle(outcome, frame: frame, layout: layout)
        }
    }

    private func handle(_ outcome: Result<TestPageRead, TestPageReadFailure>, frame: CGImage, layout: TestLayout) async {
        let read: TestPageRead
        switch outcome {
        case .failure(let f):
            pending = nil
            switch f {
            case .noCodes:
                // The page has left the view (allow a missed frame or two) — it can be scanned again.
                emptyReads += 1
                if emptyReads >= 3 { holding = nil }
                if holding == nil { status = .looking }
            case .tooFewCorners(let n): if holding == nil { status = n == 0 ? .looking : .partial(n) }
            case .noLayout: status = .notInClass
            case .noSuchPage: status = .noSuchPage
            }
            return
        case .success(let r): read = r
        }
        emptyReads = 0
        let lib = store.library
        guard let test, let owner = TestPageReader.owner(of: read.id, courseId: test.courseId, in: lib) else { status = .notInClass; pending = nil; return }
        guard owner.test.id == testId else { status = .otherTest; pending = nil; return }
        guard owner.classId == classId else { status = .notInClass; pending = nil; return }
        let student = owner.enrollment
        let key = "\(student.id)#\(read.page)"
        let label = "Page \(read.page) of \(owner.layout.pageCount) · \(student.name)"
        if holding == key {
            status = .holding(label)
            return
        }
        guard let previous = pending, previous.sameReading(as: read) else {
            pending = read
            status = .reading
            return
        }
        // Two matching reads in a row: keep it. Cut out the written answers from this frame.
        pending = nil
        let courseId = test.courseId
        let full = await Task.detached(priority: .userInitiated) { TestPageReader.read(frame, courseId: courseId, library: lib, withImages: true) }.value
        guard case .success(var final) = full, final.sameReading(as: read) else { return }
        final.choices = read.choices
        guard TestPageReader.record(final, owner: owner, store: store) != nil else { return }
        holding = key
        status = .holding(label)
        playCaptureSound()
        show(toast: "\(label) ✓")
    }

    private func show(toast text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    private func playCaptureSound() {
        #if os(iOS)
        AudioServicesPlaySystemSound(1057)
        #else
        NSSound(named: "Tink")?.play()
        #endif
    }
}
