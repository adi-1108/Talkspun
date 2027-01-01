import Foundation

// Find the boundaries before cleanup. In particular, a correction in one item must never reach back into another.
struct SpokenLists {
    private enum Kind: Equatable {
        case bullet, dash, shortBullet, next, numbered(String), line, paragraph, end
    }

    private struct Mark {
        let kind: Kind
        var range: Range<String.Index>
        let number: Int
        var isBreak: Bool { kind == .line || kind == .paragraph }
        var isItem: Bool { !isBreak && kind != .end }
    }

    private let text: String
    private let marks: [Mark]

    private static let numbers = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".components(separatedBy: " ")
    private static let ordinals = "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth".components(separatedBy: " ")
    private static let marker = NSRegularExpression.fixed(
        #"(?<![\w'’/-])(?:new\s+(?:line|paragraph)|end\s+(?:of\s+)?list|next\s+(?:bullet(?:\s+point)?|point)|"#
        + #"bullet(?:\s*points?)?|dash|"#
        + #"(?:number|point|step)\s+(?:\#(numbers.joined(separator: "|"))|[1-9]\d?)|\#(ordinals.joined(separator: "|"))|"#
        + #"(?:\#(numbers.joined(separator: "|"))|[1-9]\d?)(?=[.,]))[.,:;]?(?=\s|$)"#
    )

    private static let overlapKeywords: Set<String> = Set(
        ["new", "end", "next", "bullet", "bulletpoint", "bulletpoints", "dash", "number", "point", "step"]
        + numbers + ordinals
    )

    /// True when a saved vocabulary phrase or spelling could overlap any list or line-break marker.
    static func mayOverlapCommand(_ phrase: String) -> Bool {
        if phrase.utf8.contains(where: { $0 >= 48 && $0 <= 57 }) { return true }
        return phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { self.overlapKeywords.contains(String($0)) }
    }

    /// Single-pass UTF-8 scan for the 12 list/break triggers without repeated C-string allocations.
    private static func hasCommandTrigger(_ text: String) -> Bool {
        var str = text
        return str.withUTF8 { bytes in
            let n = bytes.count
            @inline(__always) func eq(_ at: Int, _ s: StaticString) -> Bool {
                let len = s.utf8CodeUnitCount
                guard at + len <= n else { return false }
                return s.withUTF8Buffer { needle in
                    for k in 0..<len {
                        let b = bytes[at + k]
                        let lb = (b >= 65 && b <= 90) ? b + 32 : b
                        if lb != needle[k] { return false }
                    }
                    return true
                }
            }
            for i in 0..<n {
                switch bytes[i] | 32 {
                case 98: // b -> bullet
                    if eq(i, "bullet") { return true }
                case 100: // d -> dash
                    if eq(i, "dash") { return true }
                case 110: // n -> new , next point, number
                    if eq(i, "new ") || eq(i, "number ") || eq(i, "next point") { return true }
                case 115: // s -> step
                    if eq(i, "step ") { return true }
                case 112: // p -> point
                    if eq(i, "point ") { return true }
                case 116: // t -> third
                    if eq(i, "third") { return true }
                case 111: // o -> one, / one.
                    if eq(i, "one,") || eq(i, "one.") { return true }
                default:
                    if bytes[i] == 49, i + 1 < n, bytes[i + 1] == 46 || bytes[i + 1] == 44 { return true } // 1. / 1,
                }
            }
            return false
        }
    }

    static func layout(_ text: String, rules: VocabularyRules = VocabularyRules([])) -> Self? {
        // Most notes have none of these. Avoid tokenizing them or even compiling the patterns.
        guard text.utf8.count <= 65536, Self.hasCommandTrigger(text) else { return nil }
        let matches = self.marker.ranges(in: text)
        // Refuse the entire layout on pathological input. Thousands of tiny items would also
        // mean thousands of separate calls to the cleanup model.
        guard matches.count <= 256 else { return nil }
        let protected = ProtectedText.vocabularyRanges(in: text) + rules.commandExclusions(in: text)
        let candidates = matches.compactMap { match -> Mark? in
            guard !protected.contains(where: match.overlaps), let range = Range(match, in: text) else { return nil }
            return self.read(text, at: range)
        }
        let parser = Self(text: text, marks: candidates)
        let accepted = parser.commands()
        return accepted.isEmpty ? nil : Self(text: text, marks: accepted)
    }

    private static func read(_ text: String, at range: Range<String.Index>) -> Mark? {
        let token = text[range].lowercased()
        let words = token.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard let first = words.first, let last = words.last else { return nil }
        func mark(_ kind: Kind, _ number: Int = 0) -> Mark { Mark(kind: kind, range: range, number: number) }
        if first == "new" { return mark(last == "line" ? .line : .paragraph) }
        if last == "points" && token.last?.isPunctuation == true {
            // Keep the heading in "Bullet points. Milk. Next bullet tea."
            return Mark(kind: .bullet, range: range.upperBound..<range.upperBound, number: 0)
        }
        // A reference inside an item, e.g. "rewrite the last bullet point".
        let left = text[..<range.lowerBound].reversed().drop(while: \.isBlank)
        let previous = String(left.prefix(while: \.isLetter).reversed()).lowercased()
        if self.ordinals.contains(previous) || ["a", "the", "each", "every", "last", "previous", "literal"].contains(previous) {
            return nil
        }
        switch first {
        case "end": return mark(.end)
        case "next": return mark(.next)
        case "dash": return mark(.dash)
        case "bullet", "bulletpoint", "bulletpoints": return mark(last == "bullet" ? .shortBullet : .bullet)
        default:
            if let ordinal = self.ordinals.firstIndex(of: first) {
                return token.last == "." || token.last == "," ? mark(.numbered("ordinal"), ordinal + 1) : nil
            }
            guard let value = Int(last) ?? self.numbers.firstIndex(of: last).map({ $0 + 1 }) else { return nil }
            return mark(.numbered(words.count == 1 ? "bare" : first), value)
        }
    }

    private func before(_ mark: Mark) -> String {
        String(text[..<mark.range.lowerBound].suffix(80)).trimmingEnd(\.isBlank)
    }

    private func paused(_ mark: Mark) -> Bool {
        text[mark.range].last.map { ".,:;".contains($0) } == true
    }

    private func adjacent(_ a: Mark, _ b: Mark) -> Bool {
        text[a.range.upperBound..<b.range.lowerBound].allSatisfy(\.isWhitespace)
    }

    private func commands() -> [Mark] {
        var result: [Mark] = [], index = 0
        let body = text.trimmingEnd { $0.isWhitespace || ".!?…".contains($0) }
        let plain = !body.contains { $0.isNewline || ",;:.!?".contains($0) }
        // Repeated line commands supply each other's missing pauses. A prose continuation
        // vetoes the group rather than leaving a half-formatted address or series.
        func inGroup(_ i: Int) -> Bool {
            let mark = marks[i]
            guard mark.kind == .line else { return false }
            if plain || canOpen(mark) || before(mark).last == "," { return true }
            let left = before(mark).lowercased()
            let previous = left.split(whereSeparator: \.isWhitespace).last ?? ""
            guard !Self.prosePrevious.contains(previous), !previous.hasSuffix("'s"), !previous.hasSuffix("’s") else { return false }
            if paused(mark) { return true }
            let (clause, afterBreak) = clauseBefore(i)
            guard afterBreak, !clause.isEmpty, clause.split(whereSeparator: \.isWhitespace).count <= 5 else { return false }
            let right = text[mark.range.upperBound...].drop(while: \.isBlank)
            return Self.isSignOff(clause) || right.first?.isUppercase == true
        }
        let lineIndices = marks.indices.filter(inGroup)
        let grouped = lineIndices.count > 1
        let allowGroup = !grouped || lineIndices.allSatisfy { isCommand(at: $0, repeated: true, plain: plain, listing: false) }
        func command(at i: Int, listing: Bool, between: Bool = false) -> Bool {
            if grouped && inGroup(i) { return allowGroup }
            return isCommand(at: i, repeated: false, plain: plain, listing: listing, between: between)
        }
        while index < marks.count {
            let firstIndex = index
            let first = marks[firstIndex]
            let previous = firstIndex > 0 ? marks[firstIndex - 1] : nil
            index += 1
            if !first.isItem {
                if first.isBreak && command(at: firstIndex, listing: false) {
                    result.append(first)
                }
                continue
            }
            // A mention embedded in prose cannot claim a later run. Keep weak comma
            // introductions until we know how many items follow.
            let prefix = previous.flatMap { $0.isBreak && canOpen($0) && adjacent($0, first) ? $0 : nil }
            if first.number == 0 && prefix == nil && !canOpen(first) && before(first).last != "," { continue }
            var run = [first], inside: [Int] = []
            while index < marks.count {
                let next = marks[index]
                if next.kind == .end {
                    if canOpen(next) || plain && Self.startsSentence(text[next.range.upperBound...]) { break }
                } else if next.isBreak {
                    inside.append(index)
                } else if next.kind == first.kind || first.number == 0 && (next.kind == .next && (plain || canOpen(next))
                    || first.kind == .shortBullet && next.kind == .bullet && (canOpen(next) || before(next).last == ",")) {
                    if next.number == 1 && canOpen(next) { break }
                    if !canOpen(next), before(next).last != ",", let last = run.last,
                       isReference(next, after: last, index: index) {
                        index += 1
                        continue
                    }
                    if let last = run.last, first.number == 0 && adjacent(last, next) {
                        run[run.count - 1].range = last.range.lowerBound..<next.range.upperBound
                    } else { run.append(next) }
                } else if next.number <= 1 && canOpen(next) {
                    break
                }
                // Other styles can be words in the item, e.g. "install dash cam".
                index += 1
            }
            let stop = index < marks.count ? marks[index].range.lowerBound : text.endIndex
            if first.kind == .numbered("number"), first.number == 2, run.count >= 2, result.isEmpty,
               Self.firstItem(text[..<first.range.lowerBound], boundary: before(first).last.map { ",.!?".contains($0) } == true) {
                run.insert(Mark(kind: first.kind, range: text.startIndex..<text.startIndex, number: 1), at: 0)
            }
            // A repeated or abandoned bullet is a restart, not an empty item.
            var trailing: Mark?
            if let last = run.last, run.count > 1, last.kind == .bullet, text[last.range.upperBound..<stop].allSatisfy(\.isWhitespace) {
                trailing = Mark(kind: .end, range: run.removeLast().range, number: 0)
            }
            // Include the final conjunction in the marker, never in the preceding item.
            if run.count >= 3, let last = run.last, before(last).lowercased().hasSuffix(" and") {
                let start = text[..<last.range.lowerBound].reversed().drop(while: \.isBlank).dropFirst(3).startIndex.base
                run[run.count - 1].range = start..<last.range.upperBound
            }
            let end = run.count == 1 ? inside.first.map { marks[$0].range.lowerBound } : nil
            let accepted = accepts(run, until: end ?? trailing?.range.lowerBound ?? stop, followsBreak: prefix != nil)
            if accepted {
                if let prefix, result.last?.range != prefix.range { result.append(prefix) }
                // When numbering restarts after a heading, don't attach the heading to the previous item.
                if first.number == 1, let last = result.last, last.number > 0, before(first).last == ":",
                   let period = text[last.range.upperBound..<first.range.lowerBound].lastIndex(where: { ".!?".contains($0) }) {
                    let start = text.index(after: period)
                    result.append(Mark(kind: .end, range: start..<start, number: 0))
                }
                result += run
                if let trailing { result.append(trailing) }
            }
            for i in inside {
                let mark = marks[i]
                let between = accepted && i + 1 < index && marks[i + 1].isItem && adjacent(mark, marks[i + 1])
                if command(at: i, listing: accepted, between: between) {
                    result.append(mark)
                }
            }
            if accepted, index < marks.count, marks[index].kind == .end {
                result.append(marks[index])
                index += 1
            }
        }
        return result.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // An embedded reference belongs to the item. Keep "repeat step two", "a dash of"
    // and "run the hundred yard dash." even when they use the active marker.
    private func isReference(_ mark: Mark, after last: Mark, index: Int) -> Bool {
        if mark.number > 0 {
            if mark.number <= last.number {
                return mark.number == 1 || ["repeat", "to", "from", "see", "at", "in"].contains(before(mark).split(separator: " ").last?.lowercased())
            }
            return index + 1 < marks.count && marks[index + 1].kind == mark.kind
                && marks[index + 1].number == mark.number && canOpen(marks[index + 1])
        }
        if mark.kind == .dash && text[mark.range.upperBound...].hasPrefix(" of ") { return true }
        if mark.kind == .shortBullet && before(last).last == "." && text[mark.range].first?.isLowercase == true { return true }
        return paused(mark) && !adjacent(last, mark) && (mark.kind == .dash || text[mark.range].last == ".")
    }

    private static func abbreviated(_ prefix: String) -> Bool {
        guard prefix.last == ".", let word = prefix.split(whereSeparator: \.isWhitespace).last else { return false }
        return ["mr.", "ms.", "mrs.", "dr.", "prof.", "st.", "vs.", "e.g.", "i.e.", "etc.", "no."].contains(word.lowercased())
    }

    private func canOpen(_ mark: Mark) -> Bool {
        let prefix = before(mark)
        guard let last = prefix.last else { return true }
        if Self.abbreviated(prefix) { return false }
        if last.isNewline || ".!?:".contains(last) { return true }
        if mark.isItem && (Self.heading(prefix.trimmed) || prefix.lowercased().hasSuffix(" these")) { return true }
        return ",;".contains(last) && (paused(mark) || mark.kind == .next)
    }

    private func accepts(_ run: [Mark], until end: String.Index, followsBreak: Bool) -> Bool {
        let first = run[0]
        let intro = run.count >= 3 && before(first).last == ","
        guard canOpen(first) || first.range.isEmpty || followsBreak || intro else { return false }
        let bodies = zip(run, run.dropFirst().map(\.range.lowerBound) + [end]).map { mark, stop in
            text[mark.range.upperBound..<stop].drop(while: \.isWhitespace)
        }
        guard bodies.allSatisfy({ $0.contains { $0.isLetter || $0.isNumber } }) else { return false }
        if run.count == 1 {
            guard first.kind == .bullet && !first.range.isEmpty && !text[first.range].lowercased().hasSuffix("points") else { return false }
            return paused(first) || Self.singleBullet(bodies[0], short: followsBreak || first.range.lowerBound == text.startIndex
                || before(first).last?.isNewline == true)
        }
        if first.number != 0 && !run.enumerated().allSatisfy({ $0.element.number == $0.offset + 1 }) { return false }
        return !isProse(run, bodies)
    }

    /// Repeated subjects and labels can look like instructions. Check the parallel clauses
    /// together, without requiring a particular verb to start a real list.
    private func isProse(_ run: [Mark], _ bodies: [Substring]) -> Bool {
        let kind = run[0].kind
        let starts = bodies.map { $0.prefix { $0.isLetter || $0.isNumber }.lowercased() }
        if kind == .bullet {
            if run.allSatisfy({ text[$0.range].lowercased().hasSuffix("points") }) { return true }
            // "Bullet point one is vague. Bullet point two is fine." A third one is a list of amounts.
            return run.count == 2 && run.allSatisfy { $0.kind == .bullet && !paused($0) }
                && starts.allSatisfy { Int($0) != nil || Self.numbers.contains($0) }
        }
        if kind == .next { return bodies.allSatisfy { $0.split(whereSeparator: \.isWhitespace).count == 1 } }
        if kind == .numbered("bare") || kind == .numbered("ordinal") {
            if text[run[0].range].first?.isNumber == true && text[run[0].range].last == "." { return false }
            if run.count < 3 || starts.contains("thank") && starts.contains("please") { return true }
            if kind == .numbered("bare") && bodies.contains(where: { String($0).trimmed.contains(". ") }) { return true }
            return starts.filter(Self.subjects.contains).count >= 2 && !starts.allSatisfy { $0 == "we" || $0 == "i" }
        }
        if kind == .dash || kind == .shortBullet {
            if kind == .shortBullet && (starts.allSatisfy({ $0 == "train" || $0 == "trains" })
                || run.count == 2 && bodies.contains { $0.contains(" is ") || $0.contains(" are ") }) { return true }
            if kind == .dash && starts.first == "to" { return true }
            if paused(run[0]) && !paused(run[1]) && bodies[0].contains(",") { return true }
            guard run.allSatisfy({ text[$0.range].first?.isUppercase == true && !paused($0) }) else { return false }
            // "Dash called. Dash left." versus "Dash apples and pears. Dash carrots for soup."
            let subjects = zip(starts, bodies).allSatisfy { word, body in
                let second = body.split(whereSeparator: \.isWhitespace).dropFirst().first?.lowercased()
                return Self.predicates.contains(word) || word.hasSuffix("ed")
                    || word.hasSuffix("s") && second.map { !["for", "and", "with", "of", "are"].contains($0) } == true
            }
            let compound = starts.allSatisfy { $0.hasSuffix("s") } && bodies.contains { $0.contains(" are ") }
            if run.count == 2 { return compound || subjects }
            // Preserve a sequence of short actions by the same subject ending in present tense.
            return subjects && starts.last?.hasSuffix("s") == true && bodies.dropLast().allSatisfy {
                !$0.prefix(while: { $0 != "." }).contains(" ")
            }
        }
        let status: Set = ["done", "pending", "complete", "failed", "easy", "hard", "excellent", "poor", "great", "terrible"]
        if starts.allSatisfy(status.contains), bodies.allSatisfy({ !$0.prefix(while: { $0 != "." }).contains(" ") }) { return true }
        if run.count == 2 && String(bodies[0]).trimmed.hasSuffix(", and") { return true }
        guard run.allSatisfy({ !paused($0) }) else { return false }
        if kind == .numbered("point"), starts.allSatisfy({ SmallNumbers.units.contains($0) || $0 == "mg" || $0 == "percent" }) {
            return true
        }
        // Parallel labels describe the steps themselves. A command or a question can
        // otherwise start with any verb, including "address", "be" and "can".
        let labels: Set = ["is", "are", "was", "were", "went", "took", "never", "failed", "passes", "fails", "takes", "runs",
                           "looks", "needs", "makes", "has", "seems", "feels", "sounds"]
        let descriptions: Set = ["covers", "shows", "resets", "checks", "explains", "describes"]
        return before(run[0]).last == ":" && starts.allSatisfy(descriptions.contains)
            || starts.allSatisfy(labels.contains) && !bodies.contains { $0.contains("?") }
            || starts.contains("of") || starts.contains("and") || starts.first == "in" && starts.contains("is")
            || starts.contains("foot") || starts.contains("reason") || bodies[0].contains(" here.") && bodies[1].contains(" is ")
            || bodies.allSatisfy { $0.contains(" here.") || $0.contains(" only.") }
            || starts.allSatisfy { $0 == starts.first } && bodies.allSatisfy { $0.contains(" is ") || $0.contains(", ") }
    }

    private static func startsSentence(_ text: Substring) -> Bool {
        let word = text.drop(while: \.isWhitespace).prefix(while: \.isLetter).lowercased()
        return word.isEmpty || subjects.contains(word) || ["thanks", "please", "regards"].contains(word)
    }

    private static let prosePrevious: Set<Substring> = [
        "a", "the", "another", "that", "this", "my", "our", "your", "their", "brand", "select", "literal", "says", "whole", "same",
    ]
    private static let proseNext: Set<String> = ["of", "about", "in", "for", "to", "is", "was", "means", "starts"]

    /// Text of the current line/clause before `marks[markIndex]`, and whether it directly follows an earlier break mark.
    private func clauseBefore(_ markIndex: Int) -> (line: String, afterBreak: Bool) {
        let end = marks[markIndex].range.lowerBound
        var start = text.startIndex
        var afterBreak = false
        if markIndex > 0, marks[markIndex - 1].isBreak {
            start = marks[markIndex - 1].range.upperBound
            afterBreak = true
        }
        var slice = text[start..<end]
        // Split at the last non-abbreviated sentence/line boundary inside this span.
        var cursor = slice.endIndex
        while cursor > slice.startIndex {
            let prev = slice.index(before: cursor)
            let ch = slice[prev]
            if ch.isNewline || ":!?".contains(ch) || (ch == "." && !Self.abbreviated(String(slice[...prev]))) {
                slice = slice[cursor...]
                afterBreak = false
                break
            }
            cursor = prev
        }
        let line = String(slice).trimmed.trimmingEnd { ",;.".contains($0) }.lowercased()
        return (line, afterBreak)
    }

    private func isCommand(at markIndex: Int, repeated: Bool, plain: Bool, listing: Bool, between: Bool = false) -> Bool {
        let mark = marks[markIndex]
        let left = before(mark).lowercased()
        let right = text[mark.range.upperBound...].drop(while: \.isBlank)
        let next = right.prefix(while: \.isLetter).lowercased()
        let last = left.last
        let sentence = !Self.abbreviated(left) && (last.map { $0.isNewline || ".!?—”»".contains($0) } ?? true)
        let (clause, afterBreak) = clauseBefore(markIndex)
        let greeting = Self.salutation(clause)
        let signOff = Self.isSignOff(clause)
        if ["and", "or"].contains(next)
            || next == "new" && !(mark.kind == .paragraph && (sentence || (paused(mark) && last == ",")))
            && right.prefix(8).lowercased() != "new line" { return false }
        if ["tab,", "comma,", "space,", "return,"].contains(where: left.hasSuffix) { return false }
        let previous = left.split(whereSeparator: \.isWhitespace).last ?? ""
        let prosePrev = Self.prosePrevious.contains(previous) || previous.hasSuffix("'s") || previous.hasSuffix("’s")
        if paused(mark) {
            if next == "old" || right.prefix(80).lowercased().contains(", old line") { return false }
            if next == "then" && !greeting && left.hasPrefix("after ") { return false }
            if sentence || last == ":" || last == "," || last == ";" { return true }
            if signOff && afterBreak && !Self.proseNext.contains(next) { return true }
            return repeated && !prosePrev && !Self.proseNext.contains(next)
                && !clause.isEmpty && clause.split(whereSeparator: \.isWhitespace).count <= 5
        }
        if mark.kind == .paragraph && sentence && !left.isEmpty && right.first?.isUppercase == true { return true }
        guard !prosePrev, !Self.proseNext.contains(next) else { return false }
        // Unpaused title case can be a proper noun ("New Line Cinema") unless clearly in a greeting, sign-off or break group.
        if text[mark.range].hasSuffix("Line"), right.first?.isUppercase == true {
            if next == "cinema" { return false }
            let inCorrespondence = greeting && (last == "," || afterBreak)
            let inGroupBreak = repeated && (plain || last == "," || afterBreak)
            if !inCorrespondence && !inGroupBreak && last != ":" && !(sentence && !left.isEmpty) { return false }
        }
        if right.isEmpty { return sentence || plain && listing || last == "," }
        if repeated && (plain || last == ",") { return true }
        if repeated && afterBreak && right.first?.isUppercase == true
            && !clause.isEmpty && clause.split(whereSeparator: \.isWhitespace).count <= 5 { return true }
        if signOff && afterBreak && (right.first?.isUppercase == true || right.first?.isNumber == true) { return true }
        if right.first?.isNumber == true || right.first == "$" || right.hasPrefix("http") { return sentence || last == ":" }
        if greeting && last == "," { return clause.contains(" ") || right.first?.isUppercase == true || right.contains(where: \.isWhitespace) }
        if plain && (between || greeting || clause.hasPrefix("thanks for ")) { return true }
        if plain && (listing || mark.kind == .paragraph) { return Self.startsSentence(right) }
        guard sentence || last == ":" else { return false }
        return right.first?.isUppercase == true || right.first?.isNewline == true
    }

    private static let openings: Set<String> = ["hi", "hello", "hey", "dear"]
    private static let signOffWords: Set<String> = ["best", "regards", "thanks", "sincerely", "cheers"]
    private static let openingPhrases: Set<String> = ["good morning", "good afternoon", "good evening"]
    private static let signOffPhrases: Set<String> = [
        "best regards", "warm regards", "kind regards", "thank you", "talk soon", "many thanks", "yours truly",
        "yours sincerely", "all the best", "with thanks", "thanks again",
    ]

    private static func cleanWords(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters).lowercased() }
            .filter { !$0.isEmpty }
    }

    private static func isSignOff(_ text: String) -> Bool {
        let words = Self.cleanWords(text)
        guard !words.isEmpty, words.count <= 3 else { return false }
        if words.count == 1 { return Self.signOffWords.contains(words[0]) }
        return Self.signOffPhrases.contains(words.joined(separator: " "))
    }

    private static func salutation(_ text: String) -> Bool {
        if Self.isSignOff(text) { return true }
        let words = Self.cleanWords(text)
        guard let first = words.first, words.count <= 4 else { return false }
        if Self.openings.contains(first) { return true }
        return words.count >= 2 && Self.openingPhrases.contains(words[0] + " " + words[1])
    }

    private static let predicates: Set = [
        "am", "is", "are", "was", "were", "be", "been", "being", "has", "have", "had", "can", "could", "should",
        "would", "will", "does", "did", "looks", "seems", "means", "gets", "starts", "comes", "went", "missed", "took", "never", "left", "fell", "hit",
    ]
    private static let subjects: Set = ["i", "we", "he", "she", "it", "they", "you"]

    private static func singleBullet(_ body: Substring, short: Bool) -> Bool {
        let words = body.lowercased().split(whereSeparator: \.isWhitespace).prefix(6).map { $0.trimmingCharacters(in: .punctuationCharacters) }
        guard let first = words.first, NumberWords.value(of: first) == nil else { return false }
        return self.actions.contains(first) || first == "um" || (short && words.count <= 3 && words.allSatisfy { !self.predicates.contains($0) })
    }

    private static func firstItem(_ prefix: Substring, boundary: Bool) -> Bool {
        let item = String(prefix).trimmed.trimmingEnd { ",;.!?".contains($0) }
        let words = item.split(whereSeparator: \.isWhitespace)
        guard let first = words.first, (2...8).contains(words.count), !self.heading(item),
              !item.contains(where: { $0.isNewline || ",;:.!?".contains($0) }) else { return false }
        return boundary && !self.salutation(item.lowercased()) || self.actions.contains(first.lowercased())
    }

    private static let actions: Set = [
        "ask", "book", "buy", "call", "check", "close", "dry", "edit", "email", "fold", "get", "open", "pack",
        "meet", "pick", "put", "read", "rinse", "save", "send", "take", "wash", "write",
    ]

    private static let streetWords: Set<String> = [
        "street", "st", "road", "rd", "lane", "ln", "avenue", "ave", "boulevard", "blvd", "drive", "dr", "way",
        "court", "ct", "place", "pl", "parkway", "square", "sq", "terrace", "circle", "highway", "row",
    ]

    private func isAddress() -> Bool {
        guard self.marks.count >= 2, self.marks.allSatisfy({ $0.kind == .line }) else { return false }
        if self.text.first?.isNumber == true { return true }
        var start = self.text.startIndex
        for stop in self.marks.map(\.range.lowerBound) + [self.text.endIndex] {
            let line = String(self.text[start..<stop]).trimmed
            let words = Self.cleanWords(line)
            if let first = words.first, first.first?.isNumber == true || NumberWords.value(of: first) != nil {
                if words.count >= 2 && words.dropFirst().contains(where: Self.streetWords.contains) { return true }
            }
            start = stop
            if let mark = self.marks.first(where: { $0.range.lowerBound == stop }) { start = mark.range.upperBound }
        }
        return false
    }

    func write(after preceding: String, finish: (String, String, Bool) -> String) -> String {
        var result = "", start = self.text.startIndex, item = false, listing = false
        let address = self.isAddress()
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
            if !item, !heading, original.hasSuffix(","), Self.salutation(heard.lowercased()) {
                part = part.trimmingEnd { "., ".contains($0) } + ","
            }
            result += part
        }
        for mark in self.marks {
            let beginsItem = mark.isItem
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
            || words.hasSuffix("bullet points") || words.hasSuffix(" notes") || ["tasks", "shopping", "groceries", "agenda", "steps", "plan", "reminders"].contains(words))
    }

    private static func item(_ text: String, heard: String) -> String {
        var result = Continuation.join(text, after: "\n").trimmingEnd { $0 == "," }
        let words = result.split(whereSeparator: \.isWhitespace)
        let first = words.first?.lowercased() ?? ""
        let subject = self.subjects.contains(first)
        let sentence = words.count > 8 || (subject && words.count >= 2)
            || (first == "the" && words.count >= 3 && !words.dropFirst().allSatisfy { $0.first?.isUppercase == true })
            || words.contains { ["is", "are", "was", "were", "will", "has", "have"].contains($0.lowercased()) }
        let dotted = words.last.map { $0.dropLast().contains(".") } == true // "9 a.m."
        if !sentence && (result.hasSuffix(".") && !dotted || (result.hasSuffix("?") && !heard.hasSuffix("?"))) { result.removeLast() }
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
