import SwiftUI
import DashCardsCore

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "initialTab") ?? "") ?? .run
    #if os(iOS)
    @Environment(RemoteCameraClient.self) private var remoteClient
    /// Paired as the camera and clicker for a Mac or iPad: open straight into that, every time.
    @AppStorage("accessoryMode") private var accessoryMode = false
    @AppStorage("welcome.done") private var welcomeDone = false
    @State private var showWelcome = false
    #endif

    enum Tab: String, Hashable { case run, courses, students, history, cards }

    init() {
        #if os(iOS)
        _ = PhoneAppearance.apply
        #endif
    }

    var body: some View {
        #if os(macOS)
        HubRootView()
            .modifier(NoticeAlert())
            .modifier(SharedFileHandler())
            // Opened files and links come to this window rather than opening another.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .alert("Something went wrong", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
                Button("OK") { store.lastError = nil }
            } message: {
                Text(store.lastError ?? "")
            }
        #else
        Group {
            // iPad gets the Mac's sidebar layout; iPhone keeps the tabs.
            if UIDevice.current.userInterfaceIdiom == .pad { HubRootView() } else { tabs }
        }
        .tint(Theme.accent)
        .modifier(NoticeAlert())
        // The pairing QR code is also a link: scanning it with the Camera app opens DashCards paired.
        .modifier(SharedFileHandler { url in
            if remoteClient.pair(text: url.absoluteString) { accessoryMode = true }
        })
        #endif
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            RunView().tabItem { Label("Run", systemImage: "play.rectangle") }.tag(Tab.run)
            CoursesView().tabItem { Label("Courses", systemImage: "books.vertical") }.tag(Tab.courses)
            StudentsView().tabItem { Label("Students", systemImage: "person.2") }.tag(Tab.students)
            HistoryView().tabItem { Label("History", systemImage: "chart.bar") }.tag(Tab.history)
            CardsView().tabItem { Label("Cards", systemImage: "printer") }.tag(Tab.cards)
        }
        .alert("Something went wrong", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("OK") { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
        // A presentation just added from a shared file opens under Courses.
        .onChange(of: AppNavigator.shared.lessonToOpen) { _, t in if t != nil { tab = .courses } }
        // Settings ▸ Backups and the backup reminder can ask for a backup from anywhere.
        .backupFlows(saving: Bindable(BackupMenu.shared).saving, restoring: Bindable(BackupMenu.shared).restoring)
        #if os(macOS)
        .frame(minWidth: 900, minHeight: 620)
        #else
        .fullScreenCover(isPresented: $accessoryMode) { BeCameraView() }
        .fullScreenCover(isPresented: $showWelcome) { WelcomeView() }
        .onAppear { showWelcome = !welcomeDone && !accessoryMode && store.library.courses.isEmpty }
        .onChange(of: welcomeDone) { _, isDone in if isDone { showWelcome = false } }
        #endif
    }
}

/// Shows the store's notices (things to know, not errors).
struct NoticeAlert: ViewModifier {
    @Environment(LibraryStore.self) private var store
    func body(content: Content) -> some View {
        content.alert("Heads up", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK") { store.notice = nil }
        } message: { Text(store.notice ?? "") }
    }
}
