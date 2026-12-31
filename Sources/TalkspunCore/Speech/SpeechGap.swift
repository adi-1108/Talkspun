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
        let start = max(self.start, window.lowerBound), end = min(self.end, window.upperBound)
        var words = draft[...].drop { $0.start < start }.prefix { $0.end <= end }
        if let left, let first = words.first, first.start - left.end < 0.4, same(left, first) { words = words.dropFirst() }
        if let right, let last = words.last, right.start - last.end < 0.4, same(right, last) { words = words.dropLast() }
        func spoken(_ piece: Piece) -> Bool { piece.text.contains { $0.isLetter || $0.isNumber } }
        guard let first = words.firstIndex(where: spoken), let last = words.lastIndex(where: spoken), first < last else { return [] }
        return words[first...last]
    }
}

extension SpeechPass {
    /// The shortest three-word omissions in the public samples had just over one second of detected speech.
    /// Listen only in those gaps, with a little context on either side. Reuse one bounded draft for nearby gaps.
    func recover(in samples: [Float], speechDuration: (ArraySlice<Float>) -> Double,
                 unwanted: () -> Bool, yield: () -> Void) throws {
        let second = Self.chunk, duration = Double(samples.count) / Double(second)
        var draft = [Piece](), covered = 0..<0
        var result = [Piece](), copied = 0
        for index in 0...self.pieces.count {
            let gap = SpeechGap(left: index > 0 ? self.pieces[index - 1] : nil,
                                right: index < self.pieces.count ? self.pieces[index] : nil, duration: duration)
            guard gap.end - gap.start >= 1 else { continue }
            let start = Int((gap.start * Double(second)).rounded())
            let end = min(samples.count, Int((gap.end * Double(second)).rounded()))
            // Divide even an empty hour-long transcript into bounded searches.
            for lower in stride(from: start, to: end, by: 24 * second) {
                let upper = min(end, lower + 24 * second)
                yield()
                if unwanted() { throw CancellationError() }
                guard speechDuration(samples[lower..<upper]) >= 1 else { continue }
                if lower < covered.lowerBound || upper > covered.upperBound {
                    // Whole seconds preserve the engine's chunk boundaries. Use all of a short recording.
                    let lastOffset = max(0, (samples.count + second - 1) / second - 30)
                    let offset = min(max(0, lower / second - 2), lastOffset)
                    let range = offset * second..<min(samples.count, (offset + 30) * second)
                    guard let words = try self.draft(Array(samples[range]), offset: offset, unwanted: unwanted, yield: yield) else { continue }
                    draft = words
                    covered = range
                }
                let window = Double(lower) / Double(second)..<Double(upper) / Double(second)
                let words = gap.missing(in: draft, within: window)
                guard !words.isEmpty else { continue }
                result += self.pieces[copied..<index]
                result += words
                copied = index
            }
        }
        if !result.isEmpty {
            result += self.pieces[copied...]
            self.pieces = result
        }
    }

    private func draft(_ samples: [Float], offset: Int, unwanted: () -> Bool, yield: () -> Void) throws -> [Piece]? {
        guard let greedy = try? SpeechPass(self.voice, self.weights, beam: 1) else { return nil }
        while greedy.advance(samples, unwanted: unwanted) {
            yield()
            if unwanted() { throw CancellationError() }
        }
        greedy.finish(unwanted: unwanted)
        if unwanted() { throw CancellationError() }
        return greedy.pieces.map {
            Piece(text: $0.text, start: $0.start + Double(offset), end: $0.end + Double(offset), join: $0.join)
        }
    }
}
