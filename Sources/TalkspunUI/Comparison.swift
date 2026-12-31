// What was heard next to what was written, sentence by sentence, with every difference marked on its own side.
import SwiftUI
import TalkspunModel

struct Comparison: View {
    let record: TranscriptRecord
    let model: AppModel
    let delete: () -> Void

    @Environment(\.page) private var page

    var body: some View {
        if self.model.corrections[self.record.id] != nil {
            EditTranscript(record: self.record, model: self.model, text: Binding {
                self.model.corrections[self.record.id] ?? self.record.text
            } set: { self.model.corrections[self.record.id] = $0 }) {
                self.model.corrections[self.record.id] = nil
            }
        } else {
            self.comparison
        }
    }

    private var comparison: some View {
        let diff = WordDiff(heard: self.record.heard, written: self.record.text)
        return VStack(alignment: .leading, spacing: 18) {
            if diff.isEmpty {
                Text(self.record.text).font(.system(size: 17)).lineSpacing(5).foregroundStyle(.ink)
                    .frame(maxWidth: 640, alignment: .leading)
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: self.page.width < 860 ? 24 : 40, verticalSpacing: 12) {
                    GridRow {
                        Text("Heard")
                        Text("Written")
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                    // Sentences start at the same height on both sides, so a long dictation can be checked line by line.
                    ForEach(diff.sentences.indices, id: \.self) { index in
                        GridRow {
                            Text(WordDiff.text(diff.sentences[index].heard) {
                                $0.strikethroughStyle = .single
                                $0.foregroundColor = .danger
                            })
                            .foregroundStyle(.quiet)
                            .accessibilityLabel(Self.spoken(diff.sentences[index].heard, change: "left out"))
                            Text(WordDiff.text(diff.sentences[index].written) {
                                $0.underlineStyle = .single
                                $0.font = .system(size: 16, weight: .semibold)
                            })
                            .foregroundStyle(.ink)
                            .accessibilityLabel(Self.spoken(diff.sentences[index].written, change: "new"))
                        }
                        .font(.system(size: 16)).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    if !self.record.heard.isEmpty { Text(diff.summary).fontWeight(.medium).foregroundStyle(.ink) }
                    Text(self.facts).foregroundStyle(.quiet)
                }
                .font(.system(size: 13).monospacedDigit())
                .padding(.bottom, 6)
                Spacer(minLength: 16)
                Button("Correct") { self.model.corrections[self.record.id] = self.record.text }
                    .buttonStyle(.app(.ghost, .small))
                    .keyboardShortcut("e", modifiers: .command)
                    .padding(.trailing, 6)
                CopyButton(text: self.record.text, model: self.model, size: .small)
                IconButton(symbol: "trash", label: "Delete", danger: true, action: self.delete)
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var facts: String {
        var parts = [Phrases.words(self.record.words)]
        if self.record.audioSeconds > 0 { parts[0] += " in \(Phrases.length(self.record.audioSeconds))" }
        if !self.record.place.isEmpty { parts.append(self.record.place) }
        if let language = Phrases.language(self.record.language) { parts.append(language) }
        if self.record.source == .dictation, self.record.latencyMilliseconds > 0 {
            parts.append("ready \(Phrases.seconds(self.record.latencyMilliseconds / 1000)) after you stopped")
        }
        return parts.joined(separator: ", ")
    }

    /// VoiceOver cannot see the marks, so it hears them.
    private static func spoken(_ words: [WordDiff.Word], change: String) -> String {
        words.map { $0.changed ? "\($0.text), \(change)," : $0.text }.joined(separator: " ")
    }
}

private struct EditTranscript: View {
    let record: TranscriptRecord
    let model: AppModel
    @Binding var text: String
    let close: () -> Void

    @WrapperState private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        let fix = Correction(self.record, edited: self.text)
        VStack(alignment: .leading, spacing: 12) {
            Text("Written").fontWeight(.semibold)
            TextEditor(text: self.$text)
                .font(.system(size: 17)).lineSpacing(5).scrollContentBackground(.hidden)
                .frame(height: 92).padding(.horizontal, -5)
                .overlay(alignment: .bottom) { Rectangle().fill(.ink).frame(height: 1) }
                .accessibilityLabel("Written text")
                .focused(self.$focused)
            if let problem { Text(problem).foregroundStyle(Color.danger) }
            HStack(spacing: 10) {
                if let fix {
                    Text("“\(fix.spoken)” → “\(fix.written)”").foregroundStyle(.quiet)
                } else {
                    Text("Change one name to add it to Vocabulary.").foregroundStyle(.quiet)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: self.close).buttonStyle(.app(.ghost, .small))
                Button("Save") { self.save(nil) }.buttonStyle(.app(fix?.preferRemember == true ? .secondary : .primary, .small))
                    .disabled(self.text == self.record.text || self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let fix {
                    Button("Save and remember") { self.save(fix) }.buttonStyle(.app(fix.preferRemember ? .primary : .secondary, .small))
                }
            }
        }
        .font(.system(size: 13)).foregroundStyle(.ink)
        .onAppear { self.focused = true }
        .onChange(of: self.text) { self.problem = nil }
    }

    private func save(_ fix: Correction?) {
        var corrected = self.record
        corrected.text = self.text
        self.problem = self.model.save(corrected, remembering: fix)
        if self.problem == nil { self.close() }
    }
}

extension AppModel {
    func save(_ record: TranscriptRecord, remembering fix: Correction?) -> String? {
        if let fix {
            let entry = fix.entry(in: self.vocabulary)
            self.actions.saveVocabulary(entry)
            guard self.vocabulary.contains(entry) else {
                defer { self.notice = nil }
                return self.notice ?? "This spelling could not be saved."
            }
        }
        do {
            try self.actions.saveTranscript(record)
            return nil
        } catch {
            return fix == nil ? "The transcript could not be saved." : "Spelling remembered. The transcript could not be saved."
        }
    }
}

/// Which words the cleanup removed and which it wrote.
struct WordDiff {
    struct Word: Equatable {
        var text: String
        var changed: Bool
        var separator: String
    }

    var heard: [Word]
    var written: [Word]

    init(heard: String, written: String) {
        let before = heard.split(whereSeparator: \.isWhitespace)
        let after = written.split(whereSeparator: \.isWhitespace)
        // Capitals and punctuation change in almost every sentence. Marking them would hide the words that matter.
        let difference = after.map(Self.key).difference(from: before.map(Self.key))
        var removed = Set<Int>(), added = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): added.insert(offset)
            }
        }
        func words(_ parts: [Substring], changed: Set<Int>) -> [Word] {
            parts.enumerated().map { index, part in
                let start = index == 0 ? part.base.startIndex : parts[index - 1].endIndex
                return Word(text: String(part), changed: changed.contains(index), separator: String(part.base[start..<part.startIndex]))
            }
        }
        self.heard = words(before, changed: removed)
        self.written = words(after, changed: added)
    }

    var isEmpty: Bool { !self.heard.contains(where: \.changed) && !self.written.contains(where: \.changed) }

    private static func key(_ word: Substring) -> String {
        let bare = word.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters)
        return bare.isEmpty ? String(word) : bare
    }

    /// The written sentences, each with the part of the recording it came from.
    var sentences: [(heard: [Word], written: [Word])] {
        // Keep lists together. The period in "1." does not end a sentence.
        if self.written.contains(where: { $0.separator.contains(where: \.isNewline) }) { return [(self.heard, self.written)] }
        // Unchanged words appear in the same order on both sides, which ties the two texts together.
        let anchors = self.heard.indices.filter { !self.heard[$0].changed }
        var result: [(heard: [Word], written: [Word])] = []
        var heardStart = 0, writtenStart = 0, matched = 0, lastMatched: Int?
        for (index, word) in self.written.enumerated() {
            if !word.changed {
                lastMatched = anchors[matched]
                matched += 1
            }
            let isLast = index == self.written.count - 1
            guard isLast || word.text.trimmingCharacters(in: Self.quotes).last.map(".!?…".contains) == true,
                  let lastMatched, isLast || lastMatched >= heardStart else { continue }
            let heardEnd = isLast ? self.heard.count : lastMatched + 1
            result.append((Array(self.heard[heardStart..<heardEnd]), Array(self.written[writtenStart...index])))
            heardStart = heardEnd
            writtenStart = index + 1
        }
        return result.isEmpty ? [(self.heard, self.written)] : result
    }

    private static let quotes = CharacterSet(charactersIn: "\"”’»)")

    private static let breaks = #"\b(?:new (?:line|paragraph)|end (?:of )?list)\b"#
    private static let bullet = #"\b(?:(?:next )?bullet(?: ?point)?|next point|dash)\b"#
    private static let number = #"\b(?:(?:(?:number|point|step) )?(?:\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)|"#
        + #"first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth)\b"#

    /// "3 words left out, 1 changed".
    var summary: String {
        var leftOut = 0, changed = 0, added = 0, h = 0, w = 0
        while h < self.heard.count || w < self.written.count {
            var removed = 0, new = 0
            let start = h
            while h < self.heard.count, self.heard[h].changed { h += 1 }
            var omitted = self.heard[start..<h].map { Self.key($0.text[...]) }.joined(separator: " ")
            let newline = w < self.written.count && self.written[w].separator.contains(where: \.isNewline)
            let line = w < self.written.count && (w == 0 || newline)
            let bullet = line && self.written[w].text == "-"
            let marker = bullet || (line && TranscriptRecord.isNumberMarker(self.written[w].text[...]))
            if newline || marker {
                omitted = omitted.replacingOccurrences(of: Self.breaks, with: "", options: .regularExpression)
            }
            if marker {
                let pattern = bullet ? Self.bullet : Self.number
                if let command = omitted.range(of: pattern, options: .regularExpression) { omitted.removeSubrange(command) }
            }
            removed = omitted.split(separator: " ").filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }.count
            if marker && self.written[w].changed { w += 1 }
            while w < self.written.count, self.written[w].changed {
                if self.written[w].text.contains(where: { $0.isLetter || $0.isNumber }) { new += 1 }
                w += 1
            }
            changed += min(removed, new)
            leftOut += max(0, removed - new)
            added += max(0, new - removed)
            h += 1
            w += 1
        }
        var parts: [String] = []
        if leftOut > 0 { parts.append("\(Phrases.words(leftOut)) left out") }
        if changed > 0 { parts.append(parts.isEmpty ? "\(Phrases.words(changed)) changed" : "\(changed) changed") }
        if added > 0 { parts.append(parts.isEmpty ? "\(Phrases.words(added)) added" : "\(added) added") }
        return parts.isEmpty ? "Written word for word as heard" : parts.joined(separator: ", ")
    }

    /// Neighbouring changed words share one mark, so a removed phrase reads as one stroke.
    static func text(_ words: [Word], mark: (inout AttributedString) -> Void) -> AttributedString {
        var result = AttributedString()
        var index = 0
        while index < words.count {
            var end = index + 1
            while end < words.count, words[end].changed == words[index].changed { end += 1 }
            if index > 0 || words[index].separator.contains(where: \.isNewline) { result += AttributedString(words[index].separator) }
            var run = AttributedString(words[index].text + words[(index + 1)..<end].map { $0.separator + $0.text }.joined())
            // An underline under a bullet looks like an equals sign.
            if words[index].changed && words[index].text != "-" {
                // The comma after a new word is not part of the mark.
                let tail = run.characters.reversed().prefix { ",.;:!?".contains($0) }.count
                let body = run.characters.index(run.endIndex, offsetBy: -tail)
                var marked = AttributedString(run[run.startIndex..<body])
                mark(&marked)
                run.replaceSubrange(run.startIndex..<body, with: marked)
            }
            result += run
            index = end
        }
        return result
    }
}

/// Only offer to remember a single change. If cleanup already changed the spelling, show the words
/// from the recording between the two unchanged neighbours.
struct Correction: Equatable {
    let spoken: String
    let written: String

    init?(_ record: TranscriptRecord, edited: String) {
        func words(_ text: String) -> [String] {
            text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }
        }
        let old = words(record.text), new = words(edited)
        let start = zip(old, new).prefix(while: ==).count
        let tail = zip(old.dropFirst(start).reversed(), new.dropFirst(start).reversed()).prefix(while: ==).count
        let changed = start..<(old.count - tail), replacement = new[start..<(new.count - tail)]
        guard (1...3).contains(changed.count), (1...3).contains(replacement.count) else { return nil }
        let diff = WordDiff(heard: record.heard, written: record.text)
        let anchors = zip(diff.written.indices.filter { !diff.written[$0].changed }, diff.heard.indices.filter { !diff.heard[$0].changed })
        let positions = Dictionary(uniqueKeysWithValues: anchors)
        let heard = words(record.heard)
        let begin = positions[start] ?? (start == 0 ? 0 : positions[start - 1].map { $0 + 1 })
        let end = positions[changed.upperBound - 1].map { $0 + 1 } ?? (tail == 0 ? heard.count : positions[changed.upperBound])
        guard let begin, let end, begin < end else { return nil }
        let phrase = heard[begin..<end].filter { !EnglishWords.fillers.contains($0.lowercased()) || $0 == $0.uppercased() }
        guard (1...3).contains(phrase.count) else { return nil }
        let spoken = phrase.joined(separator: " "), written = replacement.joined(separator: " ")
        func possessive(_ word: String) -> Bool { word.hasSuffix("'s") || word.hasSuffix("’s") }
        let suffix = possessive(spoken) && possessive(written) ? 2 : 0
        self.spoken = String(spoken.dropLast(suffix))
        self.written = String(written.dropLast(suffix))
        guard !self.spoken.lowercased().split(separator: " ").allSatisfy({ Self.functionWords.contains(String($0)) }),
              self.spoken != self.written, self.spoken.contains(where: \.isLetter), self.written.contains(where: \.isLetter) else { return nil }
    }

    private static let functionWords = Set("""
        a an the this that these those my your his her its our their there here then than to of in for from on at by
        with as into and or but if so i me we us you he she it him them they am are is was were be been being do does
        did have has had can could would should will may must not no who what which when where why how some any all
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    var preferRemember: Bool {
        !self.spoken.lowercased().split(separator: " ").allSatisfy { EnglishWords.contains(String($0)) }
    }

    func entry(in vocabulary: [VocabularyEntry]) -> VocabularyEntry {
        var entry = vocabulary.first { $0.written == self.written } ?? vocabulary.first {
            !$0.caseSensitive && $0.written.lowercased() == self.written.lowercased()
        } ?? VocabularyEntry(written: self.written)
        entry.written = self.written
        if !entry.spoken.contains(where: { entry.caseSensitive ? $0 == self.spoken : $0.lowercased() == self.spoken.lowercased() }) {
            entry.spoken.append(self.spoken)
        }
        return entry
    }
}
