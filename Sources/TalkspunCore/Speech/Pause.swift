import Accelerate
import TalkspunModel

/// The level below which this recording is a pause and not speech. Measured against the recording itself, so a quiet
/// voice and a noisy room both work.
struct Pause: Equatable, Sendable {
    /// 20 ms.
    static let frame = 320
    /// As short as a breath between two phrases. Closed consonants inside a word are shorter.
    static let shortest = 6 * frame
    /// A key that comes up clicks. Shorter than any word.
    private static let click = 2

    let level: Float

    /// Nil when speech and room are too close to tell apart. Looks at the last 12 seconds.
    init?(in samples: [Float]) {
        let levels = Self.levels(samples.suffix(12 * 16_000)).sorted()
        guard levels.count >= 15 else { return nil }
        let room = levels[levels.count / 10], voice = levels[levels.count * 9 / 10]
        guard voice >= 0.004, voice >= 6 * room else { return nil }
        self.level = min(max(room * 2.5, 0.001), voice * 0.12)
    }

    /// True when `samples` end in a pause.
    func ends(_ samples: [Float]) -> Bool {
        samples.count >= Self.shortest && Self.levels(samples.suffix(Self.shortest)).allSatisfy { $0 <= self.level }
    }

    /// True when nobody spoke in `samples`. A click is not speech.
    func covers(_ samples: ArraySlice<Float>) -> Bool {
        Self.levels(samples).lazy.filter { $0 > self.level }.prefix(Self.click + 1).count <= Self.click
    }

    /// One level per frame, counted from the end. The first may be shorter, so no sample is left out.
    private static func levels(_ samples: ArraySlice<Float>) -> [Float] {
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return [] }
            return stride(from: buffer.count, to: 0, by: -self.frame).map { end in
                let start = max(0, end - self.frame)
                var level: Float = 0
                vDSP_rmsqv(base + start, 1, &level, vDSP_Length(end - start))
                return level
            }
        }
    }
}

/// The final text of a recording up to a pause, made while the speaker was silent. It is the answer when nothing more
/// was said before the recording ended.
struct ReadyAnswer: Sendable {
    /// When the speaker goes on, everything before the pause is decoded again. For longer recordings that is too much.
    static let longest = 20 * 16_000

    let samples: [Float]
    let pause: Pause
    let hints: String
    let choice: Repertoire
    let speech: RecognizedSpeech

    func answers(_ recording: [Float], hints: String, choice: Repertoire) -> Bool {
        self.hints == hints && self.choice == choice && recording.count >= self.samples.count
            && recording.starts(with: self.samples) && self.pause.covers(recording[self.samples.count...])
    }
}
