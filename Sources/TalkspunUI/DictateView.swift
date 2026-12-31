// The page the app opens on: what was said last, what is being said now, or the one thing still missing.
import SwiftUI
import TalkspunModel

struct DictateView: View {
    @Bindable var model: AppModel
    /// Opens one transcript on its own page.
    var open: (UUID?) -> Void

    @Environment(\.page) private var page
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @WrapperState private var heroEnd = HeroEnd()
    /// The user asked how to allow typing although there is text to show.
    @WrapperState private var wantsTypingGuide = false

    private enum Desk {
        case microphone, pack, typing, empty
        case active
        case failed(String)
        case text(TranscriptRecord)
    }

    /// One thing at a time: a problem that blocks dictation, then the text, then what would make it better.
    private var desk: Desk {
        if self.model.phase.isActive { return .active }
        if case let .failed(message) = self.model.phase { return .failed(message) }
        if self.model.microphone != .granted { return .microphone }
        if !self.model.canDictate { return .pack }
        if self.model.typing != .granted, self.wantsTypingGuide { return .typing }
        if let record = self.model.latest ?? self.model.transcripts.first { return .text(record) }
        return self.model.typing == .granted ? .empty : .typing
    }

    private var compact: Bool { self.page.width < 860 || self.page.height < 600 }

    var body: some View {
        let desk = self.desk
        let sentence = self.sentence(desk)
        let live = self.model.phase.isActive

        // While talking the size stays put and older lines leave at the top. A finished text shrinks to be read whole.
        func size(_ room: CGFloat) -> CGFloat? {
            if live { return self.page.hero * self.scale }
            return HeroMeasure.size(for: sentence, page: self.page, height: room, scale: self.scale)
        }

        return Stage(model: self.model, heroEnd: self.heroEnd, progress: self.progress,
                     scrolls: { size($0) == nil }, belowHeight: self.page.height * 0.42) { room in
            if case .empty = desk {
                KeySentence(model: self.model, ending: "and talk", size: self.page.hero * self.scale) {
                    self.heroEnd = $0
                }
            } else if let size = size(room) {
                HeroText(text: sentence, size: size, color: self.isWaiting ? .quiet : .ink) { self.heroEnd = $0 }
                    .textSelection(.enabled)
            } else {
                ScrollView {
                    HeroText(text: sentence, size: (self.compact ? 17 : 19) * self.scale) { _ in self.heroEnd = HeroEnd() }
                        .textSelection(.enabled)
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: room)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 26)
                    }
                }
            }
        } below: {
            VStack(alignment: .leading, spacing: 0) {
                self.controls(desk)
                Spacer(minLength: 24)
                self.earlier(desk)
            }
            .padding(.bottom, 24)
        }
        .onChange(of: self.model.typing) { _, state in if state == .granted { self.wantsTypingGuide = false } }
    }

    /// The microphone is not open yet, or already closed, so the page stays grey.
    private var isWaiting: Bool { self.model.phase == .starting || (self.model.phase == .listening && self.model.draft.isEmpty) }

    private func sentence(_ desk: Desk) -> String {
        switch desk {
        case .microphone: self.model.microphone == .denied ? "\(Brand.name) can’t hear you yet" : "\(Brand.name) needs your microphone"
        case .pack: PackChooser.sentence(self.model)
        case .typing: self.model.typingProblem == nil ? "Let \(Brand.name) type for you" : "One more click for typing"
        case .empty: ""
        case .active:
            switch self.model.phase {
            case .starting: "Getting ready"
            case .listening where self.model.draft.isEmpty: "Go ahead"
            default: self.model.draft
            }
        case let .failed(message): message
        case let .text(record): record.text
        }
    }

    // MARK: Below the line

    @ViewBuilder private func controls(_ desk: Desk) -> some View {
        switch desk {
        case .microphone:
            let denied = self.model.microphone == .denied
            self.step(denied ? "The microphone is switched off for \(Brand.name) in System Settings, under Privacy & Security."
                : "It is on only while you dictate, and the sound never leaves this Mac.") {
                Button(denied ? "Open System Settings" : "Allow microphone") {
                    denied ? self.model.actions.openMicrophoneSettings() : self.model.actions.requestMicrophone()
                }
                .buttonStyle(.app(.primary))
            }
        case .pack:
            PackChooser(model: self.model)
        case .typing:
            VStack(alignment: .leading, spacing: 18) {
                if self.model.typingProblem == nil { self.explanation(TypingAccess.reason) }
                TypingGuide(problem: self.model.typingProblem)
                HStack(spacing: 8) {
                    Button("Open System Settings") { self.model.actions.requestTyping() }.buttonStyle(.app(.primary))
                    Button("Start without it") {
                        self.wantsTypingGuide = false
                        self.model.actions.toggleDictation()
                    }
                    .buttonStyle(.app(.ghost))
                }
                if !self.compact { Text(TypingAccess.without).font(.system(size: 13)).foregroundStyle(.quiet) }
            }
        case .active:
            HStack(spacing: 14) {
                Button("Stop") {
                    // Before the microphone is open there is nothing to keep.
                    self.model.phase == .starting ? self.model.actions.cancelDictation() : self.model.actions.toggleDictation()
                }
                .buttonStyle(.app(.primary))
                .disabled(self.model.phase == .finishing)
                if self.model.typing == .granted {
                    Keycaps(shortcut: self.model.preferences.shortcut, pressed: self.model.phase == .listening)
                }
                Spacer(minLength: 12)
                self.status
                Button("Cancel") { self.model.actions.cancelDictation() }.buttonStyle(.app()).help("Escape")
            }
        case .failed:
            HStack(spacing: 14) {
                Button("Try again") { self.model.actions.toggleDictation() }.buttonStyle(.app(.primary))
                self.hint
            }
        case .empty:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    self.start
                    Text("Your words land wherever the cursor is.").font(.system(size: 14)).foregroundStyle(.quiet)
                }
                self.typingNote
            }
        case let .text(record):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    self.start
                    self.hint
                    Spacer(minLength: 12)
                    Text(self.delivery(record)).font(.system(size: 13).monospacedDigit()).foregroundStyle(.quiet).lineLimit(1)
                    HStack(spacing: 8) {
                        if !self.compact, !record.heard.isEmpty, record.heard != record.text {
                            Button("Compare") { self.open(record.id) }.buttonStyle(.app(.ghost))
                                .help("Shows what was heard next to what was written")
                        }
                        CopyButton(text: record.text, model: self.model)
                    }
                }
                self.typingNote
            }
        }
    }

    /// Dictation works without typing access, so this stays a note under the text and never takes the page.
    @ViewBuilder private var typingNote: some View {
        if self.model.typing != .granted || self.model.typingProblem != nil {
            HStack(alignment: .center, spacing: 14) {
                Text(self.model.typingProblem ?? "Without typing access the shortcut is off, and text waits on the clipboard.")
                    .font(.system(size: 13)).lineSpacing(2).foregroundStyle(.quiet).lineLimit(3)
                    .frame(maxWidth: self.model.typingProblem == nil ? nil : 560, alignment: .leading)
                    .fixedSize(horizontal: self.model.typingProblem == nil, vertical: true)
                if self.model.typingProblem == nil {
                    Button("Show me how") { self.wantsTypingGuide = true }.buttonStyle(.app(.secondary, .small))
                } else if self.model.typing != .granted {
                    Button("Open System Settings") { self.model.actions.requestTyping() }.buttonStyle(.app(.secondary, .small)).fixedSize()
                }
            }
        }
    }

    private var start: some View {
        Button("Start dictating") { self.model.actions.toggleDictation() }.buttonStyle(.app(.primary))
    }

    /// The shortcut only works with typing access, so it is not offered without.
    @ViewBuilder private var hint: some View {
        if self.model.typing == .granted {
            HStack(spacing: 8) {
                Text(self.model.preferences.activation == .toggle ? "or press" : "or hold").font(.system(size: 14)).foregroundStyle(.quiet)
                Keycaps(shortcut: self.model.preferences.shortcut)
            }
            .fixedSize()
        }
    }

    private var status: some View {
        Group {
            switch self.model.phase {
            case .listening:
                HStack(spacing: 6) {
                    Text("Listening")
                    if let since = self.model.listeningSince { Text(since, style: .timer).monospacedDigit() }
                }
                .foregroundStyle(.ember)
            case .finishing: Text("Finishing").foregroundStyle(.quiet)
            default: EmptyView()
            }
        }
        .font(.system(size: 14, weight: .medium))
        .fixedSize()
    }

    private func step(_ explanation: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            self.explanation(explanation)
            action()
        }
    }

    private func explanation(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).lineSpacing(3).foregroundStyle(.quiet)
            .frame(maxWidth: 600, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func delivery(_ record: TranscriptRecord) -> String {
        if let notice = self.model.notice { return notice }
        var parts: [String] = []
        if !record.place.isEmpty { parts.append(record.place) }
        if record.source == .dictation, record.latencyMilliseconds > 0 {
            parts.append("\(Phrases.seconds(record.latencyMilliseconds / 1000)) after you stopped")
        }
        return parts.joined(separator: ", ")
    }

    private var progress: CGFloat {
        guard case .pack = self.desk else { return 0 }
        return self.model.packs.compactMap { if case let .downloading(value) = $0.state { CGFloat(value) } else { nil } }.max() ?? 0
    }

    // MARK: Earlier

    /// Only text and dictation leave room for the past. Setup steps stand alone.
    private func recent(_ desk: Desk) -> [TranscriptRecord] {
        let shown: UUID?
        switch desk {
        case .microphone, .pack, .typing: return []
        case let .text(record): shown = record.id
        default: shown = nil
        }
        // The line may not move when the note about typing access appears, so the note takes the place of a row.
        let note: CGFloat = if case .text = desk, self.model.typing != .granted || self.model.typingProblem != nil { 44 } else { 0 }
        let count = min(5, max(1, Int((self.page.height * 0.42 - 140 - note) / 36)))
        return Array(self.model.transcripts.lazy.filter { $0.id != shown }.prefix(count))
    }

    @ViewBuilder private func earlier(_ desk: Desk) -> some View {
        let records = self.recent(desk)
        // While someone is talking, the past steps back but stays readable.
        let live = self.model.phase.isActive
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Earlier").font(.system(size: 14, weight: .semibold)).foregroundStyle(live ? .quiet : .ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("All transcripts") { self.open(nil) }.buttonStyle(.app(.ghost, .small)).padding(.trailing, -12)
                }
                ForEach(records) { record in EarlierRow(record: record, dimmed: live) { self.open(record.id) } }
            }
            .animation(.settle, value: live)
        }
    }
}

private struct EarlierRow: View {
    let record: TranscriptRecord
    var dimmed = false
    let open: () -> Void
    @WrapperState private var hovering = false

    var body: some View {
        Button(action: self.open) {
            HStack(spacing: 0) {
                Text(Phrases.moment(self.record.date)).monospacedDigit().foregroundStyle(.quiet)
                    .frame(width: 88, alignment: .leading)
                Text(self.record.text).foregroundStyle(self.dimmed ? .quiet : .ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 14))
            .frame(height: 36)
            .background(RoundedRectangle.soft(8).fill(self.hovering ? Color.fill : .clear).padding(.horizontal, -10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { self.hovering = $0 }
        .accessibilityLabel("\(Phrases.moment(self.record.date)), \(self.record.text)")
        .accessibilityHint("Shows this transcript")
    }
}
