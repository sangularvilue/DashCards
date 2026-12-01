import SwiftUI
import DashCardsCore
import UniformTypeIdentifiers

struct CardsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var classId: UUID?
    @State private var count = 30
    @State private var size = CardPDF.Size.standard
    @State private var importing = false
    @State private var confirmRestore: Library?

    var body: some View {
        let lib = store.library
        let cls = classId.flatMap(lib.classGroup)
        NavigationStack {
            Form {
                Section {
                    Picker("Cards for", selection: $classId) {
                        Text("A numbered set, no names").tag(UUID?.none)
                        ForEach(lib.classes) { c in Text("\(lib.displayName(c)) (with names)").tag(UUID?.some(c.id)) }
                    }
                    if cls == nil { Stepper("How many: \(count)", value: $count, in: 1...CodeFamily.standard.cardCount) }
                    Picker("Size", selection: $size) { ForEach(CardPDF.Size.allCases) { Text($0.label).tag($0) } }
                    if let url = pdfURL(cls) {
                        ShareLink(item: url) { Label("Print or share the cards (PDF)", systemImage: "printer") }
                    }
                } footer: {
                    Text("Print at 100% on matte card stock. Don't laminate: glare is the main reason a card isn't read. Students turn the card so their answer's letter is on top, then hold it up facing the front. Holding it by a corner keeps fingers off the pattern.")
                }
                Section("Preview") {
                    HStack(spacing: 16) {
                        ForEach([1, 2], id: \.self) { n in CardThumbnail(number: n, size: size).frame(width: 150, height: 150) }
                    }
                }
                Section {
                    if let url = try? store.exportURL() {
                        ShareLink(item: url) { Label("Save a backup of everything", systemImage: "externaldrive") }
                    }
                    Button { importing = true } label: { Label("Restore from a backup", systemImage: "arrow.counterclockwise") }
                } header: { Text("Backup") } footer: {
                    Text("Your classes, questions and results live only on this device. Save a backup to Files, iCloud Drive or another device now and then.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Cards & backup")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do { confirmRestore = try Library.decode(Data(contentsOf: url)) } catch { store.lastError = "That file isn't a DashCards backup." }
            }
            .confirmationDialog("Replace everything on this device with the backup?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }), titleVisibility: .visible) {
                Button("Replace", role: .destructive) { if let lib = confirmRestore { store.replace(with: lib) }; confirmRestore = nil }
            }
        }
    }

    private func pdfURL(_ cls: ClassGroup?) -> URL? {
        let lib = store.library
        if let cls {
            let roster = lib.roster(cls.id)
            return roster.isEmpty ? nil : try? CardPDF.make(for: roster, size: size, title: lib.displayName(cls))
        }
        return try? CardPDF.make(cards: (1...count).map { CardPDF.Card(number: $0, label: "\($0)") }, size: size, fileName: "DashCards 1-\(count)")
    }
}

/// On-screen picture of a card, drawn exactly as printed.
struct CardThumbnail: View {
    let number: Int
    var size: CardPDF.Size = .standard

    var body: some View {
        Canvas { ctx, s in
            ctx.withCGContext { cg in
                CardPDF.draw(.init(number: number, label: "\(number)"), in: CGRect(origin: .zero, size: s),
                             marginCells: CardArt.marginCells(cardCm: Double(size.inches * 2.54)), ctx: cg)
            }
        }
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }
}
