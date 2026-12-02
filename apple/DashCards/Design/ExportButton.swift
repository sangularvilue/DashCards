import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// A button that saves a file: on the Mac a Save dialog opening in Downloads, on iPad and iPhone
/// "Save to Files". A small menu beside it has Share… and, for PDFs meant for paper, Print….
/// The file is made only when it's asked for.
///
///     ExportButton("Export CSV", systemImage: "tablecells", type: .commaSeparatedText,
///                  fileName: "Unit 3 Test - 3rd Period - grades") { try makeCSV() }
struct ExportButton: View {
    let title: String
    let systemImage: String
    let type: UTType
    /// The suggested name, without the extension.
    let fileName: String
    var printable = false
    /// Print at 100%, never scaled to fit (for pages that must line up with paper).
    var actualSize = false
    var prominent = false
    let make: @MainActor () async throws -> URL

    @State private var busy = false
    @State private var error: String?
    #if os(iOS)
    @State private var document: ExportedFileDocument?
    @State private var exporting = false
    #endif

    init(_ title: String, systemImage: String, type: UTType, fileName: String, printable: Bool = false, actualSize: Bool = false,
         prominent: Bool = false, make: @escaping @MainActor () async throws -> URL) {
        self.title = title
        self.systemImage = systemImage
        self.type = type
        self.fileName = ExportButton.safeName(fileName)
        self.printable = printable
        self.actualSize = actualSize
        self.prominent = prominent
        self.make = make
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { Task { await save() } } label: {
                HStack(spacing: 6) {
                    if busy { ProgressView().controlSize(.small).frame(width: 14, height: 14) } else { Image(systemName: systemImage) }
                    Text(title).lineLimit(1)
                }
                .font(.system(size: 13, weight: prominent ? .semibold : .regular))
                .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Save \(fileName).\(ext)")
            Rectangle().fill(prominent ? Color.white.opacity(0.35) : Theme.lineStrong).frame(width: 1, height: 18)
            Menu {
                Button { Task { await save() } } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                if type != .folder {
                    ShareLink(item: ExportFile(type: type, make: make), preview: SharePreview("\(fileName).\(ext)")) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                }
                if printable {
                    Button { Task { await printIt() } } label: { Label(actualSize ? "Print at actual size…" : "Print…", systemImage: "printer") }
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More ways to export \(title)")
        }
        .foregroundStyle(prominent ? Color.white : Theme.text)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(prominent ? Theme.accent : Theme.window))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(prominent ? Theme.accent : Theme.lineStrong))
        .tint(prominent ? .white : Theme.text)
        .disabled(busy)
        .fixedSize()
        .alert("Couldn't save \(title)", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        #if os(iOS)
        .fileExporter(isPresented: $exporting, document: document, contentType: type, defaultFilename: fileName) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
        }
        #endif
    }

    private var ext: String { type == .folder ? "" : type.preferredFilenameExtension ?? "" }

    @MainActor private func file() async -> URL? {
        busy = true
        defer { busy = false }
        do { return try await make() } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    @MainActor private func save() async {
        guard let url = await file() else { return }
        #if os(macOS)
        do { try await Self.saveWithPanel(url, fileName: fileName, type: type) } catch { self.error = error.localizedDescription }
        #else
        document = ExportedFileDocument(url: url)
        exporting = true
        #endif
    }

    @MainActor private func printIt() async {
        guard let url = await file() else { return }
        TestMarkSheetPDF.print(url, jobName: fileName, actualSize: actualSize)
    }

    #if os(macOS)
    /// Asks where to save a file that's already made (starting in Downloads) and copies it there.
    @MainActor static func saveWithPanel(_ url: URL, fileName: String, type: UTType) async throws {
        let ext = type == .folder ? "" : type.preferredFilenameExtension ?? ""
        let panel = NSSavePanel()
        panel.directoryURL = downloads
        panel.nameFieldStringValue = type == .folder ? safeName(fileName) : "\(safeName(fileName)).\(ext)"
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let response: NSApplication.ModalResponse
        if let window = NSApp.keyWindow { response = await panel.beginSheetModal(for: window) } else { response = panel.runModal() }
        guard response == .OK, let dest = panel.url else { return }
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: url, to: dest)
    }

    /// The user's real Downloads folder (inside the sandbox the container's Downloads points there too).
    static var downloads: URL? {
        if let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Downloads", isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }
    #endif

    /// A name that's safe as a file name everywhere ("/" and ":" become "-").
    static func safeName(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A file made only when it's shared.
struct ExportFile: Transferable {
    let type: UTType
    let make: @MainActor () async throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { SentTransferredFile(try await $0.make()) }
            .exportingCondition { $0.type == .pdf }
        FileRepresentation(exportedContentType: .commaSeparatedText) { SentTransferredFile(try await $0.make()) }
            .exportingCondition { $0.type == .commaSeparatedText }
        FileRepresentation(exportedContentType: .dashCardsFile) { SentTransferredFile(try await $0.make()) }
            .exportingCondition { $0.type == .dashCardsFile }
    }
}

/// A file or folder on disk, for "Save to Files".
struct ExportedFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .folder] }
    let url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url, options: .immediate) }
}
