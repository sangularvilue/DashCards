import SwiftUI
import DashCardsCore

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "initialTab") ?? "") ?? .run

    enum Tab: String, Hashable { case run, courses, students, history, cards }

    var body: some View {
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
        #if os(macOS)
        .frame(minWidth: 900, minHeight: 620)
        #endif
    }
}
