// Everything that was dictated, by day. Rows open in place to compare what was heard with what was written.
import SwiftUI
import TalkspunModel

struct TranscriptsView: View {
    @Bindable var model: AppModel
    /// The one open row.
    @Binding var opened: UUID?
    var searchRequest: Int

    @Environment(\.page) private var page
    @FocusState private var listFocused: Bool
    @WrapperState private var editing: UUID?
    @WrapperState private var selection: Set<UUID> = []
    /// The row the arrow keys move from.
    @WrapperState private var cursor: UUID?
    @WrapperState private var pendingDelete: [UUID] = []

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 0) {
                self.header(scroller)
                if self.model.transcripts.isEmpty { self.empty } else { self.list(scroller) }
            }
        }
        .confirmationDialog(self.pendingDelete.count == 1 ? "Delete this transcript?" : "Delete \(self.pendingDelete.count) transcripts?",
                            isPresented: Binding { !self.pendingDelete.isEmpty } set: { if !$0 { self.pendingDelete = [] } }) {
            Button("Delete", role: .destructive) { self.delete() }
        } message: {
            Text("This cannot be undone.")
        }
        .onDisappear {
            // Dictate shows the newest transcripts, not the last search.
            guard !self.model.query.isEmpty else { return }
            self.model.query = ""
            self.model.actions.search("")
        }
    }

    private func header(_ scroller: ScrollViewProxy) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 28) {
            RuledField(prompt: "Search transcripts", text: self.$model.query, size: 20, weight: .medium,
                       focusRequest: self.searchRequest) { self.move(1, scroller: scroller) }
                .frame(maxWidth: 420)
                .onChange(of: self.model.query) { _, query in self.model.actions.search(query) }
                .onKeyPress(.downArrow) {
                    self.move(1, scroller: scroller)
                    return .handled
                }
            Spacer(minLength: 0)
            if let summary { Text(summary).font(.system(size: 13).monospacedDigit()).foregroundStyle(.quiet).lineLimit(1) }
        }
        .padding(.horizontal, self.page.margin)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var summary: String? {
        let week = self.model.stats.week.reduce(0, +)
        guard week > 0, self.model.query.isEmpty else { return nil }
        let words = "\(Phrases.words(week)) in the last 7 days"
        guard let speed = self.model.stats.wordsPerMinute else { return words }
        return self.page.width < 860 ? words : "\(words), spoken at \(speed) a minute"
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(self.model.query.isEmpty ? "Nothing written yet" : "No transcript has these words")
                .font(.system(size: 28, weight: .medium)).foregroundStyle(.ink)
            Text(self.model.query.isEmpty
                ? (self.model.preferences.keepHistory ? "Whatever you dictate is kept here, on this Mac only."
                    : "\(Brand.name) is set to forget what you dictate. You can change that in Settings.")
                : "Try fewer words, or only the start of one.")
                .font(.system(size: 15)).foregroundStyle(.quiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, self.page.margin)
        .padding(.top, 40)
    }

    // MARK: List

    private func list(_ scroller: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(Day.group(self.model.transcripts)) { day in
                    Section {
                        ForEach(day.records) { self.row($0) }
                    } header: {
                        Text(day.title)
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.ink)
                            .padding(.horizontal, self.page.margin)
                            .padding(.top, 18).padding(.bottom, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.paper)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                if self.model.hasMoreTranscripts {
                    Color.clear.frame(height: 40).onAppear { self.model.actions.loadMoreTranscripts() }
                }
            }
            .padding(.bottom, 24)
        }
        .focusable()
        .focused(self.$listFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard self.editing == nil else { return .ignored }
            self.move(press.key == .downArrow ? 1 : -1, extend: press.modifiers.contains(.shift), scroller: scroller)
            return .handled
        }
        .onKeyPress(keys: [.return, .space]) { _ in
            guard self.editing == nil, let cursor else { return .ignored }
            self.toggle(cursor)
            return .handled
        }
        .onKeyPress(.escape) {
            if self.editing != nil { self.editing = nil; return .handled }
            guard self.opened != nil || !self.selection.isEmpty else { return .ignored }
            self.opened = nil
            self.selection = []
            return .handled
        }
        .onChange(of: self.opened) { self.editing = nil }
        .onDeleteCommand { if self.editing == nil { self.pendingDelete = self.chosen.map(\.id) } }
        .onCopyCommand { self.chosen.isEmpty ? [] : [NSItemProvider(object: self.chosen.map(\.text).joined(separator: "\n\n") as NSString)] }
        .onCommand(#selector(NSResponder.selectAll(_:))) { self.selection = Set(self.model.transcripts.map(\.id)) }
        .onAppear {
            guard let opened else { return }
            self.selection = [opened]
            self.cursor = opened
            scroller.scrollTo(opened, anchor: .center)
        }
    }

    private func row(_ record: TranscriptRecord) -> some View {
        TranscriptRow(record: record, editing: self.$editing, query: self.model.query, open: self.opened == record.id,
                      selected: self.selection.contains(record.id), narrow: self.page.width < 860, model: self.model) {
            self.pendingDelete = [record.id]
        }
        .padding(.horizontal, self.page.margin - 12)
        .contentShape(.rect)
        .onTapGesture {
            guard self.editing != record.id else { return }
            self.listFocused = true
            if NSEvent.modifierFlags.contains(.command) {
                self.selection.formSymmetricDifference([record.id])
            } else {
                self.selection = [record.id]
                self.toggle(record.id)
            }
            self.cursor = record.id
        }
        .contextMenu {
            Button("Copy") { self.model.actions.copy(record.text) }
            Button("Copy what was heard") { self.model.actions.copy(record.heard) }
            Divider()
            Button("Delete", role: .destructive) { self.pendingDelete = [record.id] }
        }
    }

    private var chosen: [TranscriptRecord] { self.model.transcripts.filter { self.selection.contains($0.id) } }

    private func toggle(_ id: UUID) {
        withAnimation(.settle) { self.opened = self.opened == id ? nil : id }
    }

    private func move(_ step: Int, extend: Bool = false, scroller: ScrollViewProxy) {
        let records = self.model.transcripts
        guard !records.isEmpty else { return }
        self.listFocused = true
        let current = self.cursor.flatMap { id in records.firstIndex { $0.id == id } }
        let next = min(records.count - 1, max(0, (current ?? (step > 0 ? -1 : records.count)) + step))
        let id = records[next].id
        self.selection = extend ? self.selection.union([id]) : [id]
        self.cursor = id
        if self.opened != nil, !extend { self.opened = id }
        scroller.scrollTo(id)
    }

    private func delete() {
        self.model.actions.deleteTranscripts(self.pendingDelete)
        self.selection.subtract(self.pendingDelete)
        self.pendingDelete = []
    }

    struct Day: Identifiable {
        var id: Date
        var title: String
        var records: [TranscriptRecord]

        /// Records come newest first, so the calendar is only asked once per day, not once per row.
        static func group(_ records: [TranscriptRecord], calendar: Calendar = .current) -> [Day] {
            var days: [Day] = []
            for record in records {
                if let last = days.last, record.date >= last.id, record.date < last.id.addingTimeInterval(82_800) {
                    days[days.count - 1].records.append(record)
                } else {
                    let start = calendar.startOfDay(for: record.date)
                    if days.last?.id == start { days[days.count - 1].records.append(record); continue }
                    days.append(Day(id: start, title: Phrases.day(record.date), records: [record]))
                }
            }
            return days
        }
    }
}

private struct TranscriptRow: View {
    let record: TranscriptRecord
    @Binding var editing: UUID?
    let query: String
    let open: Bool
    let selected: Bool
    let narrow: Bool
    let model: AppModel
    let delete: () -> Void

    @WrapperState private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(self.record.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 13).monospacedDigit()).foregroundStyle(.quiet)
                .frame(width: self.narrow ? 72 : 84, alignment: .leading)
            if self.open {
                Comparison(record: self.record, model: self.model, editing: self.$editing, delete: self.delete)
            } else {
                Text(self.preview).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.ink).lineLimit(2)
                    .frame(maxWidth: 640, alignment: .leading)
                Spacer(minLength: 24)
                Text(self.record.place).font(.system(size: 13)).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle)
                    .frame(width: self.narrow ? 90 : 130, alignment: .trailing)
                    .opacity(self.hovering ? 0 : 1)
            }
        }
        .overlay(alignment: .topTrailing) {
            if self.hovering, !self.open {
                HStack(spacing: 0) {
                    CopyButton(text: self.record.text, model: self.model, kind: .ghost, size: .small)
                    IconButton(symbol: "trash", label: "Delete", danger: true, action: self.delete)
                }
                .offset(x: 8, y: -7)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, self.open ? 16 : 12)
        .padding(.vertical, self.open ? 16 : 10)
        .background(RoundedRectangle.soft(12).fill(self.background))
        .onHover { self.hovering = $0 }
        .accessibilityElement(children: self.open ? .contain : .combine)
        .accessibilityAddTraits(self.selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(self.open ? "Closes the comparison" : "Compares what was heard with what was written")
    }

    private var background: Color {
        if self.open { return .raised }
        return self.selected || self.hovering ? .fill : .clear
    }

    private var preview: AttributedString {
        // Two lines never need more than this, and long dictations would slow the layout down.
        var text = AttributedString(self.record.text.prefix(400))
        for word in self.query.split(whereSeparator: \.isWhitespace) {
            var from = text.startIndex
            while let found = text[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                text[found].font = .system(size: 15, weight: .bold)
                text[found].underlineStyle = .single
                from = found.upperBound
            }
        }
        return text
    }
}
