import SwiftUI
import DashCardsCore

/// Before class: everyone holds up their card while the camera (this device's,
/// or the paired iPhone) looks around the room the way it will in a lesson.
/// Each student's tile turns green once their card reads reliably, so the
/// teacher knows every seat works before the first question.
///
/// In attendance mode the same sweep takes the register: anyone whose card
/// reads is present; tap a tile to mark someone present, late or absent.
struct RoomCheckView: View {
    enum Mode { case check, attendance }
    @Environment(LibraryStore.self) private var store
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @Environment(SessionRunner.self) private var runner
    @Environment(\.dismiss) private var dismiss
    let classId: UUID
    var mode: Mode = .check

    /// Reads per card since the check started.
    @State private var reads = [Int: Int]()
    /// Cards seen that aren't on this class (probably a wrong or borrowed card).
    @State private var strangers = Set<Int>()
    /// Smallest a card has been, as a share of the frame's width (this device's camera only).
    @State private var smallest = [Int: Double]()
    @State private var usingPhone = false
    /// Attendance set by hand (enrollment → status); everyone else follows the camera.
    @State private var marked = [UUID: AttendanceStatus]()

    /// Reads needed before a card counts as reliable: about what a sweep needs to count an answer.
    /// For attendance, two reads are enough to say someone's here.
    private var reliable: Int { mode == .attendance ? 2 : 5 }

    private func status(_ e: Enrollment) -> AttendanceStatus {
        marked[e.id] ?? ((reads[e.card] ?? 0) >= reliable ? .present : .absent)
    }

    var body: some View {
        let roster = store.library.roster(classId)
        let good = roster.filter { (reads[$0.card] ?? 0) >= reliable }.count
        let some = roster.filter { (1..<reliable).contains(reads[$0.card] ?? 0) }.count
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(mode == .attendance
                         ? "Ask everyone to hold up their card, any way up, and sweep the room. Anyone whose card reads is marked present. Tap a student to mark them present, late or absent yourself."
                         : "Ask everyone to hold up their card, any way up. Then move the camera the way you will in class. A tile turns green once that card reads reliably.")
                        .foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 16) {
                        if mode == .attendance {
                            summary(label: "Present", good: roster.filter { status($0) != .absent }.count, some: 0, total: roster.count,
                                    note: roster.filter { status($0) == .late }.count.description + " late")
                        } else {
                            summary(label: "Reading reliably", good: good, some: some, total: roster.count, note: nil)
                        }
                        cameraCard
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                        ForEach(roster) { e in tile(e) }
                    }
                    if !strangers.isEmpty {
                        Text("Also seen, not in this class: card \(strangers.sorted().map(String.init).joined(separator: ", ")). Someone may have the wrong card.")
                            .font(.callout).foregroundStyle(Theme.wrong)
                    }
                    if mode == .check { tips(roster: roster) }
                }
                .padding(20)
            }
            .background(Theme.canvas)
            .navigationTitle(mode == .attendance ? "Take attendance" : "Check the room")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if mode == .attendance { Button("Cancel") { dismiss() } } else { Button("Start over") { reads = [:]; strangers = []; smallest = [:] } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if mode == .attendance {
                        Button("Save") {
                            let statuses = Dictionary(uniqueKeysWithValues: roster.map { ($0.id, status($0)) })
                            store.update { $0.save(AttendanceRecord(classId: classId, statuses: statuses)) }
                            dismiss()
                        }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 640)
        #endif
        .task { start(roster: roster) }
        .onChange(of: reads) { _, now in
            // The phone outlines cards that already read reliably in green.
            if usingPhone {
                remoteHost.update(roster: [], active: true, counted: Set(now.filter { $0.value >= reliable }.keys),
                                  button: "", caption: "Checking the room: everyone hold up your card", inSession: false)
            }
        }
        .onDisappear { stop() }
    }

    private func summary(label: String, good: Int, some: Int, total: Int, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(Theme.inkLine).font(.system(size: 13, weight: .medium))
            (Text("\(good)").foregroundStyle(.white) + Text("/\(total)").foregroundStyle(Theme.inkMuted))
                .font(Theme.display(64)).monospacedDigit()
            Text(note ?? (some > 0 ? "\(some) more seen, but not clearly yet" : good == total && total > 0 ? "Every card reads. You're ready." : " "))
                .font(.system(size: 13)).foregroundStyle(Theme.inkLine)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.ink))
    }

    @ViewBuilder private var cameraCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if usingPhone {
                Label(phoneName, systemImage: "iphone").font(.system(size: 13, weight: .semibold))
                Text("\(remoteHost.cardsInView) cards in view · \(remoteHost.fps) fps").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.textMuted)
            } else {
                CameraPreview(scanner: scanner).frame(height: 140).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(scanner.errorMessage ?? "This device's camera · \(scanner.detections.count) in view · \(Int(scanner.fps.rounded())) fps")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
    }

    private var phoneName: String {
        if case .connected(let name) = remoteHost.state { return "\(name) is the camera" }
        return "The phone is the camera"
    }

    @ViewBuilder private func tile(_ e: Enrollment) -> some View {
        if mode == .attendance { attendanceTile(e) } else { checkTile(e) }
    }

    /// Tap to cycle present → late → absent.
    private func attendanceTile(_ e: Enrollment) -> some View {
        let s = status(e)
        let color: Color = s == .present ? Theme.right : s == .late ? Theme.accent : Theme.wrong
        return Button {
            let order: [AttendanceStatus] = [.present, .late, .absent]
            marked[e.id] = order[((order.firstIndex(of: s) ?? 0) + 1) % order.count]
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(e.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack {
                    Text("#\(e.card)" + (marked[e.id] == nil ? "" : " · set by hand")).foregroundStyle(Theme.textMuted)
                    Spacer()
                    Text(s.name).fontWeight(.bold).foregroundStyle(color)
                }
                .font(.system(size: 12).monospacedDigit())
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(color.opacity(s == .absent ? 0.08 : 0.14)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: s == .absent ? [4, 3] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(e.name), \(s.name). Tap to change.")
    }

    private func checkTile(_ e: Enrollment) -> some View {
        let n = reads[e.card] ?? 0
        let ok = n >= reliable
        return VStack(alignment: .leading, spacing: 3) {
            Text(e.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            HStack {
                Text("#\(e.card)").foregroundStyle(Theme.textMuted)
                Spacer()
                Text(ok ? "✓" : n > 0 ? "seen" : "…").fontWeight(.bold).foregroundStyle(ok ? Theme.right : n > 0 ? Theme.wrong : Theme.textFaint)
            }
            .font(.system(size: 12).monospacedDigit())
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .fill(ok ? Theme.right.opacity(0.14) : n > 0 ? Theme.wrong.opacity(0.1) : Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .strokeBorder(ok ? Theme.right.opacity(0.5) : Theme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: n == 0 ? [4, 3] : [])))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(e.name), card \(e.card), \(ok ? "reads reliably" : n > 0 ? "seen but not clearly yet" : "not seen yet")")
    }

    @ViewBuilder private func tips(roster: [Enrollment]) -> some View {
        let missing = roster.filter { (reads[$0.card] ?? 0) == 0 }
        let tiny = smallest.filter { $0.value < 0.025 }.keys.sorted()
        VStack(alignment: .leading, spacing: 6) {
            Text("If some cards don't read").font(.system(size: 14, weight: .semibold))
            Group {
                Text("• Glare is the usual cause: tilt the card a little, or turn off the light right above it. Matte paper helps; laminated cards don't read well.")
                Text("• Far away? Print that student the large card (one per page), or come a few steps closer when you sweep.")
                Text("• Fingers on the black pattern block it: hold the card by its white edge.")
                if !tiny.isEmpty {
                    Text("• Cards \(tiny.map(String.init).joined(separator: ", ")) look very small to the camera; they're near the limit of what reads.")
                }
                if !missing.isEmpty && missing.count <= 8 {
                    Text("• Not seen yet: \(missing.map(\.name).joined(separator: ", ")).")
                }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Camera

    private func start(roster: [Enrollment]) {
        let cards = Set(roster.map(\.card))
        let record: ([(card: Int, answer: Int)]) -> Void = { found in
            for r in found {
                if cards.contains(r.card) { reads[r.card, default: 0] += 1 } else { strangers.insert(r.card) }
            }
        }
        usingPhone = remoteHost.isConnected
        remoteHost.onReads = { found, _ in record(found) }
        remoteHost.update(roster: [], active: true, counted: Set(reads.filter { $0.value >= reliable }.keys),
                          button: "", caption: mode == .attendance ? "Taking attendance: everyone hold up your card" : "Checking the room: everyone hold up your card", inSession: false)
        if !usingPhone {
            scanner.setRoster(nil) // see every card, to catch borrowed ones
            scanner.setActive(true)
            scanner.onReads = { found, _ in
                record(found)
                let w = max(1, Double(scanner.frameSize.width))
                for d in scanner.detections {
                    let xs = d.corners.map { Double($0.x) }
                    let size = ((xs.max() ?? 0) - (xs.min() ?? 0)) / w
                    smallest[d.card] = min(smallest[d.card] ?? 1, size)
                }
            }
            Task { await scanner.start() }
        }
    }

    private func stop() {
        scanner.onReads = nil
        remoteHost.onReads = nil
        if !runner.inSession { scanner.stop() }
        runner.pushIdleStatus()
    }
}
