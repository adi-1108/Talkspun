import Accelerate

// A beam can skip a phrase between pauses, even when it got the neighbouring words right.
struct SpeechGap {
    typealias Piece = SpeechPass.Piece
    let left: Piece?
    let right: Piece?
    let duration: Double

    var start: Double { self.left?.end ?? 0 }
    var end: Double { self.right?.start ?? self.duration }

    /// Times can shift by a few frames. Don't repeat a neighbour or count a paragraph break as a word.
    func missing(in draft: [Piece], within window: Range<Double> = 0..<Double.infinity) -> ArraySlice<Piece> {
        func same(_ a: Piece, _ b: Piece) -> Bool {
            func key(_ word: Piece) -> String { word.text.filter { $0.isLetter || $0.isNumber }.lowercased() }
            return key(a) == key(b)
        }
        func spoken(_ piece: Piece) -> Bool { piece.text.contains { $0.isLetter || $0.isNumber } }
        // A word that straddles two draft windows belongs to the one in which it starts.
        let words = draft[...].drop { $0.start < self.start }.prefix { $0.end <= self.end }
        guard var first = words.firstIndex(where: spoken), var last = words.lastIndex(where: spoken) else { return [] }
        if let left, words[first].start - left.end < 0.4, same(left, words[first]) { first += 1 }
        if let right, right.start - words[last].end < 0.4, same(right, words[last]) { last -= 1 }
        while first < last && !spoken(words[first]) { first += 1 }
        while first < last && !spoken(words[last]) { last -= 1 }
        guard first < last else { return [] }
        // Require a phrase in the full draft before assigning its words to windows.
        return words[first...last].drop { $0.start < window.lowerBound }.prefix { $0.start < window.upperBound }
    }
}

extension SpeechPass {
    /// Appends 40 ms RMS frame levels into `out` without intermediate allocations per word.
    private static func appendLevels(of audio: ArraySlice<Float>, to out: inout [Float]) {
        guard audio.count >= 640 else { return }
        audio.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            let count = buffer.count
            var index = 0
            while index <= count - 640 {
                var rms: Float = 0
                vDSP_rmsqv(base + index, 1, &rms, 640)
                out.append(rms)
                index += 640
            }
        }
    }

    /// True once `needed` 40 ms frames reach `threshold`. Stops early with zero heap allocations.
    private static func hasLoudFrames(in audio: ArraySlice<Float>, threshold: Float, needed: Int) -> Bool {
        guard audio.count >= 640 else { return false }
        return audio.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return false }
            let count = buffer.count
            var found = 0, index = 0
            while index <= count - 640 {
                var rms: Float = 0
                vDSP_rmsqv(base + index, 1, &rms, 640)
                if rms >= threshold {
                    found += 1
                    if found == needed { return true }
                }
                index += 640
            }
            return false
        }
    }

    /// Seconds of detected speech that are worth a second look when the draft heard nothing. On 1,500 public clips, 1.5
    /// brought back more right words than 2 and added none to clean reading.
    private static let certain = 1.5

    private func reference(in samples: [Float]) -> Float? {
        var levels = [Float]()
        levels.reserveCapacity(min(4096, self.pieces.count * 8))
        for word in self.pieces where word.text.contains(where: { $0.isLetter || $0.isNumber }) {
            let start = Int(word.start * 16000), end = min(samples.count, Int(word.end * 16000))
            if start < end { Self.appendLevels(of: samples[start..<end], to: &levels) }
        }
        guard !levels.isEmpty else { return nil }
        levels.sort()
        return levels[levels.count * 4 / 5]
    }

    /// The shortest three-word omissions in the public samples had just over one second of detected speech.
    /// Listen only in those gaps, with a little context on either side. Never commit a guess until the whole recording sets the reference level.
    func recover(in samples: [Float], live: Bool = false, again: Bool = true, speechDuration: (ArraySlice<Float>) -> Double,
                 unwanted: () -> Bool, yield: () -> Void) throws {
        let second = Self.chunk, duration = Double(live ? self.pushed : samples.count) / Double(second)
        lazy var reference = self.reference(in: samples)
        var result = [Piece](), copied = 0
        let stop = live ? self.pieces.count : self.pieces.count + 1
        for index in (live ? self.nextGap : 0)..<stop {
            let gap = SpeechGap(left: index > 0 ? self.pieces[index - 1] : nil,
                                right: index < self.pieces.count ? self.pieces[index] : nil, duration: duration)
            // Fixed context makes the draft independent of when the key is released.
            if live {
                guard gap.end + 0.16 <= duration else { return }
                self.nextGap = index + 1
            }
            guard gap.end - gap.start >= 1 else { continue }
            let start = Int((gap.start * Double(second)).rounded())
            let end = min(samples.count, Int((gap.end * Double(second)).rounded()))
            var emptyLargeWindows = 0
            // Divide even an empty hour-long transcript into bounded searches.
            for lower in stride(from: start, to: end, by: 24 * second) {
                let upper = min(end, lower + 24 * second)
                yield()
                if unwanted() { throw CancellationError() }
                let edge = gap.left == nil || gap.right == nil
                // Err on the side of checking more while the reference is still changing.
                let threshold = live ? 0.012 : reference.map { max(0.012, $0 * (edge ? 0.85 : 0.45)) } ?? 0.035
                let audio = samples[lower..<upper]
                guard Self.hasLoudFrames(in: audio.dropFirst(1280).dropLast(1280), threshold: threshold, needed: 6) else { continue }

                // With less than two seconds of context on either side, the draft guesses more words that nobody said.
                let offset = max(0, lower - 2 * second)
                let until = max(offset + 8 * second, upper + 2 * second)
                if live && until > self.pushed { continue }
                let key = lower..<upper
                if self.drafts[key] == nil {
                    let speech = speechDuration(audio)
                    if speech < 1 {
                        self.drafts[key] = []
                        continue
                    }
                    let window = Double(lower) / Double(second)..<Double(upper) / Double(second)
                    func listen(_ range: Range<Int>, alone: Bool) throws -> ArraySlice<Piece>? {
                        guard var draft = try self.draft(samples[range], offset: Double(range.lowerBound) / Double(second),
                                                         unwanted: unwanted, yield: yield) else { return nil }
                        // "new paragraph 2..." is how a word sounds that was cut in half.
                        if alone, draft.last?.text.hasSuffix("...") == true { draft.removeLast() }
                        return gap.missing(in: draft, within: window)
                    }
                    guard var found = try listen(offset..<min(samples.count, until), alone: false) else { continue }
                    // The draft can skip the same phrase again when it hears the same neighbours. Then listen to the gap
                    // by itself. Where it is cut changes how much comes back, so keep the fullest of three.
                    let isLarge = upper - lower >= 12 * second
                    if found.isEmpty, speech >= Self.certain {
                        for margin in [2400, 0, 4800] {
                            let words = try listen(max(0, lower - margin)..<min(samples.count, upper + margin), alone: true) ?? []
                            if words.count > found.count { found = words }
                            // On a 12-24 s window of unreadable speech (wrong language / crosstalk), skip the extra shifts if the first also heard nothing.
                            if isLarge && found.isEmpty { break }
                        }
                    }
                    self.drafts[key] = Array(found)
                    if isLarge && found.isEmpty {
                        emptyLargeWindows += 1
                        if emptyLargeWindows >= 2 { break }
                    } else {
                        emptyLargeWindows = 0
                    }
                }
                guard !live, let words = self.drafts[key], !words.isEmpty else { continue }
                // A loud omitted phrase may share its gap with a quiet second voice. Check the proposed
                // words themselves too, allowing 160 ms either side for uncertain word times.
                let wordThreshold = max(0.018, threshold * 0.4)
                guard words.allSatisfy({ word in
                    if !word.text.contains(where: { $0.isLetter || $0.isNumber }) { return true }
                    let from = max(lower, Int(word.start * 16000) - 2560)
                    let to = min(samples.count, Int(word.end * 16000) + 2560)
                    return from < to && Self.hasLoudFrames(in: samples[from..<to], threshold: wordThreshold, needed: 1)
                }) else { continue }
                result += self.pieces[copied..<index]
                result += words
                copied = index
            }
        }
        if !result.isEmpty {
            result += self.pieces[copied...]
            self.pieces = result
            // A phrase that came back can leave a smaller gap beside it.
            if again {
                try self.recover(in: samples, again: false, speechDuration: speechDuration, unwanted: unwanted, yield: yield)
            }
        }
    }

    private func draft(_ samples: ArraySlice<Float>, offset: Double, unwanted: () -> Bool, yield: () -> Void) throws -> [Piece]? {
        guard let greedy = try? SpeechPass(self.voice, self.weights, beam: 1) else { return nil }
        while greedy.advance(samples, unwanted: unwanted) {
            yield()
            if unwanted() { throw CancellationError() }
        }
        greedy.finish(unwanted: unwanted)
        if unwanted() { throw CancellationError() }
        return greedy.pieces.map {
            Piece(text: $0.text, start: $0.start + offset, end: $0.end + offset, join: $0.join)
        }
    }
}
