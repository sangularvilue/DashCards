import SwiftUI
import DashCardsCore
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Make a quiz in a course: write it here, or paste/upload questions (JSON from
/// an AI chatbot, or the plain-text format). Calls back with the new quiz and
/// whether to open it for writing.
struct NewQuizSheet: View {
    enum Mode: String, CaseIterable { case write, importing }

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    var review = false
    let onCreated: (_ setId: UUID, _ openEditor: Bool) -> Void
    @State private var mode = Mode.write
    @State private var name = ""
    @State private var text = ""
    @State private var picking = false
    @State private var copied = false
    @State private var fileError: String?

    var body: some View {
        let parsed = QuestionImport.parse(text)
        let defaultName = "\(review ? "Review set" : "Quiz") \(store.library.questionSets(in: courseId).filter { $0.isReview == review }.count + 1)"
        NavigationStack {
            Form {
                Section {
                    Picker("How", selection: $mode) {
                        Text("Write it here").tag(Mode.write)
                        Text("Paste or upload").tag(Mode.importing)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    TextField(review ? "Name" : "Quiz name", text: $name, prompt: Text(parsed.name ?? defaultName))
                }
                if mode == .importing {
                    Section {
                        Button { copyPrompt() } label: {
                            Label(copied ? "Copied. Paste it into ChatGPT, Claude or Gemini" : "Copy a prompt for an AI chatbot", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    } footer: {
                        Text("The prompt asks for questions in a format DashCards reads. Add your notes or topic where it says, then paste the chatbot's whole reply below. Check the questions before you use them.")
                    }
                    Section {
                        TextEditor(text: $text)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 200)
                        Button { picking = true } label: { Label("Upload a file (.json or .txt)", systemImage: "square.and.arrow.up") }
                        if let fileError { Text(fileError).foregroundStyle(Theme.wrong) }
                    } header: {
                        Text("Questions")
                    } footer: {
                        Text("JSON from the prompt above, or plain text: a question, then 2–4 answers on their own lines with * before the right one, and a blank line between questions.")
                    }
                    if !text.isEmpty {
                        Section {
                            Label("\(parsed.questions.count) question\(parsed.questions.count == 1 ? "" : "s") ready", systemImage: parsed.questions.isEmpty ? "xmark.circle" : "checkmark.circle")
                                .foregroundStyle(parsed.questions.isEmpty ? Theme.wrong : Theme.right)
                            ForEach(parsed.problems, id: \.self) { Text($0).foregroundStyle(Theme.wrong).font(.callout) }
                            ForEach(Array(parsed.questions.prefix(3).enumerated()), id: \.offset) { i, q in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(i + 1). \(q.text)").fontWeight(.semibold)
                                    ForEach(Array(q.options.enumerated()), id: \.offset) { k, o in
                                        HStack(spacing: 8) {
                                            LetterTile(letter: q.letter(k), size: 20, fill: k == q.correct ? Theme.right : Theme.ink)
                                            Text(rich: o).font(.callout)
                                        }
                                    }
                                }
                            }
                            if parsed.questions.count > 3 { Text("and \(parsed.questions.count - 3) more").foregroundStyle(Theme.textFaint) }
                        } header: { Text("Preview") }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(review ? "New review set" : "New quiz")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .write ? "Create" : "Import") { create(parsed: parsed, defaultName: defaultName) }
                        .disabled(mode == .importing && parsed.questions.isEmpty)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .plainText, .text]) { result in
                fileError = nil
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let s = try? String(contentsOf: url, encoding: .utf8) {
                    text = s
                    if name.isEmpty, QuestionImport.parse(s).name == nil { name = url.deletingPathExtension().lastPathComponent }
                } else {
                    fileError = "Couldn't read that file as text."
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
    }

    private func create(parsed: QuestionImport.Result, defaultName: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let finalName = !trimmed.isEmpty ? trimmed : (mode == .importing ? parsed.name : nil) ?? defaultName
        let questions = mode == .importing ? parsed.questions : []
        guard let set = store.update({ $0.addQuestionSet(to: courseId, name: finalName, questions: questions, review: review) }) else { return }
        dismiss()
        onCreated(set.id, true) // open it either way, to write or to check the imported questions
    }

    private func copyPrompt() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(QuestionImport.chatbotPrompt, forType: .string)
        #else
        UIPasteboard.general.string = QuestionImport.chatbotPrompt
        #endif
        copied = true
    }
}
