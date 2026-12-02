import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore
#if os(macOS)
import AppKit
#else
import UIKit
import PhotosUI
#endif

// Pictures on questions, on screen: showing them (sharp at the size they're drawn),
// and adding them in the editors (a file, Photos, the clipboard, or dropped on the question).
// The files live in MediaStore (DashCardsCore/Media.swift).

/// Bumped when pictures arrive from elsewhere (the other device, a backup), so views showing
/// a "not on this device" placeholder look again.
@MainActor @Observable
final class MediaRevision {
    static let shared = MediaRevision()
    private(set) var count = 0
    func bump() { count += 1 }
}

extension QuestionImage {
    /// The biggest size with this picture's shape that fits in `box`.
    func fitted(in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0 else { return .zero }
        let k = min(box.width / aspect, box.height)
        return CGSize(width: (k * aspect).rounded(.down), height: k.rounded(.down))
    }
}

/// A question's picture, filling its frame (give it the picture's shape), decoded at the pixels it's drawn at.
struct QuestionImageView: View {
    let image: QuestionImage
    var cornerRadius: CGFloat = 0
    /// A hairline round it, for white pictures on white.
    var border = true
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { g in
            let _ = MediaRevision.shared.count
            let px = Int((max(g.size.width, g.size.height) * displayScale).rounded(.up))
            Group {
                if px > 0, let cg = MediaStore.shared.image(image.name, maxPixels: px) {
                    Image(decorative: cg, scale: 1).resizable().interpolation(.high).antialiased(true)
                } else {
                    ZStack {
                        Theme.canvas
                        Image(systemName: "photo").font(.system(size: max(10, min(g.size.width, g.size.height) * 0.22))).foregroundStyle(Theme.textFaint)
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            if border {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(image.altText ?? "Picture")
        .accessibilityAddTraits(.isImage)
    }
}

/// A small copy of a question's picture, for lists, history and grading: fits a `side` × `side` box.
struct QuestionImageThumb: View {
    let image: QuestionImage
    var side: CGFloat = 36

    var body: some View {
        let s = image.fitted(in: CGSize(width: side * 1.4, height: side))
        QuestionImageView(image: image, cornerRadius: 4).frame(width: s.width, height: s.height)
            .help(image.altText ?? "This question has a picture")
    }
}

// MARK: - Bringing pictures in

enum QuestionImageImport {
    /// What the file picker and drops accept: pictures (PNG, JPEG, HEIC…) and PDFs (the first page).
    static let types: [UTType] = [.image, .pdf]
    /// What ⌘V accepts.
    static let pasteTypes: [UTType] = [.png, .jpeg, .heic, .tiff, .image, .pdf, .fileURL]

    enum Failure: LocalizedError {
        case notAPicture
        var errorDescription: String? { "That isn't a picture DashCards can use. Try a PNG, JPEG, HEIC or PDF." }
    }

    /// Scales, strips and stores picture bytes; returns the reference to put on the question.
    static func store(_ data: Data) async throws -> QuestionImage {
        try await Task.detached(priority: .userInitiated) {
            guard let p = MediaImport.prepare(data) else { throw Failure.notAPicture }
            return try MediaStore.shared.save(p)
        }.value
    }

    static func store(fileAt url: URL) async throws -> QuestionImage {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try await store(data)
    }

    /// A drop or a paste: a file, or picture data.
    static func store(_ providers: [NSItemProvider]) async throws -> QuestionImage? {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) {
                let u = (url as? URL) ?? (url as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                if let u { return try await store(fileAt: u) }
            }
            for type in [UTType.pdf, .png, .jpeg, .heic, .tiff, .image] where p.hasItemConformingToTypeIdentifier(type.identifier) {
                if let data = await loadData(p, type) { return try await store(data) }
            }
        }
        return nil
    }

    private static func loadData(_ p: NSItemProvider, _ type: UTType) async -> Data? {
        await withCheckedContinuation { c in
            _ = p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in c.resume(returning: data) }
        }
    }

    /// A picture on the clipboard, if there is one.
    @MainActor static func clipboardData() -> Data? {
        #if os(macOS)
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let u = urls.first,
           let d = try? Data(contentsOf: u), MediaImport.prepare(d) != nil { return d }
        for t in [NSPasteboard.PasteboardType.pdf, .png, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic"), .tiff] {
            if let d = pb.data(forType: t) { return d }
        }
        return nil
        #else
        let pb = UIPasteboard.general
        for t in [UTType.pdf, .png, .jpeg, .heic] {
            if let d = pb.data(forPasteboardType: t.identifier) { return d }
        }
        return pb.image?.pngData()
        #endif
    }

    @MainActor static var clipboardHasPicture: Bool {
        #if os(macOS)
        let pb = NSPasteboard.general
        return pb.availableType(from: [.pdf, .png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]) != nil
        #else
        return UIPasteboard.general.hasImages
        #endif
    }
}

extension View {
    /// Pictures dropped here (from Finder, Photos, a browser) or pasted with ⌘V go on the question.
    /// Paste only reaches this when no text field has the keyboard.
    func acceptsQuestionImage(_ set: @escaping (QuestionImage) -> Void, failed: @escaping (String) -> Void = { _ in }) -> some View {
        modifier(QuestionImageDrop(set: set, failed: failed))
    }
}

private struct QuestionImageDrop: ViewModifier {
    let set: (QuestionImage) -> Void
    let failed: (String) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL, .image, .pdf], isTargeted: $targeted) { providers in
                take(providers)
                return true
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.accent.opacity(0.06)))
                        .overlay { Label("Drop to add the picture", systemImage: "photo.badge.plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accentText) }
                        .allowsHitTesting(false)
                }
            }
            #if os(macOS)
            .onPasteCommand(of: QuestionImageImport.pasteTypes) { providers in take(providers) }
            #endif
    }

    private func take(_ providers: [NSItemProvider]) {
        Task { @MainActor in
            do {
                if let img = try await QuestionImageImport.store(providers) { set(img) }
            } catch {
                failed((error as? LocalizedError)?.errorDescription ?? "Couldn't add that picture.")
            }
        }
    }
}

// MARK: - The editor control

/// Add, replace or remove a question's picture, and describe it for VoiceOver.
struct QuestionImageEditor: View {
    @Binding var image: QuestionImage?
    /// The size of the preview.
    var previewHeight: CGFloat = 96
    @State private var picking = false
    @State private var working = false
    @State private var error: String?
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let img = image {
                HStack(alignment: .top, spacing: 12) {
                    let s = img.fitted(in: CGSize(width: previewHeight * 1.8, height: previewHeight))
                    QuestionImageView(image: img, cornerRadius: 6).frame(width: s.width, height: s.height)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Description", text: Binding(
                            get: { image?.alt ?? "" },
                            set: { v in image?.alt = v.isEmpty ? nil : v }),
                                  prompt: Text("Describe it for VoiceOver (optional)"), axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .lineLimit(1...3)
                            .frame(maxWidth: 360)
                        HStack(spacing: 8) {
                            addMenu(title: "Replace…")
                            Button(role: .destructive) { image = nil } label: { Text("Remove") }
                                .buttonStyle(.borderless).foregroundStyle(Theme.wrong)
                            if !MediaStore.shared.exists(img.name) {
                                Text("Not on this device yet").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    addMenu(title: "Add image…")
                    if working { ProgressView().controlSize(.small) }
                }
            }
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(Theme.wrong).fixedSize(horizontal: false, vertical: true)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: QuestionImageImport.types) { result in
            guard case .success(let url) = result else { return }
            run { try await QuestionImageImport.store(fileAt: url) }
        }
        #if os(iOS)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            run {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw QuestionImageImport.Failure.notAPicture }
                return try await QuestionImageImport.store(data)
            }
        }
        #endif
    }

    @ViewBuilder
    private func addMenu(title: String) -> some View {
        #if os(iOS)
        Menu {
            Button { picking = true } label: { Label("Choose File…", systemImage: "folder") }
            PhotosPicker(selection: $photo, matching: .images) { Label("Photo Library", systemImage: "photo.on.rectangle") }
            Button { paste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
        } label: {
            Label(title, systemImage: "photo.badge.plus")
        }
        .buttonStyle(QuietOrSecondary(quiet: image == nil))
        .fixedSize()
        #else
        // Quiet until there's a picture: most questions have none.
        Button { picking = true } label: { Label(title, systemImage: "photo.badge.plus") }
            .buttonStyle(QuietOrSecondary(quiet: image == nil))
            .help("A PNG, JPEG, HEIC or PDF. You can also drop a picture on the question, or paste one with ⌘V.")
        Button { paste() } label: { Text(image == nil ? "or paste one" : "Paste") }
            .buttonStyle(.borderless).foregroundStyle(image == nil ? Theme.textFaint : Theme.accentText)
            .help("Paste a picture from the clipboard")
        #endif
    }

    private func paste() {
        guard let data = QuestionImageImport.clipboardData() else {
            error = "There's no picture on the clipboard."
            return
        }
        run { try await QuestionImageImport.store(data) }
    }

    private func run(_ work: @escaping () async throws -> QuestionImage) {
        working = true
        error = nil
        Task { @MainActor in
            defer { working = false }
            do {
                image = try await work()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't add that picture."
            }
        }
    }
}

/// A teal text button (adding a picture, when there's none) or the secondary button (replacing one).
private struct QuietOrSecondary: ButtonStyle {
    let quiet: Bool
    func makeBody(configuration: Configuration) -> some View {
        if quiet {
            configuration.label.font(.system(size: 13)).foregroundStyle(Theme.accentText).opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
        } else {
            SecondaryButtonStyle().makeBody(configuration: configuration)
        }
    }
}
