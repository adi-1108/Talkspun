// Start with the right spelling. A mishearing can always be added later.
import SwiftUI
import TalkspunModel

struct VocabularyView: View {
    @Bindable var model: AppModel
    @Environment(\.page) private var page

    @WrapperState private var editing: UUID?
    @WrapperState private var spoken = ""
    @WrapperState private var written = ""
    @WrapperState private var caseSensitive = false
    @WrapperState private var focusRequest = 0
    /// Why the last entry was not saved.
    @WrapperState private var problem: String?
    /// Where the second field starts, so the entries below line up with the fields.
    @WrapperState private var spokenColumn: CGFloat = 480

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                self.editor
                if self.model.vocabulary.isEmpty {
                    Text("Good first entries are your own name, your street and the words only your team uses.")
                        .font(.system(size: 15)).foregroundStyle(.quiet).padding(.top, 48)
                } else {
                    self.entries.padding(.top, 44)
                }
            }
            .padding(.horizontal, self.page.margin)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Editor

    private var draft: VocabularyEntry? {
        let spoken = self.spoken.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let written = self.written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty, !self.caseSensitive || !spoken.isEmpty else { return nil }
        return VocabularyEntry(id: self.editing ?? UUID(), spoken: spoken, written: written, caseSensitive: self.caseSensitive)
    }

    private var editor: some View {
        let size: CGFloat = self.page.width < 860 ? 22 : 26
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Right spelling")
                    RuledField(prompt: "Marigold Lane", text: self.$written, size: size, weight: .medium,
                               focusRequest: self.focusRequest, submit: self.save)
                        .accessibilityLabel("Right spelling")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Heard as (optional)")
                    RuledField(prompt: "merry gold lane", text: self.$spoken, size: size, weight: .medium, submit: self.save)
                        .accessibilityLabel("Heard as, separated by commas")
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("editor")).minX } action: { self.spokenColumn = $0 }
            }
            .font(.system(size: 14, weight: .medium)).foregroundStyle(.ink)
            .coordinateSpace(.named("editor"))

            HStack(spacing: 14) {
                if let problem {
                    Text(problem).font(.system(size: 15)).foregroundStyle(Color.danger).lineLimit(2)
                } else {
                    self.example
                }
                Spacer(minLength: 0)
                if !self.spoken.isEmpty || self.caseSensitive {
                    Toggle("Only with these capitals", isOn: self.$caseSensitive).toggleStyle(.checkbox).font(.system(size: 13))
                }
                if self.editing != nil { Button("Cancel", action: self.clear).buttonStyle(.app(.ghost)) }
                Button(self.editing == nil ? "Add" : "Save", action: self.save).buttonStyle(.app(.primary)).disabled(self.draft == nil)
            }
            HStack(spacing: 12) {
                Toggle("Match similar names", isOn: self.$model.preferences.automaticMatching).toggleStyle(AppToggleStyle(showsLabel: true))
                    .fontWeight(.medium).foregroundStyle(.ink)
                Text("Fix close spellings in English, even without an example.").foregroundStyle(.quiet)
            }
            .font(.system(size: 14))
        }
        .onChange(of: [self.spoken, self.written]) { self.problem = nil }
    }

    /// Runs the entry on a sentence, so the effect is visible before it is saved.
    @ViewBuilder private var example: some View {
        if let draft, let word = draft.spoken.first {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("“Open \(word) again”").foregroundStyle(.quiet)
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.quiet)
                    .accessibilityLabel("becomes")
                Text("Open \(Text(draft.written).underline()) again").foregroundStyle(.ink)
            }
            .font(.system(size: 15)).lineLimit(1)
        } else if self.draft != nil {
            Text("You can add this spelling as is.").font(.system(size: 15)).foregroundStyle(.quiet)
        } else {
            Text("Separate misheard spellings with commas.").font(.system(size: 15)).foregroundStyle(.quiet)
        }
    }

    private func save() {
        guard let draft else { return }
        self.model.actions.saveVocabulary(draft)
        // Only what is in the list was saved. Otherwise the words stay here with the reason.
        guard self.model.vocabulary.contains(where: { $0.id == draft.id && $0.spoken == draft.spoken && $0.written == draft.written }) else {
            self.problem = self.model.notice ?? "This entry could not be saved."
            // The reason belongs to this field, not to the last dictation.
            self.model.notice = nil
            return
        }
        self.clear()
        self.focusRequest += 1
    }

    private func clear() {
        self.editing = nil
        self.spoken = ""
        self.written = ""
        self.caseSensitive = false
    }

    private func edit(_ entry: VocabularyEntry) {
        self.editing = entry.id
        self.spoken = entry.spoken.joined(separator: ", ")
        self.written = entry.written
        self.caseSensitive = entry.caseSensitive
        self.focusRequest += 1
    }

    // MARK: Entries

    private var entries: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(self.model.vocabulary) { entry in
                EntryRow(entry: entry, editing: self.editing == entry.id, spokenColumn: self.spokenColumn) { self.edit(entry) } delete: {
                    if self.editing == entry.id { self.clear() }
                    self.model.actions.deleteVocabulary(entry.id)
                }
            }
        }
        .padding(.horizontal, -12)
    }
}

private struct EntryRow: View {
    let entry: VocabularyEntry
    let editing: Bool
    let spokenColumn: CGFloat
    let edit: () -> Void
    let delete: () -> Void
    @WrapperState private var hovering = false

    var body: some View {
        Button(action: self.edit) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(self.entry.written).font(.system(size: 16, weight: .medium)).foregroundStyle(.ink)
                    .padding(.trailing, 20)
                    .frame(width: self.spokenColumn, alignment: .leading)
                Text(self.entry.spoken.map { "“\($0)”" }.formatted(.list(type: .or, width: .standard)))
                    .font(.system(size: 15)).foregroundStyle(.quiet)
                Spacer(minLength: 40)
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(RoundedRectangle.soft(10).fill(self.hovering || self.editing ? Color.fill : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if self.hovering { IconButton(symbol: "trash", label: "Delete \(self.entry.written)", danger: true, action: self.delete).padding(.trailing, 4) }
        }
        .onHover { self.hovering = $0 }
        .contextMenu {
            Button("Edit", action: self.edit)
            Button("Delete", role: .destructive, action: self.delete)
        }
        .onDeleteCommand(perform: self.delete)
        .accessibilityLabel(self.entry.spoken.isEmpty ? self.entry.written : "\(self.entry.spoken.joined(separator: " or ")) is written \(self.entry.written)")
        .accessibilityHint("Edits this entry")
        .accessibilityAction(named: "Delete", self.delete)
    }
}
