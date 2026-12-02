import SwiftUI
import DashCardsCore
import UniformTypeIdentifiers

/// Loads the module catalog from the website (the only thing DashCards downloads;
/// nothing about the teacher or class is sent).
@MainActor @Observable
final class ModuleStore {
    static let shared = ModuleStore()
    private(set) var listings: [ModuleListing] = []
    private(set) var error: String?
    private(set) var loading = false

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: ModuleCatalog.url)
            listings = try JSONDecoder().decode(ModuleCatalog.self, from: data).modules
            error = nil
        } catch {
            self.error = "Couldn't load modules. Check the internet connection and try again."
        }
    }

    static func fetch(_ url: URL) async throws -> DashModule {
        guard url.scheme == "https" else { throw ModuleError.notAModule }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try DashModule.decode(data)
    }
}

/// Browse official and community modules and add them to a course.
struct ModulesView: View {
    @State private var store = ModuleStore.shared
    @State private var kind = "all"
    @State private var search = ""
    @State private var opening: ModuleListing?

    var body: some View {
        let shown = store.listings
            .filter { kind == "all" || $0.id.hasPrefix(kind + "/") }
            .filter { search.isEmpty || [$0.title, $0.summary, $0.subject, $0.level ?? "", $0.author].joined(separator: " ").localizedCaseInsensitiveContains(search) }
            .sorted { ($0.isOfficial ? 0 : 1, $0.title) < ($1.isOfficial ? 0 : 1, $1.title) }
        List {
            Section {
                Picker("Show", selection: $kind) {
                    Text("All").tag("all")
                    Text("Official").tag("official")
                    Text("Community").tag("community")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } footer: {
                Text("Ready-made quizzes: official ones from DashCards, and ones shared by teachers. Add any of them to a course and change them however you like.")
            }
            Section {
                if store.loading && store.listings.isEmpty { ProgressView() }
                if let e = store.error { Text(e).foregroundStyle(Theme.wrong) }
                ForEach(shown) { l in
                    Button { opening = l } label: { row(l) }.buttonStyle(.plain)
                }
                if !store.loading && store.error == nil && shown.isEmpty {
                    Text(kind == "community" && search.isEmpty ? "No community modules yet. Share one of yours with Share… on a quiz, test or presentation." : "Nothing matches.")
                        .foregroundStyle(Theme.textFaint)
                }
            }
            Section {
                OpenSharedFileButton(title: "Open a file…")
            } footer: {
                Text("A .dashcards file from another teacher (quizzes, tests, presentations), or a module file.")
            }
        }
        .searchable(text: $search, prompt: "Search modules")
        .navigationTitle("Modules")
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(item: $opening) { l in OpenSharedSheet(source: .listing(l)) }
    }

    private func row(_ l: ModuleListing) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(l.isOfficial ? "Official" : "Community")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(l.isOfficial ? .white : Theme.textMuted)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(l.isOfficial ? Theme.ink : Theme.sidebar))
                Text(l.subject + (l.level.map { " · \($0)" } ?? "")).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            Text(l.title).font(.system(size: 15, weight: .semibold))
            Text(l.summary).font(.system(size: 13)).foregroundStyle(Theme.textMuted).lineLimit(2)
            Text("\(l.quizzes) quiz\(l.quizzes == 1 ? "" : "zes") · \(l.questions) questions · by \(l.author)")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
