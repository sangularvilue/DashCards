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
    @State private var openingFile: DashModule?
    @State private var pickingFile = false
    @State private var fileError: String?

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
                    Text(kind == "community" && search.isEmpty ? "No community modules yet. Share one of yours with Share as a module… in a course's quizzes." : "Nothing matches.")
                        .foregroundStyle(Theme.textFaint)
                }
            }
            Section {
                Button { pickingFile = true } label: { Label("Open a module file…", systemImage: "doc") }
                if let fileError { Text(fileError).foregroundStyle(Theme.wrong) }
            }
        }
        .searchable(text: $search, prompt: "Search modules")
        .navigationTitle("Modules")
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(item: $opening) { l in AddModuleSheet(source: .listing(l)) }
        .sheet(item: $openingFile) { m in AddModuleSheet(source: .module(m)) }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.json]) { result in
            fileError = nil
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            do { openingFile = try DashModule.decode(Data(contentsOf: url)) } catch { fileError = "That file isn't a DashCards module." }
        }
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

/// Preview a module, pick which quizzes and which course, and add them.
struct AddModuleSheet: View {
    enum Source: Identifiable {
        case listing(ModuleListing)
        case module(DashModule)
        case url(URL)
        var id: String {
            switch self {
            case .listing(let l): l.id
            case .module(let m): m.id
            case .url(let u): u.absoluteString
            }
        }
    }

    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let source: Source
    @State private var module: DashModule?
    @State private var error: String?
    @State private var courseId: UUID?
    @State private var chosen = Set<String>()
    @State private var added: [String]?

    var body: some View {
        let lib = library.library
        NavigationStack {
            Form {
                if let module {
                    Section {
                        Text(module.summary).foregroundStyle(Theme.textMuted)
                        LabeledContent("By", value: module.author)
                        LabeledContent("Licence", value: module.license)
                    }
                    if let added {
                        Section {
                            Label("Added \(added.joined(separator: ", ")).", systemImage: "checkmark.circle").foregroundStyle(Theme.right)
                        }
                    } else {
                        Section {
                            Picker("Course", selection: $courseId) {
                                if lib.courses.isEmpty { Text("Make a course first").tag(UUID?.none) }
                                ForEach(lib.courses) { c in Text(c.name).tag(UUID?.some(c.id)) }
                            }
                            ForEach(module.parsedQuizzes(), id: \.name) { quiz in
                                Toggle(isOn: Binding(get: { chosen.contains(quiz.name) }, set: { if $0 { chosen.insert(quiz.name) } else { chosen.remove(quiz.name) } })) {
                                    Text("Quiz: \(quiz.name) · \(quiz.questions.count) questions")
                                }
                            }
                            ForEach(module.tests ?? [], id: \.name) { test in
                                Toggle(isOn: Binding(get: { chosen.contains(test.name) }, set: { if $0 { chosen.insert(test.name) } else { chosen.remove(test.name) } })) {
                                    Text("Test: \(test.name) · \(test.items.count) questions · \(formatPoints(test.items.reduce(0) { $0 + $1.points })) points")
                                }
                            }
                        } header: { Text("Add to") }
                    }
                    ForEach(module.tests ?? [], id: \.name) { test in
                        Section("Test: \(test.name)") {
                            if let ins = test.instructions, !ins.isEmpty { Text(ins).foregroundStyle(Theme.textMuted) }
                            ForEach(Array(test.items.enumerated()), id: \.offset) { i, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(i + 1). \(item.prompt)").fontWeight(.medium)
                                    Text("\(item.kind.name) · \(formatPoints(item.points)) point\(item.points == 1 ? "" : "s")")
                                        .font(.caption).foregroundStyle(Theme.textFaint)
                                    if item.kind.isBubbled {
                                        ForEach(Array(item.options.enumerated()), id: \.offset) { k, o in
                                            HStack(spacing: 8) {
                                                LetterTile(letter: item.kind == .trueFalse ? (k == 0 ? "T" : "F") : ["A", "B", "C", "D"][min(k, 3)], size: 20,
                                                           fill: k == item.correct ? Theme.right : Theme.ink)
                                                Text(o).font(.callout)
                                            }
                                        }
                                    } else if let key = item.acceptedAnswers.first ?? item.modelAnswer {
                                        Text("Key: \(key)").font(.callout).foregroundStyle(Theme.textMuted).lineLimit(3)
                                    }
                                    if !item.rubric.isEmpty {
                                        Text("Rubric: " + item.rubric.map { "\($0.name) (\(formatPoints($0.maxPoints)))" }.joined(separator: ", "))
                                            .font(.caption).foregroundStyle(Theme.textFaint)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(module.parsedQuizzes(), id: \.name) { quiz in
                        Section(quiz.name) {
                            ForEach(Array(quiz.questions.enumerated()), id: \.offset) { i, q in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(i + 1). \(q.text)").fontWeight(.medium)
                                    ForEach(Array(q.options.enumerated()), id: \.offset) { k, o in
                                        HStack(spacing: 8) {
                                            LetterTile(letter: q.letter(k), size: 20, fill: k == q.correct ? Theme.right : Theme.ink)
                                            Text(o).font(.callout)
                                        }
                                    }
                                }
                            }
                            ForEach(quiz.problems, id: \.self) { Text($0).foregroundStyle(Theme.wrong).font(.caption) }
                        }
                    }
                } else if let error {
                    Text(error).foregroundStyle(Theme.wrong)
                } else {
                    ProgressView()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(module?.title ?? "Module")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(added == nil ? "Cancel" : "Done") { dismiss() } }
                if added == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            guard let module, let courseId else { return }
                            added = library.update { $0.addModule(module, to: courseId, only: chosen) }
                        }
                        .disabled(module == nil || courseId == nil || chosen.isEmpty)
                    }
                }
            }
            .task { await load() }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 600)
        #endif
    }

    private func load() async {
        do {
            let m: DashModule
            switch source {
            case .module(let mod): m = mod
            case .listing(let l): m = try await ModuleStore.fetch(ModuleCatalog.fileURL(l))
            case .url(let u): m = try await ModuleStore.fetch(u)
            }
            module = m
            chosen = Set(m.quizzes.map(\.name) + (m.tests ?? []).map(\.name))
            courseId = courseId ?? library.library.courses.first?.id
        } catch {
            self.error = "Couldn't open that module."
        }
    }
}

/// Make a module from some of a course's quizzes, to keep or to share with other teachers.
struct ShareModuleSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    @State private var chosen = Set<UUID>()
    @State private var title = ""
    @State private var summary = ""
    @State private var subject = ""
    @State private var level = ""
    @State private var author = ""
    @State private var file: URL?

    var body: some View {
        let lib = library.library
        let sets = lib.questionSets(in: courseId).filter { !$0.questions.isEmpty }
        NavigationStack {
            Form {
                Section {
                    ForEach(sets) { s in
                        Toggle("\(s.name) · \(s.questions.count) questions", isOn: Binding(get: { chosen.contains(s.id) }, set: { if $0 { chosen.insert(s.id) } else { chosen.remove(s.id) } }))
                    }
                } header: { Text("Quizzes to include") }
                Section {
                    TextField("Title", text: $title)
                    TextField("What's in it (one sentence)", text: $summary, axis: .vertical)
                    TextField("Subject, e.g. Latin", text: $subject)
                    TextField("Level, e.g. Grades 6–8 (optional)", text: $level)
                    TextField("Your name or school, as you'd like it shown", text: $author)
                } footer: {
                    Text("Shared modules are published under CC BY 4.0: anyone can use and adapt them, crediting you. Only share questions you wrote, and never students' names.")
                }
                if let file {
                    Section {
                        ExportButton("Save the module file", systemImage: "square.and.arrow.down", type: .json,
                                     fileName: file.deletingPathExtension().lastPathComponent) { file }
                        Link(destination: URL(string: "https://github.com/sangularvilue/DashCards/issues/new?title=Community+module:+\(title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")!) {
                            Label("Submit it to the community (GitHub)", systemImage: "person.3")
                        }
                    } footer: { Text("Attach the file to the GitHub issue. It's checked before it appears on the website and in the app.") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Share as a module")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make file") { make(sets.filter { chosen.contains($0.id) }) }
                        .disabled(chosen.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty || subject.isEmpty || author.isEmpty)
                }
            }
            .onAppear {
                chosen = Set(sets.map(\.id))
                if title.isEmpty { title = lib.course(courseId)?.name ?? "" }
                if subject.isEmpty { subject = lib.course(courseId)?.name ?? "" }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    private func make(_ sets: [QuestionSet]) {
        let slug = title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
            .split(separator: "-").joined(separator: "-")
        let m = DashModule.from(sets, id: "community/\(slug)", title: title.trimmingCharacters(in: .whitespaces),
                                summary: summary.trimmingCharacters(in: .whitespaces).isEmpty ? title : summary,
                                subject: subject, level: level.isEmpty ? nil : level, author: author)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(slug).json")
        if (try? m.encoded().write(to: url, options: .atomic)) != nil { file = url }
    }
}

/// The one handler for dashcards: links. "Add to DashCards" links from the website
/// (dashcards://module?url=https://…) open a module; anything else goes to `other`
/// (on iPhone, the pairing code).
struct ModuleLinkHandler: ViewModifier {
    var other: (URL) -> Void = { _ in }
    @State private var opening: AddModuleSheet.Source?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard url.scheme == "dashcards", url.host == "module" else { other(url); return }
                guard
                      let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                      let file = URL(string: raw), file.scheme == "https" else { return }
                opening = .url(file)
            }
            .sheet(item: $opening) { AddModuleSheet(source: $0) }
    }
}
