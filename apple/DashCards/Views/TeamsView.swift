import SwiftUI
import DashCardsCore

/// Sort a class into named teams: shuffle into N teams, rename them, move students.
struct TeamsEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let classId: UUID
    @State private var count = 2

    var body: some View {
        let lib = store.library
        let teams = lib.teams(in: classId)
        let roster = lib.roster(classId)
        NavigationStack {
            Form {
                Section {
                    Stepper("\(count) teams", value: $count, in: 2...8)
                    Button(teams.isEmpty ? "Make \(count) teams at random" : "Shuffle everyone into \(count) teams") {
                        store.update { $0.shuffleTeams(in: classId, count: count) }
                    }
                } footer: {
                    Text("Students are dealt out evenly at random. Team names you've already typed are kept. Every student still answers every question with their own card.")
                }
                ForEach(teams) { team in
                    Section {
                        TextField("Team name", text: Binding(get: { team.name }, set: { v in store.update { $0.renameTeam(team.id, in: classId, to: v) } }))
                            .font(.system(size: 15, weight: .semibold))
                        let members = roster.filter { $0.teamId == team.id }
                        ForEach(members) { e in member(e, teams: teams) }
                        if members.isEmpty { Text("No one yet").foregroundStyle(Theme.textFaint) }
                    } header: {
                        HStack {
                            Text("\(members(team, roster).count) students")
                            Spacer()
                            Button("Remove team", role: .destructive) { store.update { $0.removeTeam(team.id, from: classId) } }
                                .font(.system(size: 12))
                        }
                    }
                }
                let loose = roster.filter { e in !teams.contains { $0.id == e.teamId } }
                if !teams.isEmpty && !loose.isEmpty {
                    Section("Not on a team") {
                        ForEach(loose) { e in member(e, teams: teams) }
                    }
                }
                if !teams.isEmpty {
                    Section {
                        Button("Add a team") { store.update { $0.addTeam(to: classId) } }
                        Button("Remove all teams", role: .destructive) { store.update { $0.clearTeams(in: classId) } }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Teams")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if teams.count >= 2 { count = teams.count } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }

    private func members(_ team: Team, _ roster: [Enrollment]) -> [Enrollment] { roster.filter { $0.teamId == team.id } }

    private func member(_ e: Enrollment, teams: [Team]) -> some View {
        HStack(spacing: 10) {
            CardChip(number: e.card)
            Text(e.name)
            Spacer()
            Picker("Team", selection: Binding(get: { e.teamId }, set: { t in store.update { $0.setTeam(t, for: e.id) } })) {
                Text("No team").tag(UUID?.none)
                ForEach(teams) { t in Text(t.name).tag(UUID?.some(t.id)) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// "Play as individuals or teams": where the teams come from, how they score, and ways to edit them.
struct TeamGameOptions: View {
    @Environment(LibraryStore.self) private var store
    let classId: UUID?
    @AppStorage("run.teamRule") private var teamRule = ""
    /// Empty until the teacher picks: then houses if the class has them (see `preferredTeamSource`).
    @AppStorage("run.teamSource") private var source = ""
    @AppStorage("run.teamCount") private var count = 2
    @AppStorage("run.teamOnlyAnswering") private var onlyAnswering = true
    @State private var editingClassTeams = false
    @State private var editingHouses = false

    var body: some View {
        let lib = store.library
        let src = TeamSource(rawValue: source) ?? classId.map(lib.preferredTeamSource) ?? .random
        let available: (TeamSource) -> Bool = { s in
            classId.flatMap { lib.teamGame(for: $0, rule: .average, source: s, randomCount: 2) } != nil
        }
        VStack(alignment: .leading, spacing: 10) {
            row("Play as") {
                Picker("Play as", selection: Binding(get: { teamRule.isEmpty ? "" : "teams" },
                                                     set: { teamRule = $0.isEmpty ? "" : (TeamRule(rawValue: teamRule) ?? .average).rawValue })) {
                    Text("Individuals").tag("")
                    Text("Teams").tag("teams")
                }
            }
            if let rule = TeamRule(rawValue: teamRule) {
                row("Teams") {
                    Picker("Teams", selection: Binding(get: { src.rawValue }, set: { source = $0 })) {
                        ForEach(TeamSource.allCases, id: \.self) { s in
                            Text(s.name + (available(s) ? "" : " (none yet)")).tag(s.rawValue)
                        }
                    }
                }
                if src == .random {
                    Stepper("\(count) teams, shuffled when you start", value: $count, in: 2...8).font(.system(size: 13))
                }
                row("Scoring") {
                    Picker("Scoring", selection: $teamRule) {
                        ForEach(TeamRule.allCases, id: \.self) { r in Text(r.name).tag(r.rawValue) }
                    }
                }
                Text(rule.explanation + (available(src) ? "" : " " + missing(src)))
                    .font(.system(size: 12)).foregroundStyle(available(src) ? Theme.textFaint : Theme.wrong)
                    .fixedSize(horizontal: false, vertical: true)
                if rule != .total {
                    Toggle("Don't count absent students", isOn: $onlyAnswering).font(.system(size: 13))
                    Text(onlyAnswering
                         ? "A student counts for their team from the first question they answer, so someone who's away doesn't cost their team. After that, a skipped question counts as wrong."
                         : "Every student on the roster counts for their team on every question; anyone who doesn't answer, absent or not, counts as wrong. Best for tests.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let classId, src != .random, let g = lib.teamGame(for: classId, rule: rule, source: src) {
                    // The teams exactly as the scoreboard will name them.
                    Text("Playing: " + g.teams.map { t in "\(t.name) (\(g.teamOf.values.filter { $0 == t.id }.count))" }.joined(separator: " · "))
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if src == .houses, case let n = lib.studentsWithoutHouse(in: classId).count, n > 0 {
                        Text("\(n) student\(n == 1 ? " has" : "s have") no house, so they play together as \"\(Library.noHouseName)\". Give them houses with Houses…")
                            .font(.system(size: 12)).foregroundStyle(Theme.wrong)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 14) {
                    if let classId { Button("Class teams…") { editingClassTeams = true }
                        .sheet(isPresented: $editingClassTeams) { TeamsEditor(classId: classId) } }
                    Button("Houses…") { editingHouses = true }
                        .sheet(isPresented: $editingHouses) { HousesEditor() }
                }
                .buttonStyle(.borderless).font(.system(size: 12))
            }
        }
    }

    private func missing(_ s: TeamSource) -> String {
        switch s {
        case .random: "This class needs at least two students."
        case .classTeams: "This class has no saved teams yet: make some with Class teams…"
        case .houses: "No houses yet, or this class's students aren't in at least two: set them up with Houses…"
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder control: () -> C) -> some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
    }
}

/// School houses: teams saved on each student, the same in every class.
struct HousesEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var newHouse = ""

    var body: some View {
        let lib = store.library
        let houses = lib.houses
        let students = lib.students
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        NavigationStack {
            Form {
                Section {
                    ForEach(houses) { h in
                        HStack {
                            TextField("House name", text: Binding(get: { h.name }, set: { v in store.update { $0.renameHouse(h.id, to: v) } }))
                            Text("\(lib.students.filter { $0.houseId == h.id }.count)").monospacedDigit().foregroundStyle(Theme.textFaint)
                            Button(role: .destructive) { store.update { $0.removeHouse(h.id) } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove \(h.name)")
                        }
                    }
                    HStack {
                        TextField("New house, e.g. Gryphon", text: $newHouse)
                        Button("Add") {
                            store.update { $0.addHouse(named: newHouse.trimmingCharacters(in: .whitespaces)) }
                            newHouse = ""
                        }
                    }
                } header: {
                    Text("Houses")
                } footer: {
                    Text("A house belongs to the student, so it's the same in every class. Pick “Houses” under Teams when you start a game.")
                }
                if !houses.isEmpty {
                    Section("Students") {
                        TextField("Search", text: $search)
                        ForEach(students) { s in
                            HStack {
                                Text(s.name)
                                Spacer()
                                Picker("House", selection: Binding(get: { s.houseId }, set: { h in store.update { $0.setHouse(h, for: s.id) } })) {
                                    Text("No house").tag(UUID?.none)
                                    ForEach(houses) { h in Text(h.name).tag(UUID?.some(h.id)) }
                                }
                                .labelsHidden().fixedSize()
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Houses")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }
}
