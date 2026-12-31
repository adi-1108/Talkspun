import Foundation

// Find the boundaries before cleanup. In particular, a correction in one item must never reach back into another.
struct SpokenLists {
    private enum Kind: Equatable {
        case bullet, mention, numbered(String), line, paragraph, end
    }

    private struct Mark {
        let kind: Kind
        var range: Range<String.Index>
        let clause: Bool
        let number: Int
        let minimum: Int
        var isBreak: Bool { kind == .line || kind == .paragraph }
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

    static func layout(_ text: String, rules: VocabularyRules = VocabularyRules([])) -> Self? {
        // Most notes have none of these. Avoid tokenizing them or even compiling the patterns.
        guard text.utf8.count <= 65536,
              text.mentions("bullet") || text.mentions("new ") || text.mentions("dash") || text.mentions("next point")
                || text.mentions("number ") || text.mentions("step ") || text.mentions("point ")
                || text.mentions("third") || text.mentions("one,") || text.mentions("one.")
                || text.mentions("1.") || text.mentions("1,") else { return nil }
        let protected = ProtectedText.vocabularyRanges(in: text) + rules.commandExclusions(in: text)
        let punctuated = text.contains { $0.isNewline || ",;:.!?".contains($0) }
        let candidates = self.marker.ranges(in: text).compactMap { match -> Mark? in
            guard !protected.contains(where: match.overlaps), let range = Range(match, in: text) else { return nil }
            return self.read(text, at: range, punctuated: punctuated)
        }
        func adjacent(_ a: Mark, _ b: Mark) -> Bool {
            text[a.range.upperBound..<b.range.lowerBound].allSatisfy(\.isWhitespace)
        }
        var accepted: [Mark] = [], pending: [Mark] = []
        var index = 0, listing = false
        while index < candidates.count {
            let mark = candidates[index]
            let prefix = pending
            pending = []
            let followsCommand = !prefix.isEmpty || (accepted.last.map { adjacent($0, mark) } ?? false)
            index += 1
            switch mark.kind {
            case .mention: continue
            case .end:
                if listing { accepted.append(mark); listing = false }
            case .line, .paragraph:
                guard listing || mark.clause || followsCommand else { continue }
                // A sequence of breaks needs a pause only on its outside edges.
                let first = index - 1
                while index < candidates.count, candidates[index].isBreak, adjacent(candidates[index - 1], candidates[index]) { index += 1 }
                let last = candidates[index - 1]
                let after = text[last.range.upperBound...].drop(while: \.isBlank)
                let paused = text[last.range].last.map { ".,:;".contains($0) } == true
                let boundary = after.first.map { $0.isUppercase || $0.isNewline || $0.isNumber || $0 == "$" } ?? true
                if listing || paused || boundary || after.hasPrefix("https://") || after.hasPrefix("http://") {
                    accepted += candidates[first..<index]
                    listing = false
                } else if index < candidates.count, adjacent(last, candidates[index]) {
                    // The next marker supplies a boundary only if its list is accepted.
                    pending = Array(candidates[first..<index])
                }
            case .bullet, .numbered:
                var run: [Mark] = []
                if index == 1, mark.kind == .numbered("number"), mark.number == 2,
                   index < candidates.count, candidates[index].kind == mark.kind, candidates[index].number == 3,
                   self.firstItem(text[..<mark.range.lowerBound], boundary: mark.clause) {
                    run.append(Mark(kind: mark.kind, range: text.startIndex..<text.startIndex, clause: true, number: 1, minimum: 3))
                } else {
                    let repeated = mark.kind == .bullet && mark.minimum == 1 && index < candidates.count
                        && candidates[index].kind == .bullet && candidates[index].minimum == 1
                        && self.singleBullet(text[mark.range.upperBound..<candidates[index].range.lowerBound])
                    guard mark.number <= 1, mark.clause || followsCommand || repeated || listing
                        || self.heading(String(text[..<mark.range.lowerBound].suffix(60)).trimmed) else { continue }
                }
                run.append(mark)
                var cursor = index, count = run.count, valid = true
                while cursor < candidates.count {
                    let next = candidates[cursor]
                    if next.kind == .end || next.kind == .mention { break }
                    if next.isBreak {
                        run.append(next)
                    } else if next.kind == mark.kind {
                        if next.number != 0 && next.number != count + 1 { valid = false; break }
                        if next.kind == .bullet && next.minimum > 1 && mark.minimum > 1 && !next.clause && !listing { break }
                        run.append(next)
                        count += 1
                    } else if next.kind == .bullet || mark.kind == .bullet && next.number == 1 && next.clause {
                        break
                    }
                    // A different numbering style inside the item is content, e.g. "open page 1."
                    cursor += 1
                }
                while run.last?.isBreak == true { run.removeLast() }
                guard valid, count >= mark.minimum || (listing && mark.kind == .bullet) else { continue }
                // Repeated capitalised nouns ("Dash called. Dash left.") are not commands.
                if mark.kind == .bullet, mark.minimum > 1,
                   run.allSatisfy({ $0.isBreak || ["Dash", "Bullet"].contains(text[$0.range]) }) { continue }
                if mark.kind == .bullet, count == 1 {
                    if cursor < candidates.count && candidates[cursor].kind == .mention { continue }
                    let end = index < candidates.count ? candidates[index].range.lowerBound : text.endIndex
                    guard self.singleBullet(text[mark.range.upperBound..<end]) else { continue }
                }
                let end = cursor < candidates.count ? candidates[cursor].range.lowerBound : text.endIndex
                if mark.kind == .bullet {
                    var merged: [Mark] = []
                    for item in run {
                        if let last = merged.last, last.kind == .bullet && item.kind == .bullet && adjacent(last, item) {
                            merged[merged.count - 1].range = last.range.lowerBound..<item.range.upperBound
                        } else { merged.append(item) }
                    }
                    run = merged
                    if let last = run.last, text[last.range.upperBound..<end].allSatisfy(\.isWhitespace) {
                        if run.count == 1 { continue }
                        run[run.count - 1] = Mark(kind: .end, range: last.range, clause: true, number: 0, minimum: 1)
                    }
                } else {
                    guard zip(run, run.dropFirst().map(\.range.lowerBound) + [end]).allSatisfy({ item, stop in
                        if item.isBreak { return true }
                        let body = text[item.range.upperBound..<stop]
                        // A bare count is weak evidence if another sentence begins before the next number.
                        if item.kind == .numbered("bare"), String(body).trimmed.contains(". ") { return false }
                        return body.contains(where: \.isLetter)
                    }) else { continue }
                }
                index = cursor
                while index > 0, candidates[index - 1].isBreak { index -= 1 }
                accepted += prefix
                accepted += run
                listing = true
            }
        }
        return accepted.isEmpty ? nil : Self(text: text, marks: accepted)
    }

    private static let predicates: Set = [
        "am", "is", "are", "was", "were", "be", "been", "being", "has", "have", "had", "can", "could", "should",
        "would", "will", "does", "did", "looks", "seems", "means", "gets", "starts", "comes", "went", "missed",
    ]
    private static let subjects: Set = ["i", "we", "he", "she", "it", "they", "you"]

    private static func singleBullet(_ body: Substring) -> Bool {
        let words = body.lowercased().split(whereSeparator: \.isWhitespace).prefix(6).map { $0.trimmingCharacters(in: .punctuationCharacters) }
        guard let first = words.first, NumberWords.value(of: first) == nil else { return false }
        return self.actions.contains(first) || first == "um" || (words.count <= 3 && words.allSatisfy { !self.predicates.contains($0) })
    }

    private static func firstItem(_ prefix: Substring, boundary: Bool) -> Bool {
        let item = String(prefix).trimmed.trimmingEnd { ",;.!?".contains($0) }
        let words = item.split(whereSeparator: \.isWhitespace)
        guard let first = words.first, words.count <= 8, !self.heading(item),
              !item.contains(where: { $0.isNewline || ",;:.!?".contains($0) }) else { return false }
        return boundary || self.actions.contains(first.lowercased())
    }

    private static func read(_ text: String, at range: Range<String.Index>, punctuated: Bool) -> Mark? {
        let left = text[..<range.lowerBound].reversed().drop(while: \.isBlank)
        let clause = left.first.map { $0.isNewline || ",;:.!?—\"”’»".contains($0) } ?? true
        let previous = String(left.prefix(while: \.isLetter).reversed()).lowercased()
        let right = text[range.upperBound...].drop(while: \.isWhitespace)
        let next = right.prefix(while: \.isLetter).lowercased()
        let token = text[range].lowercased()
        let paused = token.last.map { ".,:;".contains($0) } == true
        let words = token.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard let first = words.first, let last = words.last else { return nil }
        func mark(_ kind: Kind, _ minimum: Int = 1, number: Int = 0) -> Mark {
            Mark(kind: kind, range: range, clause: clause, number: number, minimum: minimum)
        }
        // Even in a list, a weak marker belongs to the item unless it starts a clause.
        // Without punctuation, allow a trailing command or a return to a full sentence.
        if first == "new" || first == "end", !clause {
            let chained = first == "new" && (previous == "line" || previous == "paragraph")
            guard !punctuated, chained || right.isEmpty || self.subjects.contains(next) else { return nil }
        }
        switch first {
        case "new":
            guard text[range].split(whereSeparator: \.isWhitespace).last?.first?.isUppercase != true,
                  !["a", "the", "another", "this", "that", "each", "every", "my", "our", "your", "select", "literal", "says"].contains(previous),
                  !["of", "about", "in", "for", "to", "is", "was", "means", "starts"].contains(next),
                  paused || next != "i", token.last != "," || !["and", "or", "then"].contains(next) else { return nil }
            if next == "new" {
                let following = right.dropFirst(3).drop(while: \.isBlank).prefix(while: \.isLetter).lowercased()
                guard following == "line" || following == "paragraph" else { return nil }
            }
            // A term in a comma-separated series, as in "space, tab, new line, ...".
            if left.first == ",", token.last == ",", left.dropFirst().drop(while: \.isLetter).drop(while: \.isBlank).first == "," {
                return nil
            }
            return mark(last == "line" ? .line : .paragraph)
        case "end": return mark(.end)
        case "bullet", "bulletpoint", "dash", "next":
            // "Bullet points. Milk. Next bullet tea." keeps the heading and starts the first item after it.
            if last == "points" {
                guard !["bullet", "dash", "next", "bulletpoint"].contains(next) else { return nil }
                return Mark(kind: .bullet, range: range.upperBound..<range.upperBound, clause: true, number: 0, minimum: 2)
            }
            let explicit = first == "bulletpoint" || (first == "bullet" && last == "point")
            if !clause && (self.ordinals.contains(previous) ||
                ["a", "the", "each", "every", "literal", "last", "previous", "another", "no"].contains(previous)) {
                return explicit ? mark(.mention) : nil
            }
            if !explicit && (!clause || right.isEmpty) { return nil }
            if first == "next" && left.isEmpty && !self.actions.contains(next) { return nil }
            if !explicit && first != "next" && !paused && !self.actions.contains(next) {
                let body = right.prefix { !",;:.!?".contains($0) && !$0.isNewline }
                guard !body.contains(where: \.isWhitespace) else { return nil }
            }
            if first == "dash" && ["to", "out", "over", "off", "across"].contains(next) { return nil }
            if explicit && !paused {
                let second = right.drop(while: \.isLetter).drop(while: \.isBlank).prefix(while: \.isLetter).lowercased()
                if self.predicates.contains(second) && !self.subjects.contains(next) { return mark(.mention) }
            }
            if self.predicates.contains(next) && !(explicit && next == "be") {
                guard explicit, let end = right.firstIndex(where: { ".!?".contains($0) }), right[end] == "?",
                      right[end...].dropFirst().drop(while: \.isWhitespace)
                        .range(of: "bullet point", options: [.anchored, .caseInsensitive]) != nil else { return nil }
            }
            if next == "of" { return nil }
            if !explicit && first != "next" && right.split(whereSeparator: \.isWhitespace).prefix(3).contains(where: {
                self.predicates.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters))
            }) { return nil }
            if !explicit && ["hit", "went", "train", "trains", "hole", "holes", "proof"].contains(next) { return nil }
            // "This bullet point" cannot open a list, but "do this bullet point do that" can continue one.
            return mark(.bullet, explicit && previous != "this" && previous != "that" ? 1 : 2)
        default:
            guard !self.predicates.contains(next), next != "of", !SmallNumbers.units.contains(next),
                  !["mg", "g", "mcg", "oz", "lb", "lbs", "ml", "percent", "percentage", "per", "million", "billion"].contains(next),
                  right.first != "%", NumberWords.value(of: next) == nil else { return nil }
            if right.first?.isNumber == true && !(first == "number" && token.last == ",") { return nil }
            if let index = self.ordinals.firstIndex(of: first) {
                guard !["of", "place", "thoughts", "time", "class", "grade"].contains(next),
                      index != 0 || self.actions.contains(next),
                      token.last == "." || token.last == "," else { return nil }
                return mark(.numbered("ordinal"), 3, number: index + 1)
            }
            guard let value = Int(last) ?? self.numbers.firstIndex(of: last).map({ $0 + 1 }) else { return nil }
            if words.count == 2 {
                guard !["the", "a", "at", "on", "to", "from"].contains(previous) else { return nil }
                // A label like "Step one: complete" also occurs in prose. Look for an instruction.
                if clause && value == 1 && (!paused || token.last == ":") && !self.actions.contains(next) { return nil }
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
        "meet", "pick", "put", "read", "rinse", "save", "send", "take", "wash", "write",
    ]

    func write(after preceding: String, finish: (String, String, Bool) -> String) -> String {
        var result = "", start = self.text.startIndex, item = false, listing = false
        let address = self.marks.count >= 2 && self.marks.allSatisfy { $0.kind == .line }
            && self.text.first?.isNumber == true && self.text.suffix(5).allSatisfy(\.isNumber)
        func append(until end: String.Index, heading: Bool) {
            let original = String(self.text[start..<end]).trimmed
            let heard = original.trimmingEnd { $0 == "," || $0 == ";" }
            guard !heard.isEmpty else { return }
            var part = finish(heard, start == self.text.startIndex ? preceding : "", item)
            if item || listing && heading {
                part = Self.item(part, heard: heard)
            } else if heading, Self.heading(heard) {
                part = part.trimmingEnd { ".,:?!".contains($0) } + ":"
            }
            if part.hasSuffix(":.") || part.hasSuffix("—.") { part.removeLast() }
            if address && !heard.hasSuffix(".") && part.hasSuffix(".") { part.removeLast() }
            if !item, !heading, original.hasSuffix(","), let first = heard.split(separator: " ").first?.lowercased(),
               ["hi", "hello", "hey", "dear", "best", "regards", "thanks", "sincerely", "cheers"].contains(first)
                || ["good morning", "warm regards", "kind regards", "thank you", "talk soon", "many thanks"].contains(heard.lowercased()) {
                part = part.trimmingEnd { "., ".contains($0) } + ","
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
            listing = beginsItem || (listing && mark.kind == .line)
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
        let subject = self.subjects.contains(first)
        let sentence = words.count > 8 || (subject && words.count >= 2)
            || (first == "the" && words.count >= 3 && !words.dropFirst().allSatisfy { $0.first?.isUppercase == true })
            || words.contains { ["is", "are", "was", "were", "will", "has", "have"].contains($0.lowercased()) }
        if !sentence && (result.hasSuffix(".") || (result.hasSuffix("?") && !heard.hasSuffix("?"))) { result.removeLast() }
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
