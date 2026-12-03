import AVFoundation
import SwiftUI
import DashCardsCore

/// Settings: the teacher's defaults. On a Mac it's DashCards ▸ Settings… (⌘,), one tab per
/// pane; on an iPad it's in the sidebar, and on an iPhone it's the gear on the Run tab.
/// Teaching defaults sync between the teacher's devices; device ones stay here (AppSettings).
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case quizzes, presentations, companion, camera, grading, projector, backups, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .quizzes: "Questions & quizzes"
        case .presentations: "Presentations"
        case .companion: "Companion phone"
        case .camera: "Camera & reading"
        case .grading: "Grading & tests"
        case .projector: "Projector"
        case .backups: "Backups & sync"
        case .about: "About"
        }
    }

    /// The Mac's tab label (short).
    var tabTitle: String {
        switch self {
        case .quizzes: "Quizzes"
        case .presentations: "Presentations"
        case .companion: "Phone"
        case .camera: "Camera"
        case .grading: "Grading"
        case .projector: "Projector"
        case .backups: "Backups"
        case .about: "About"
        }
    }

    var systemImage: String {
        switch self {
        case .quizzes: "list.bullet.rectangle"
        case .presentations: "rectangle.on.rectangle"
        case .companion: "iphone"
        case .camera: "camera"
        case .grading: "checkmark.seal"
        case .projector: "tv"
        case .backups: "externaldrive"
        case .about: "info.circle"
        }
    }

    /// Kept on every device (synced), or on this one only.
    var synced: Bool { [.quizzes, .presentations, .grading].contains(self) }
}

// MARK: - Containers

/// Mac: the Settings window, one tab per pane.
struct MacSettingsView: View {
    var checkForUpdates: (() -> Void)?
    @AppStorage("settings.tab") private var tab = SettingsPane.quizzes.rawValue

    var body: some View {
        TabView(selection: $tab) {
            ForEach(SettingsPane.allCases) { pane in
                SettingsPaneView(pane: pane, checkForUpdates: checkForUpdates)
                    .tabItem { Label(pane.tabTitle, systemImage: pane.systemImage) }
                    .tag(pane.rawValue)
            }
        }
        .frame(width: 640)
        .frame(minHeight: 460, idealHeight: 620)
    }
}

/// iPad and iPhone: a list of panes in the PhoneKit look, each opening its own page.
struct SettingsView: View {
    /// Shown as a sheet (the iPhone's gear): a Done button closes it.
    var inSheet = false
    @Environment(\.dismiss) private var dismiss
    @State private var path = [SettingsPane]()

    var body: some View {
        NavigationStack(path: $path) {
            PhonePage {
                PhonePageHeader(title: "Settings", subtitle: "Your defaults. A quiz or presentation's own choices still win.")
                group("Teaching", note: "Kept the same on all your devices.", panes: SettingsPane.allCases.filter(\.synced))
                group("This device", note: nil, panes: SettingsPane.allCases.filter { !$0.synced && $0 != .about })
                group(nil, note: nil, panes: [.about])
            }
            .phoneRootPage()
            .navigationDestination(for: SettingsPane.self) { pane in
                SettingsPaneView(pane: pane)
                    .navigationTitle(pane.title)
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            }
            .toolbar {
                if inSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            #if os(iOS)
            .toolbar(inSheet ? .visible : .hidden, for: .navigationBar)
            #endif
        }
    }

    private func group(_ label: String?, note: String?, panes: [SettingsPane]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let label { SectionLabel(label).padding(.leading, 4) }
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(panes.enumerated()), id: \.element) { i, pane in
                        if i > 0 { RowDivider(inset: 58) }
                        NavigationLink(value: pane) {
                            PhoneRow(title: pane.title, subtitle: SettingsSummary.line(pane)) {
                                SymbolTile(systemImage: pane.systemImage, size: 34)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                    }
                }
            }
            if let note { Text(note).font(.footnote).foregroundStyle(Theme.textFaint).padding(.leading, 4) }
        }
    }
}

/// One line under each pane's name: what's set now.
@MainActor
enum SettingsSummary {
    static func line(_ pane: SettingsPane) -> String {
        let t = AppSettings.shared.teaching, d = UserDefaults.standard
        switch pane {
        case .quizzes:
            return [ProjectorThemeSpec.named(t.quizThemeId).name, t.timerSec > 0 ? "\(t.timerSec) s countdown" : "no countdown",
                    t.game ? "game mode" : nil].compactMap { $0 }.joined(separator: " · ")
        case .presentations:
            return ProjectorThemeSpec.named(t.presentationThemeId).name + (t.speakerNotesToPhone ? " · notes to the phone" : "")
        case .companion:
            let speed = LaserPointerDriver.Sensitivity(rawValue: d.string(forKey: AppSettings.Key.pointerSpeed) ?? "")?.title ?? "Normal"
            return (d.bool(forKey: AppSettings.Key.cameraHidden) ? "Camera hidden" : "Camera shown") + " · \(speed) pointer"
        case .camera:
            return (d.string(forKey: AppSettings.Key.runMode) == ScanMode.stand.rawValue ? "On a stand" : "Hold and sweep")
        case .grading:
            return (t.namesHidden ? "Names hidden" : "Names shown") + " · " + (t.gradingScale ?? .standard).name
        case .projector:
            #if os(macOS)
            return d.bool(forKey: AppSettings.Key.autoShowProjector) ? "Shows on the other display" : "You put it up yourself"
            #else
            return "Shows on a connected TV by itself"
            #endif
        case .backups:
            let r = AppSettings.BackupReminder(rawValue: d.string(forKey: AppSettings.Key.backupReminder) ?? "") ?? .off
            return r == .off ? "No reminder" : "Remind me \(r.title.lowercased())"
        case .about:
            return "Version \(AboutInfo.version)"
        }
    }
}

// MARK: - Panes

/// One pane's settings, as a grouped form (the Mac's tab, or a pushed page on iPad and iPhone).
struct SettingsPaneView: View {
    let pane: SettingsPane
    var checkForUpdates: (() -> Void)?

    var body: some View {
        Form {
            switch pane {
            case .quizzes: QuizSettings()
            case .presentations: PresentationSettings()
            case .companion: CompanionSettings()
            case .camera: CameraSettings()
            case .grading: GradingSettings()
            case .projector: ProjectorSettings()
            case .backups: BackupSettings()
            case .about: AboutSettings(checkForUpdates: checkForUpdates)
            }
            if pane != .about {
                Section {} footer: { WhereStored(synced: pane.synced) }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.accent)
        .onPhone { $0.phoneFormStyle() }
    }
}

/// "Synced with your other devices" or "This device only", under each pane.
private struct WhereStored: View {
    let synced: Bool
    var body: some View {
        Label(synced ? "Synced with your other devices when they connect." : "Only on this device.",
              systemImage: synced ? "arrow.triangle.2.circlepath" : "iphone.and.arrow.forward")
            .font(.footnote).foregroundStyle(Theme.textFaint)
    }
}

/// A binding into the synced teaching defaults.
@MainActor
private func teaching<T>(_ kp: WritableKeyPath<TeachingSettings, T>) -> Binding<T> {
    Binding(get: { AppSettings.shared.teaching[keyPath: kp] },
            set: { v in AppSettings.shared.updateTeaching { $0[keyPath: kp] = v } })
}

private let countdownChoices = [10, 15, 20, 30, 45, 60, 90]

private struct QuizSettings: View {
    var body: some View {
        let t = AppSettings.shared.teaching
        Section {
            ProjectorThemePicker(themeId: Binding(get: { t.quizThemeId }, set: { v in AppSettings.shared.updateTeaching { $0.quizThemeId = v ?? ProjectorThemeSpec.defaultId } }),
                                 defaultId: nil, swatchWidth: 116)
                .padding(.vertical, 4)
        } header: {
            Text("Projector theme")
        } footer: {
            Text(ProjectorThemeSpec.named(t.quizThemeId).summary + ". A session can pick another in its options.")
        }
        Section {
            Picker("New questions", selection: teaching(\.newQuestionsCount)) {
                Text("Count toward scores").tag(true)
                Text("Quick check (doesn't count)").tag(false)
            }
        } footer: {
            Text("A quick check still reveals the answer, but it isn't in game scores or anyone's percentage. Each question can change it.")
        }
        Section {
            Picker("Countdown", selection: teaching(\.timerSec)) {
                Text("Off (I'll lock answers)").tag(0)
                ForEach(countdownChoices, id: \.self) { Text("\($0) seconds").tag($0) }
            }
            Toggle("Shuffle answers (new letters each time)", isOn: teaching(\.shuffleAnswers))
            Toggle("Show who hasn't answered on the projector", isOn: teaching(\.showWaiting))
            Toggle("Show wide pictures on their own first", isOn: teaching(\.widePicturesFirst))
        } header: {
            Text("Running a quiz")
        } footer: {
            Text("A question with a wide picture fills the screen with it first; the next press opens the question and the picture moves aside. When answers are shuffled, ones like “None of the above”, “Both” or “I don't know” keep their place, and a question whose answers name others by letter (“A and B”) keeps its order. True or false is never shuffled.")
        }
        Section {
            Toggle("Game mode (scores on the projector)", isOn: teaching(\.game))
            Toggle("Bonus for answering fast", isOn: Binding(get: { t.speedBonus }, set: { on in
                AppSettings.shared.updateTeaching {
                    $0.speedBonus = on
                    // The bonus is measured against the countdown, so it needs one.
                    if on && $0.timerSec == 0 { $0.timerSec = 20 }
                }
            }))
            Picker("Scoreboard in presentations", selection: teaching(\.scoreboardPacing)) {
                ForEach(ScoreboardPacing.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Game")
        } footer: {
            Text("Where each new session starts. The Run setup can change any of these for one session.")
        }
    }
}

private struct PresentationSettings: View {
    var body: some View {
        let t = AppSettings.shared.teaching
        Section {
            ProjectorThemePicker(themeId: Binding(get: { t.presentationThemeId }, set: { v in AppSettings.shared.updateTeaching { $0.presentationThemeId = v ?? ProjectorThemeSpec.defaultId } }),
                                 defaultId: nil, swatchWidth: 116)
                .padding(.vertical, 4)
        } header: {
            Text("Projector theme")
        } footer: {
            Text("For presentations that don't choose their own. A presentation's theme (in its editor or the Present sheet) wins.")
        }
        Section {
            Toggle("Final leaderboard in game mode", isOn: teaching(\.finalLeaderboard))
            Toggle("Send speaker notes to the phone", isOn: teaching(\.speakerNotesToPhone))
        } footer: {
            Text("A presentation that doesn't end with a quiz gets a Leaderboard at the end in game mode. The companion phone shows each slide's notes while no question is open.")
        }
    }
}

private struct CompanionSettings: View {
    @AppStorage(AppSettings.Key.cameraHidden) private var cameraHidden = false
    @AppStorage(AppSettings.Key.pointerSpeed) private var speed = LaserPointerDriver.Sensitivity.normal.rawValue
    @AppStorage(AppSettings.Key.pointerSteadiness) private var steadiness = PointerSteadiness.normal.rawValue
    @AppStorage(AppSettings.Key.pointerByTouch) private var byTouch = false
    @AppStorage(AppSettings.Key.haptics) private var haptics = true
    @AppStorage(AppSettings.Key.dimWhenHidden) private var dim = true

    var body: some View {
        Section {
            Toggle("Show the camera picture", isOn: Binding(get: { !cameraHidden }, set: { cameraHidden = !$0 }))
            Toggle("Dim the screen while the picture is hidden", isOn: $dim).disabled(!cameraHidden)
        } header: {
            Text("Camera")
        } footer: {
            Text("Hidden, the phone keeps reading cards on a black screen with one calm line, and saves battery. Hide camera on the phone changes it too.")
        }
        Section {
            Picker("Laser pointer speed", selection: $speed) {
                ForEach(LaserPointerDriver.Sensitivity.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Picker("Laser pointer steadiness", selection: $steadiness) {
                ForEach(PointerSteadiness.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Point by dragging a finger", isOn: $byTouch)
            Toggle("A tap you can feel for each card", isOn: $haptics)
        } header: {
            Text("Clicker and pointer")
        } footer: {
            Text("Gentle needs a bigger turn of the phone to cross the screen; Quick a smaller one. High steadiness smooths out a shaky hand more; Low follows small moves most closely. Dragging works when moving the phone doesn't suit.")
        }
    }
}

private struct CameraSettings: View {
    @AppStorage(AppSettings.Key.camera) private var camera = ""
    @AppStorage(AppSettings.Key.runMode) private var mode = ScanMode.sweep.rawValue
    @AppStorage(AppSettings.Key.cardSize) private var cardSize = CardPDF.Size.standard
    @State private var cameras = [(id: String, name: String)]()

    var body: some View {
        Section {
            Picker("Camera", selection: $camera) {
                Text("Automatic").tag("")
                ForEach(cameras, id: \.id) { Text($0.name).tag($0.id) }
                if !camera.isEmpty, !cameras.contains(where: { $0.id == camera }) { Text("Not connected").tag(camera) }
            }
            Picker("Reading cards", selection: $mode) {
                Text("Hold and sweep").tag(ScanMode.sweep.rawValue)
                Text("On a stand").tag(ScanMode.stand.rawValue)
            }
        } footer: {
            Text(mode == ScanMode.sweep.rawValue
                 ? "Point the camera at the class and move it slowly across the room. Each card counts after a few clear frames."
                 : "Put the device on a stand facing the class. A card counts once it's held steady for half a second.")
        }
        Section {
            Picker("Card size", selection: $cardSize) { ForEach(CardPDF.Size.allCases) { Text($0.label).tag($0) } }
        } header: {
            Text("Printing cards")
        } footer: {
            Text("Large cards read from further away, for big rooms.")
        }
        .task {
            cameras = CameraScanner.availableCameras().map { ($0.uniqueID, $0.localizedName) }
        }
    }
}

private struct GradingSettings: View {
    @State private var print = TestPrintDefaults.current

    var body: some View {
        let t = AppSettings.shared.teaching
        Section {
            Toggle("Hide names while grading", isOn: teaching(\.namesHidden))
            Toggle("Mark clear fill-in answers right as they're read", isOn: teaching(\.autoMarkFillIn))
            Picker("Grading scale for new courses", selection: Binding(get: { (t.gradingScale ?? .standard).name }, set: { name in
                let scale = GradingScale.presets.first { $0.name == name }
                AppSettings.shared.updateTeaching { $0.gradingScale = scale == .standard ? nil : scale }
            })) {
                ForEach(GradingScale.presets, id: \.name) { Text($0.name).tag($0.name) }
                if let s = t.gradingScale, !GradingScale.presets.contains(s) { Text(s.name).tag(s.name) }
            }
        } footer: {
            Text("Names hidden: written answers come in an order that doesn't give anyone away; the Names button shows them. Each course can change its scale under Results.")
        }
        Section {
            Picker("Spacing", selection: Binding(get: { print.density }, set: { print.density = $0; TestPrintDefaults.current = print })) {
                ForEach(TestPrintSettings.Density.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            Picker("Writing space", selection: Binding(get: { WritingSpace.closest(print.writingSpace) }, set: {
                print.writingSpace = $0.value
                TestPrintDefaults.current = print
            })) {
                ForEach(WritingSpace.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            Toggle("Double-sided (each copy an even number of pages)", isOn: Binding(get: { print.doubleSided }, set: { print.doubleSided = $0; TestPrintDefaults.current = print }))
            Toggle("Each section on a new page", isOn: Binding(get: { print.sectionPerPage }, set: { print.sectionPerPage = $0; TestPrintDefaults.current = print }))
        } header: {
            Text("Printing tests")
        } footer: {
            Text("Where a test that hasn't been printed yet starts. These stay on this device.")
        }
    }
}

private struct ProjectorSettings: View {
    #if os(macOS)
    @AppStorage(AppSettings.Key.autoShowProjector) private var autoShow = true
    @AppStorage(AppSettings.Key.preferredDisplay) private var display = ""
    #endif

    var body: some View {
        #if os(macOS)
        let screens = NSScreen.screens.map(\.localizedName)
        Section {
            Toggle("Put the class view on the other display when a session starts", isOn: $autoShow)
            Picker("Preferred display", selection: $display) {
                Text("Any other display").tag("")
                ForEach(screens, id: \.self) { Text($0).tag($0) }
                if !display.isEmpty, !screens.contains(display) { Text("\(display) (not connected)").tag(display) }
            }
        } footer: {
            Text(autoShow
                 ? "Like Keynote's Play: starting a quiz or presentation covers the other display, full screen. With the preferred one connected, it goes there."
                 : "Starting a session leaves the projector alone. ⇧⌘P puts it on the projector any time.")
        }
        #else
        Section {
            Label("The class view shows on a TV or projector by itself, over AirPlay or a cable.", systemImage: "tv")
        } footer: {
            Text("Turn on Screen Mirroring to the TV, or plug in an adapter. DashCards shows the class view there, not a copy of this screen.")
        }
        #endif
    }
}

private struct BackupSettings: View {
    @Environment(RemoteCameraHost.self) private var host
    @AppStorage(AppSettings.Key.backupReminder) private var reminder = AppSettings.BackupReminder.off.rawValue
    @AppStorage(AppSettings.Key.backupLocked) private var locked = true
    @AppStorage(AppSettings.Key.lastBackup) private var last = 0.0
    @State private var pairing = false

    var body: some View {
        Section {
            Picker("Remind me to back up", selection: $reminder) {
                ForEach(AppSettings.BackupReminder.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Lock backups with a passphrase", isOn: $locked)
            Button("Save a backup now…") { BackupMenu.shared.saving = true }
        } header: {
            Text("Backups")
        } footer: {
            Text((last > 0 ? "Last backup from this device: \(Date(timeIntervalSince1970: last).formatted(date: .abbreviated, time: .shortened)). " : "No backup saved from this device yet. ")
                 + "A small banner reminds you when one is due.")
        }
        Section {
            Button("Pair a phone…") { pairing = true }
        } header: {
            Text("Sync")
        } footer: {
            Text("Your devices sync over Bluetooth when they're connected: classes, quizzes, presentations, history and the settings marked as synced. Nothing goes to a server.")
        }
        .sheet(isPresented: $pairing) { PairingSheet(host: host) }
    }
}

enum AboutInfo {
    static var version: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = i?["CFBundleVersion"] as? String ?? ""
        return b.isEmpty ? v : "\(v) (\(b))"
    }
    static let privacy = URL(string: "https://dashcards.grannis.xyz/privacy")!
    static let support = URL(string: "https://dashcards.grannis.xyz/support")!
    static let issues = URL(string: "https://github.com/sangularvilue/DashCards/issues")!
}

private struct AboutSettings: View {
    var checkForUpdates: (() -> Void)?
    @State private var license: String?

    var body: some View {
        Section {
            HStack(spacing: 14) {
                DashCardsMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DashCards").font(Theme.display(22)).tracking(-0.44)
                    Text("Version \(AboutInfo.version)").font(.system(size: 13)).foregroundStyle(Theme.textMuted).monospacedDigit()
                }
                Spacer()
                if let checkForUpdates {
                    Button("Check for Updates…", action: checkForUpdates)
                }
            }
            .padding(.vertical, 4)
        }
        Section {
            Link(destination: AboutInfo.privacy) { Label("Privacy", systemImage: "hand.raised") }
            Link(destination: AboutInfo.support) { Label("Help and support", systemImage: "questionmark.circle") }
            Link(destination: AboutInfo.issues) { Label("Report a problem", systemImage: "ladybug") }
        } footer: {
            Text("Cards are read on this device. No video leaves it, and nothing goes to a server.")
        }
        Section("Licenses") {
            Button("Space Grotesk (SIL Open Font License)") { license = "SpaceGrotesk-OFL" }
            Button("OpenDyslexic (SIL Open Font License)") { license = "OpenDyslexic-OFL" }
        }
        .sheet(item: Binding(get: { license.map(LicenseFile.init) }, set: { license = $0?.name })) { f in
            NavigationStack {
                ScrollView {
                    Text(f.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
                .navigationTitle(f.name.replacingOccurrences(of: "-OFL", with: ""))
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { license = nil } } }
            }
            #if os(macOS)
            .frame(width: 560, height: 520)
            #endif
        }
    }
}

private struct LicenseFile: Identifiable {
    let name: String
    var id: String { name }
    var text: String {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "Copyright the font's authors. Licensed under the SIL Open Font License, Version 1.1 (openfontlicense.org)."
    }
}

extension WritingSpace {
    /// The choice nearest a stored multiplier.
    static func closest(_ v: Double) -> WritingSpace {
        allCases.min { abs($0.value - v) < abs($1.value - v) } ?? .normal
    }
}

// MARK: - Backup reminder

/// "Time for a backup": a small banner when Settings ▸ Backups asks for reminders and one is due.
struct BackupReminderBanner: View {
    @State private var due = AppSettings.backupReminderDue()
    @AppStorage(AppSettings.Key.backupReminder) private var reminder = AppSettings.BackupReminder.off.rawValue
    @AppStorage(AppSettings.Key.lastBackup) private var last = 0.0

    var body: some View {
        Group {
            if due {
                HStack(spacing: 12) {
                    Image(systemName: "externaldrive.badge.timemachine").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.accentText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Time for a backup").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(last > 0 ? "Last one \(Date(timeIntervalSince1970: last).formatted(.relative(presentation: .named)))." : "You haven't saved one on this device yet.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    }
                    Spacer(minLength: 8)
                    Button("Not now") { AppSettings.snoozeBackupReminder(); withAnimation { due = false } }
                        .buttonStyle(.borderless).font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                    Button("Save backup…") { BackupMenu.shared.saving = true }
                        .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.accentSoft))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.accentLine))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: last) { due = AppSettings.backupReminderDue() }
        .onChange(of: reminder) { due = AppSettings.backupReminderDue() }
    }
}
