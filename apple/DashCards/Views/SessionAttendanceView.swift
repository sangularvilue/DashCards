import SwiftUI
import DashCardsCore

/// The start of a session with attendance on: everyone holds up their card, and each name joins the
/// projector as it reads. Only the students here are expected to answer after that (the "still to
/// answer" list, the count, team scores). Tap a student to mark them present, late or absent yourself.
struct SessionAttendanceView: View {
    @Environment(CameraScanner.self) private var scanner
    @Environment(RemoteCameraHost.self) private var remoteHost
    @Environment(SessionRunner.self) private var runner
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var controller: SessionController
    let onEnd: () -> Void

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 900
            VStack(spacing: 0) {
                header(wide: wide)
                Divider().overlay(Theme.line)
                ScrollView {
                    if wide {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 16) { summary; advanceButton; projectorPreview }
                                .frame(width: min(460, geo.size.width * 0.36))
                            VStack(alignment: .leading, spacing: 16) { cameraCard; grid }
                        }
                        .padding(20)
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            ProjectorStatus().frame(maxWidth: .infinity, alignment: .leading)
                            summary; cameraCard; grid
                        }
                        .padding(16)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !wide {
                        VStack(spacing: 0) {
                            Divider().overlay(Theme.line)
                            Button(controller.advanceLabel) { advance() }
                                .buttonStyle(PrimaryButtonStyle(large: true))
                                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
                        }
                        .background(Theme.window.ignoresSafeArea())
                    }
                }
            }
            .background(Theme.canvas)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .background {
            Group {
                Button("") { advance() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { advance() }.keyboardShortcut(.space, modifiers: [])
                Button("") { advance() }.keyboardShortcut(.pageDown, modifiers: [])
                Button("") { onEnd() }.keyboardShortcut(".", modifiers: .command)
            }
            .opacity(0)
        }
    }

    /// In a presentation the lesson moves on (it opens once attendance is done); in a quiz, the session.
    private func advance() {
        if let l = runner.lesson { l.advance() } else { controller.advance() }
    }

    /// Narrow (a phone, a small window): the mark, the class and quiz, End; the projector and phone controls below.
    private func header(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                DashCardsMark(size: 24, inverted: colorScheme == .dark)
                VStack(alignment: .leading, spacing: 1) {
                    Text(controller.config.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Taking attendance").font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 12)
                if wide {
                    ProjectorStatus(compact: true).fixedSize()
                    PhoneCameraMenu().fixedSize()
                }
                Button(wide ? "End session" : "End", action: onEnd).buttonStyle(SecondaryButtonStyle()).fixedSize()
            }
            if !wide { PhoneCameraMenu().fixedSize() }
        }
        .padding(.horizontal, wide ? 20 : 16)
        .padding(.vertical, 10)
        .background(Theme.window)
    }

    private var summary: some View {
        let here = controller.here.count, total = controller.roster.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("Here").foregroundStyle(Theme.inkLine).font(.system(size: 13, weight: .medium))
            (Text("\(here)").foregroundStyle(.white) + Text("/\(total)").foregroundStyle(Theme.inkMuted))
                .font(Theme.display(64)).monospacedDigit()
            Text(here == total && total > 0
                 ? "Everyone's here."
                 : "Ask everyone to hold up their card, any way up. Each name appears on the projector as it reads. Only the students here are expected to answer; anyone who turns up later counts once they answer.")
                .font(.system(size: 13)).foregroundStyle(Theme.inkLine).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.ink))
    }

    private var advanceButton: some View {
        VStack(spacing: 6) {
            Button(controller.advanceLabel) { advance() }
                .buttonStyle(PrimaryButtonStyle(large: true))
            Text("Saved to the class's attendance for today. Space, →, a clicker or the phone's volume button.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
        }
    }

    private var projectorPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Projector")
            ProjectorView()
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
                .allowsHitTesting(false)
                .accessibilityLabel("Projector preview")
                .projectorPreviewChoices()
        }
    }

    @ViewBuilder private var cameraCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if runner.cameraSource == .phone && remoteHost.state != .off {
                if case .connected(let name) = remoteHost.state {
                    Label("\(name) is the camera", systemImage: "iphone").font(.system(size: 13, weight: .semibold))
                    Text("\(remoteHost.cardsInView) cards in view · \(remoteHost.fps) fps").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.textMuted)
                } else {
                    Label("The phone disconnected", systemImage: "iphone").font(.system(size: 13, weight: .semibold))
                }
                Button("Use this device's camera") { runner.useThisDeviceCamera() }.buttonStyle(SecondaryButtonStyle())
            } else {
                CameraPreview(scanner: scanner)
                    .frame(height: 140)
                    .overlay {
                        if !scanner.isRunning {
                            Text(scanner.isStarting ? "Starting the camera…" : "Camera off")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(scanner.errorMessage ?? "This device's camera · \(scanner.detections.count) cards in view")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(scanner.errorMessage == nil ? Theme.textMuted : Theme.wrong)
                if !scanner.isRunning && !scanner.isStarting {
                    Button(scanner.errorMessage == nil ? "Start this device's camera" : "Try again") { runner.useThisDeviceCamera() }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            if !controller.strangers.isEmpty {
                Text("Not on this class: card \(controller.strangers.sorted().map(String.init).joined(separator: ", ")). Someone may have the wrong card.")
                    .font(.system(size: 12)).foregroundStyle(Theme.wrong)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Class").font(.system(size: 16, weight: .bold))
                Text(Device.isPhone ? "Tap a student to mark them present, late or absent." : "Click a student to mark them present, late or absent.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(controller.roster) { e in tile(e) }
            }
        }
    }

    private func tile(_ e: Enrollment) -> some View {
        let s = controller.attendanceStatus(e)
        let color: Color = s == .present ? Theme.right : s == .late ? Theme.accent : Theme.textFaint
        return Button { controller.cycleAttendance(e) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(e.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack {
                    Text("#\(e.card)").foregroundStyle(Theme.textMuted)
                    Spacer()
                    Text(s == .absent ? "…" : s.name).fontWeight(.bold).foregroundStyle(color)
                }
                .font(.system(size: 12).monospacedDigit())
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(s == .absent ? Theme.window : color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(s == .absent ? Theme.lineStrong : color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: s == .absent ? [4, 3] : [])))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.2), value: s)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(e.name), \(s == .absent ? "not here yet" : s.name). Tap to change.")
    }
}
