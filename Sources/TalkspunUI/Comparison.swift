// What was heard next to what was written, sentence by sentence, with every difference marked on its own side.
import SwiftUI
import TalkspunModel

struct Comparison: View {
    let record: TranscriptRecord
    let model: AppModel
    let delete: () -> Void

    @Environment(\.page) private var page

    var body: some View {
        let diff = WordDiff(heard: self.record.heard, written: self.record.text)
        VStack(alignment: .leading, spacing: 18) {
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

/// Which words the cleanup removed and which it wrote.
struct WordDiff {
    struct Word: Equatable {
        var text: String
        var changed: Bool
    }

    var heard: [Word]
    var written: [Word]

    init(heard: String, written: String) {
        let before = heard.split(whereSeparator: \.isWhitespace).map(String.init)
        let after = written.split(whereSeparator: \.isWhitespace).map(String.init)
        // Capitals and punctuation change in almost every sentence. Marking them would hide the words that matter.
        let difference = after.map(Self.key).difference(from: before.map(Self.key))
        var removed = Set<Int>(), added = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): added.insert(offset)
            }
        }
        self.heard = before.enumerated().map { Word(text: $1, changed: removed.contains($0)) }
        self.written = after.enumerated().map { Word(text: $1, changed: added.contains($0)) }
    }

    var isEmpty: Bool { !self.heard.contains(where: \.changed) && !self.written.contains(where: \.changed) }

    private static func key(_ word: String) -> String {
        let bare = word.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters)
        return bare.isEmpty ? word : bare
    }

    /// The written sentences, each with the part of the recording it came from.
    var sentences: [(heard: [Word], written: [Word])] {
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

    /// "3 words left out, 1 changed".
    var summary: String {
        var leftOut = 0, changed = 0, added = 0, h = 0, w = 0
        while h < self.heard.count || w < self.written.count {
            var removed = 0, new = 0
            while h < self.heard.count, self.heard[h].changed { removed += 1; h += 1 }
            while w < self.written.count, self.written[w].changed { new += 1; w += 1 }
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
            var run = AttributedString(words[index..<end].map(\.text).joined(separator: " "))
            if words[index].changed {
                // The comma after a new word is not part of the mark.
                let tail = run.characters.reversed().prefix { ",.;:!?".contains($0) }.count
                let body = run.characters.index(run.endIndex, offsetBy: -tail)
                var marked = AttributedString(run[run.startIndex..<body])
                mark(&marked)
                run.replaceSubrange(run.startIndex..<body, with: marked)
            }
            result += run
            if end < words.count { result += AttributedString(" ") }
            index = end
        }
        return result
    }
}
