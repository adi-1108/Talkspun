import Foundation

// Find the boundaries before cleanup. In particular, a correction in one item must never reach back into another.
struct SpokenLists {
    private enum Kind: Equatable {
        case bullet, mention, numbered(String), line, paragraph, end
    }

    private struct Mark {
        let kind: Kind
        let range: Range<String.Index>
        let clause: Bool
        let number: Int
        let minimum: Int
    }

    private let text: String
    private let marks: [Mark]

    private static let numbers = "one two three four five six seven eight nine ten eleven twelve".components(separatedBy: " ")
    private static let ordinals = "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth".components(separatedBy: " ")
    private static let marker = NSRegularExpression.fixed(
        #"(?<![\w'’/-])(?:new\s+(?:line|paragraph)|end\s+(?:of\s+)?list|next\s+(?:bullet(?:\s+point)?|point)|"#
        + #"bullet\s+points(?=[.,:])|bullet(?!\s+points\b)(?:\s*point)?|dash|"#
        + #"(?:number|point|step)\s+(?:\#(numbers.joined(separator: "|"))|[1-9]\d?)|\#(ordinals.joined(separator: "|"))|"#
        + #"(?:\#(numbers.joined(separator: "|"))|[1-9]\d?)(?=[.,]))[.,:;]?(?=\s|$)"#
    )

    static func layout(_ text: String) -> Self? {
        // Most notes have none of these. Avoid tokenizing them or even compiling the patterns.
        guard text.utf8.count <= 65536,
              text.mentions("bullet") || text.mentions("new ") || text.mentions("dash") || text.mentions("next point")
                || text.mentions("number ") || text.mentions("step ") || text.mentions("point ")
                || text.mentions("third") || text.mentions("one,") || text.mentions("one.")
                || text.mentions("1.") || text.mentions("1,") else { return nil }
        let protected = ProtectedText.vocabularyRanges(in: text)
        let candidates = self.marker.ranges(in: text).compactMap { match -> Mark? in
            guard !protected.contains(where: match.overlaps), let range = Range(match, in: text) else { return nil }
            return self.read(text, at: range)
        }
        var accepted: [Mark] = []
        var index = 0, listing = false
        while index < candidates.count {
            let mark = candidates[index]
            index += 1
            switch mark.kind {
            case .mention: continue
            case .line, .paragraph, .end:
                if listing || (mark.kind != .end && mark.clause) {
                    accepted.append(mark)
                    listing = false
                }
            case .bullet, .numbered:
                // "Bullet point spacing and the bullet point style" describes the marks themselves.
                if mark.kind == .bullet, index < candidates.count, candidates[index].kind == .mention { continue }
                var run: [Mark] = []
                if index == 1, mark.kind == .numbered("number"), mark.number == 2,
                   index < candidates.count, candidates[index].kind == mark.kind, candidates[index].number == 3,
                   self.firstItem(text[..<mark.range.lowerBound], boundary: mark.clause) {
                    // The model can lose "number one" but keep the whole first item.
                    run.append(Mark(kind: mark.kind, range: text.startIndex..<text.startIndex, clause: true, number: 1, minimum: 3))
                } else {
                    let repeated = mark.kind == .bullet && mark.minimum == 1 && index < candidates.count
                        && candidates[index].kind == .bullet && candidates[index].minimum == 1
                    guard mark.number <= 1, mark.clause || repeated || self.heading(String(text[..<mark.range.lowerBound].suffix(60)).trimmed) else { continue }
                }
                run.append(mark)
                while index < candidates.count {
                    let next = candidates[index]
                    guard next.kind == mark.kind, next.number == 0 || next.number == run.count + 1 else { break }
                    run.append(next)
                    index += 1
                }
                guard run.count >= mark.minimum else { continue }
                if mark.number > 0, index < candidates.count, candidates[index].kind == mark.kind { continue }
                let end = index < candidates.count ? candidates[index].range.lowerBound : text.endIndex
                // Counting out loud ("one, two, three") leaves nothing between the markers.
                guard zip(run, run.dropFirst().map(\.range.lowerBound) + [end]).allSatisfy({ item, stop in
                    let body = text[item.range.upperBound..<stop]
                    return item.kind == .numbered("bare") ? body.contains(where: \.isLetter) : body.contains { !$0.isWhitespace }
                }) else { continue }
                accepted += run
                listing = true
            }
        }
        return accepted.isEmpty ? nil : Self(text: text, marks: accepted)
    }

    private static func firstItem(_ prefix: Substring, boundary: Bool) -> Bool {
        let item = String(prefix).trimmed.trimmingEnd { ",;.!?".contains($0) }
        let words = item.split(whereSeparator: \.isWhitespace)
        guard let first = words.first, words.count <= 8, !self.heading(item),
              !item.contains(where: { $0.isNewline || ",;:.!?".contains($0) }) else { return false }
        return boundary || self.actions.contains(first.lowercased())
    }

    private static func read(_ text: String, at range: Range<String.Index>) -> Mark? {
        let left = text[..<range.lowerBound].reversed().drop(while: \.isBlank)
        let clause = left.first.map { $0.isNewline || ",;:.!?—".contains($0) } ?? true
        let previous = String(left.prefix(while: \.isLetter).reversed()).lowercased()
        let right = text[range.upperBound...].drop(while: \.isWhitespace)
        let next = right.prefix(while: \.isLetter).lowercased()
        let token = text[range].lowercased()
        let words = token.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard let first = words.first, let last = words.last else { return nil }
        func mark(_ kind: Kind, _ minimum: Int = 1, number: Int = 0, boundary: Bool = false) -> Mark {
            Mark(kind: kind, range: range, clause: clause || boundary, number: number, minimum: minimum)
        }
        switch first {
        case "new":
            guard !["a", "the", "another", "this", "each", "every", "my", "our", "your", "select", "literal", "says"].contains(previous),
                  !["of", "about", "in", "for", "to", "is", "was", "means", "starts"].contains(next) else { return nil }
            return mark(last == "line" ? .line : .paragraph, boundary: right.isEmpty || token.last == ",")
        case "end": return mark(.end)
        case "bullet", "bulletpoint", "dash", "next":
            // "Bullet points. Milk. Next bullet tea." keeps the heading and starts the first item after it.
            if last == "points" {
                guard !["bullet", "dash", "next", "bulletpoint"].contains(next) else { return nil }
                return Mark(kind: .bullet, range: range.upperBound..<range.upperBound, clause: true, number: 0, minimum: 2)
            }
            let explicit = first == "bulletpoint" || (first == "bullet" && last == "point")
            if !clause && ["a", "the", "this", "that", "each", "every", "one", "literal"].contains(previous) {
                return explicit ? mark(.mention) : nil
            }
            if first == "dash" && ["to", "out", "over", "off", "across"].contains(next) { return nil }
            if ["is", "was"].contains(next) { return nil }
            if !explicit && ["hit", "went", "train", "trains", "hole", "holes", "proof"].contains(next) { return nil }
            return mark(.bullet, explicit ? 1 : 2)
        default:
            if let index = self.ordinals.firstIndex(of: first) {
                guard !["of", "place", "thoughts", "time", "class", "grade"].contains(next),
                      clause || token.last == "," || self.actions.contains(next) else { return nil }
                return mark(.numbered("ordinal"), 3, number: index + 1)
            }
            guard let value = Int(last) ?? self.numbers.firstIndex(of: last).map({ $0 + 1 }) else { return nil }
            if words.count == 2 {
                guard !["the", "a", "at", "on", "to", "from"].contains(previous) else { return nil }
                if first == "step" && ["foot", "feet"].contains(next) || first == "number" && next == "reason" { return nil }
                return mark(.numbered(first), 2, number: value)
            }
            guard clause || first.first?.isNumber == true || self.actions.contains(next) else { return nil }
            let written = token.last == "." && first.first?.isNumber == true
            return mark(.numbered("bare"), written ? 2 : 3, number: value)
        }
    }

    private static let actions: Set = [
        "ask", "book", "buy", "call", "check", "close", "dry", "edit", "email", "fold", "get", "open", "pack",
        "pick", "put", "read", "rinse", "save", "send", "take", "wash", "write",
    ]

    func write(after preceding: String, finish: (String, String, Bool) -> String) -> String {
        var result = "", start = self.text.startIndex, item = false
        func append(until end: String.Index, heading: Bool) {
            let heard = String(self.text[start..<end]).trimmed.trimmingEnd { $0 == "," || $0 == ";" }
            guard !heard.isEmpty else { return }
            var part = finish(heard, start == self.text.startIndex ? preceding : "", item)
            if item {
                part = Self.item(part, heard: heard)
            } else if heading, Self.heading(heard) {
                part = part.trimmingEnd { ".,:?!".contains($0) } + ":"
            }
            result += part
        }
        for mark in self.marks {
            let beginsItem = mark.kind == .bullet || mark.number > 0
            append(until: mark.range.lowerBound, heading: beginsItem)
            if beginsItem {
                let previous = result.isEmpty ? preceding : result
                if previous.last.map({ !$0.isNewline }) == true { result += "\n" }
                result += mark.number == 0 ? "- " : "\(mark.number). "
            } else if mark.kind != .end || self.text[mark.range.upperBound...].contains(where: { !$0.isWhitespace }) {
                result += mark.kind == .paragraph ? "\n\n" : "\n"
            }
            item = beginsItem
            start = mark.range.upperBound
        }
        append(until: self.text.endIndex, heading: false)
        return result
    }

    private static func heading(_ text: String) -> Bool {
        if text.last == ":" { return true }
        let words = text.lowercased().trimmingEnd { $0 == "." || $0 == "," }
        return words.split(separator: " ").count <= 6 && (words.hasPrefix("things to ") || words.hasSuffix(" list")
            || words.hasSuffix("bullet points") || ["tasks", "shopping", "groceries", "agenda", "steps", "plan", "reminders"].contains(words))
    }

    private static func item(_ text: String, heard: String) -> String {
        var result = Continuation.join(text, after: "\n").trimmingEnd { $0 == "," }
        let words = result.split(whereSeparator: \.isWhitespace)
        let first = words.first?.lowercased() ?? ""
        let subject = ["i", "we", "he", "she", "it", "they", "you"].contains(first)
        let sentence = words.count > 8 || (subject && words.count >= 2) || (first == "the" && words.count >= 3)
            || words.contains { ["is", "are", "was", "were", "will", "has", "have"].contains($0.lowercased()) }
        if !sentence && result.hasSuffix(".") { result.removeLast() }
        // Short reminders often end in a spoken time. Keep the word when the model wrote just the hour.
        if let last = heard.split(whereSeparator: \.isWhitespace).last,
           let hour = self.numbers.firstIndex(of: last.lowercased().trimmingEnd { $0 == "." }),
           result.hasSuffix(" at \(hour + 1)") {
            result = result.dropLast(String(hour + 1).count) + self.numbers[hour]
        }
        return result
    }

    static func withoutRestart(_ text: String) -> String {
        let words = text.split(separator: " ", maxSplits: 2)
        guard words.count == 3, words[0].lowercased() == words[1].lowercased(),
              self.actions.contains(words[0].lowercased()) else { return text }
        return String(text[words[1].startIndex...])
    }
}
