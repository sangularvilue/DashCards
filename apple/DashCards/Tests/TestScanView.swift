import AVFoundation
import SwiftUI
import DashCardsCore
#if os(iOS)
import AudioToolbox
#else
import AppKit
#endif

/// Scan a stack of paper tests with this device's camera: point it at the stack and turn the pages.
/// Every page says which test, class, student and page it is, so one session takes any test and any
/// class in the course. Shown as a sheet (or pushed on the phone).
struct TestScanView: View {
    /// The course being scanned. Opened from a test or class, that one is shown first.
    private let start: Start

    enum Start: Hashable {
        case test(UUID, classId: UUID?)
        case course(UUID, classId: UUID?)
    }

    /// From a test (and class): scans the whole course, with that test and class shown first.
    init(testId: UUID, classId: UUID?) { start = .test(testId, classId: classId) }
    /// From a course or class.
    init(courseId: UUID, classId: UUID? = nil) { start = .course(courseId, classId: classId) }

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
    /// Pages saved this session, newest first.
    @State private var log: [ScanLogEntry] = []
    @State private var tab = Tab.saved
    /// The test and class whose students are listed (picked by the teacher).
    @State private var picked: TestClassTarget?
    @State private var importing = false

    enum Status: Equatable {
        case looking, partial(Int), reading, holding(String), problem(String)
    }

    enum Tab: String, CaseIterable { case saved = "Saved", missing = "Missing", students = "Students" }

    private var courseId: UUID? {
        switch start {
        case .test(let id, _): store.library.test(id)?.courseId
        case .course(let id, _): store.library.course(id)?.id
        }
    }

    /// The test and class to show first.
    private var focus: TestClassTarget? {
        let lib = store.library
        guard let courseId else { return nil }
        let classId: UUID? = switch start { case .test(_, let c), .course(_, let c): c }
        let testId: UUID? = switch start {
        case .test(let t, _): t
        case .course: log.first?.testId ?? lib.tests(in: courseId).last(where: { !lib.submissions(for: $0.id).isEmpty })?.id ?? lib.tests(in: courseId).last?.id
        }
        guard let testId, let cls = classId ?? log.first?.classId ?? lib.classes(in: courseId).first?.id else { return nil }
        return TestClassTarget(testId: testId, classId: cls)
    }

    private var shown: TestClassTarget? { picked ?? focus }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let courseId {
                GeometryReader { geo in
                    if geo.size.width > 720 {
                        HStack(spacing: 0) {
                            camera
                            Divider()
                            panel(courseId: courseId).frame(width: 340)
                        }
                    } else {
                        VStack(spacing: 0) {
                            camera.frame(height: max(260, geo.size.height * 0.5))
                            Divider()
                            panel(courseId: courseId)
                        }
                    }
                }
                .task(id: cameraId) {
                    Transcriber.shared.warmUp()
                    store.update { $0.numberTestsAndClasses(in: courseId) }
                    await run(courseId: courseId)
                }
            } else {
                ContentUnavailableView("This course or test was deleted", systemImage: "doc.questionmark")
            }
        }
        .background(Theme.window)
        #if os(macOS)
        .frame(minWidth: 980, minHeight: 640)
        #endif
        .sensoryFeedback(.success, trigger: log.count)
        .sheet(isPresented: $importing) {
            if let courseId {
                ScanImportView(courseId: courseId, onRecord: { entry in log.insert(entry, at: 0) })
            }
        }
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
                Text(courseId.flatMap { store.library.course($0)?.name }.map { "\($0) · any test, any class" } ?? "")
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
                        .lineLimit(2)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(Theme.right))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Text(statusText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(statusIsProblem ? Theme.wrong.opacity(0.9) : .black.opacity(0.65)))
                Text(scanner.errorMessage ?? "Only the written answers are kept, as pictures on this device.")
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

    private var statusIsProblem: Bool { if case .problem = status { true } else { false } }

    private var statusText: String {
        switch status {
        case .looking: "Hold a page flat, with all four corner codes in view."
        case .partial(let n): "Show all four corner codes (\(n) of 4 found)."
        case .reading: "Reading… hold still."
        case .holding(let s): "\(s) is saved. Turn to the next page."
        case .problem(let s): s
        }
    }

    // MARK: The panel: count, then what was saved, what's missing, the class

    private func panel(courseId: UUID) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(log.count)")
                        .font(Theme.display(44)).monospacedDigit()
                        .foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: log.count)
                    Text(log.count == 1 ? "page saved this session" : "pages saved this session")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button("Import scans…") { importing = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16).padding(.bottom, 8)
            switch tab {
            case .saved: savedList
            case .missing: missingList(courseId: courseId)
            case .students: rosterList(courseId: courseId)
            }
        }
        .background(Theme.window)
    }

    @ViewBuilder private var savedList: some View {
        if log.isEmpty {
            Text("Each page is saved by itself as soon as it reads the same way twice. Any test and any class in the course.")
                .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                .padding(16)
            Spacer()
        } else {
            List(log) { e in
                HStack(spacing: 10) {
                    CardChip(number: e.card)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.studentName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                        Text("\(e.testName) · page \(e.page) of \(e.pageCount)\(e.replaced ? " · replaced" : "")")
                            .font(.system(size: 11)).foregroundStyle(Theme.textFaint).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.right)
                        .accessibilityLabel("saved")
                }
                .padding(.vertical, 1)
                .accessibilityElement(children: .combine)
            }
            .listStyle(.plain)
        }
    }

    /// Every test and class scanned this session (and the one opened from), with who's missing what.
    private func missingList(courseId: UUID) -> some View {
        let lib = store.library
        var targets = [TestClassTarget]()
        for t in log.reversed().map(\.target) + [focus].compactMap({ $0 }) where !targets.contains(t) { targets.append(t) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if targets.isEmpty {
                    Text("Scan some pages to see who's missing which.").font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                }
                ForEach(targets) { t in
                    if let test = lib.test(t.testId), let cls = lib.classGroup(t.classId) {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel("\(test.displayName) · \(cls.name)")
                            MissingPagesList(testId: t.testId, classId: t.classId)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rosterList(courseId: UUID) -> some View {
        let lib = store.library
        let tests = lib.tests(in: courseId), classes = lib.classes(in: courseId)
        return VStack(alignment: .leading, spacing: 0) {
            if let shown, let test = lib.test(shown.testId) {
                let progress = TestPageCounts.progress(test: test, classId: shown.classId, in: lib)
                let subs = Dictionary(lib.submissions(for: test.id, in: shown.classId).map { ($0.enrollmentId, $0) }, uniquingKeysWith: { a, _ in a })
                let bubbled = Set(test.items.filter(\.kind.isBubbled).map(\.id))
                HStack {
                    Menu {
                        ForEach(tests) { t in
                            Section(t.displayName) {
                                ForEach(classes) { c in
                                    Button(c.name) { picked = TestClassTarget(testId: t.id, classId: c.id) }
                                }
                            }
                        }
                    } label: {
                        Text("\(test.displayName) · \(lib.classGroup(shown.classId)?.name ?? "")").lineLimit(1)
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #endif
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("\(progress.complete.count) of \(progress.students.count) done")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, 16).padding(.bottom, 6)
                if progress.students.isEmpty {
                    Text("This class has no students yet.").font(.system(size: 13)).foregroundStyle(Theme.textMuted).padding(16)
                }
                List(progress.students) { s in
                    let review = subs[s.id].map { sub in sub.responses.filter { bubbled.contains($0.key) && $0.value.needsReview }.count } ?? 0
                    HStack(spacing: 10) {
                        CardChip(number: s.enrollment.card)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.enrollment.name).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                            if s.handedIn && !s.isComplete {
                                Text("\(describePages(s.missing).capitalizedFirst) not scanned")
                                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                            }
                            if review > 0 {
                                Label("\(review) to check", systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.wrong)
                            }
                        }
                        Spacer()
                        if s.isComplete {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.right)
                                .accessibilityLabel("all pages scanned")
                        }
                        Text("\(s.scanned.count)/\(s.pageCount)")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(s.scanned.isEmpty ? Theme.textFaint : Theme.text)
                            .accessibilityLabel("\(s.scanned.count) of \(s.pageCount) pages")
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            } else {
                Text("This course has no tests yet.").font(.system(size: 13)).foregroundStyle(Theme.textMuted).padding(16)
                Spacer()
            }
        }
    }

    // MARK: Reading

    /// Starts the camera and reads a few frames a second until the sheet closes.
    private func run(courseId: UUID) async {
        _ = TestPDF.registerFonts
        scanner.preferredPresets = [.hd4K3840x2160, .hd1920x1080]
        // Video finds a steady page; a full-resolution still is then taken of it for the written answers.
        scanner.capturesStills = true
        scanner.setReadsCards(false)
        scanner.setKeepsLatestFrame(true)
        let chosen = cameraId.flatMap { id in CameraScanner.availableCameras().first { $0.uniqueID == id } }
        await scanner.start(camera: chosen)
        let scanner = self.scanner
        while !Task.isCancelled {
            let lib = store.library
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { break }
            let result = await Task.detached(priority: .userInitiated) { () -> (CGImage, Result<TestPageRead, TestPageReadFailure>)? in
                guard let frame = scanner.latestFrameImage() else { return nil }
                return (frame, TestPageReader.read(frame, courseId: courseId, library: lib, withImages: false))
            }.value
            guard let (frame, outcome) = result else { continue }
            await handle(outcome, frame: frame, courseId: courseId)
        }
    }

    private func handle(_ outcome: Result<TestPageRead, TestPageReadFailure>, frame: CGImage, courseId: UUID) async {
        let lib = store.library
        let read: TestPageRead
        switch outcome {
        case .failure(let f):
            pending = nil
            switch f {
            case .noCodes:
                // The page has left the view (allow a missed frame or two): it can be scanned again.
                emptyReads += 1
                if emptyReads >= 3 { holding = nil }
                if holding == nil { status = .looking }
            case .tooFewCorners(let n):
                if holding == nil { status = n == 0 ? .looking : .partial(n) }
            case .noLayout, .noSuchPage:
                emptyReads = 0
                status = .problem(ScanWords.failure(f, courseId: courseId, in: lib))
            }
            return
        case .success(let r): read = r
        }
        emptyReads = 0
        guard let owner = TestPageReader.owner(of: read.id, courseId: courseId, in: lib) else {
            status = .problem(ScanWords.unknownPage(read.id, courseId: courseId, in: lib))
            pending = nil
            return
        }
        let key = "\(owner.test.id)#\(owner.enrollment.id)#\(read.page)"
        let label = "\(owner.enrollment.name) · \(owner.test.displayName) · page \(read.page)"
        if holding == key {
            status = .holding(label)
            return
        }
        guard let previous = pending, previous.sameReading(as: read) else {
            pending = read
            status = .reading
            return
        }
        // Two matching reads in a row: keep it. Cut out the written answers from a full-resolution
        // still of the page; if there's none, or it doesn't read as the same page (it was turned),
        // from this video frame.
        pending = nil
        let still = scanner.takesBiggerStills ? await scanner.capturePhoto() : nil
        let full = await Task.detached(priority: .userInitiated) { () -> Result<TestPageRead, TestPageReadFailure> in
            if let still, case .success(let r) = TestPageReader.read(still, courseId: courseId, library: lib, withImages: true), r.sameReading(as: read) {
                return .success(r)
            }
            return TestPageReader.read(frame, courseId: courseId, library: lib, withImages: true)
        }.value
        guard case .success(var final) = full, final.sameReading(as: read) else { return }
        final.choices = read.choices
        guard let entry = TestPageReader.recordAndDescribe(final, owner: owner, store: store) else { return }
        let store = self.store, testId = owner.test.id
        // Its handwriting is read in the background, in grading order, while scanning goes on.
        Transcriber.shared.enqueue(tests: [testId], store: store)
        holding = key
        status = .holding(label)
        log.insert(entry, at: 0)
        playCaptureSound()
        show(toast: "\(label) ✓" + (entry.replaced ? " (replaced)" : ""))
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

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
