// Opt in with TALKSPUN_MIX=300 heavy swift test -c release --scratch-path .build/lead --filter GapMeasurement
// Public WAVs only. Compare the beam and repair on exactly the same mix, without writing any audio.
import Foundation
import Testing
@testable import TalkspunCore

struct GapMeasurement {
    private static let limit = Int(ProcessInfo.processInfo.environment["TALKSPUN_MIX"] ?? "") ?? 0

    @Test(.enabled(if: limit > 0)) func secondVoice() async throws {
        struct Row: Decodable { let wav: String; let text: String }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "bench/data")
        let files = PackFolder(root: root.appending(path: "packs"))
        let detector = try #require(LanguageCheck(files: files))
        let voice = Voice(pack: "en-ru-uk", language: "en")
        let weights = try PackWeights(pack: voice.pack, files: files)
        func rows(_ name: String) throws -> [Row] {
            try String(contentsOf: root.appending(path: name + ".jsonl"), encoding: .utf8).split(separator: "\n")
                .prefix(Self.limit).map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        }
        let foreground = try rows("disfluency"), background = try rows("test-other")
        let levels: [Float] = [0, 0.06, 0.03, 0.015]
        var changed = [Int](repeating: 0, count: levels.count), outside = changed, foreign = changed
        func words(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
        for (main, other) in zip(foreground, background) {
            let a = try await AudioFile.samples(of: root.appending(path: main.wav))
            let b = try await AudioFile.samples(of: root.appending(path: other.wav))
            let start = 2 * SpeechPass.chunk, end = start + a.count
            var padded = [Float](repeating: 0, count: end + 3 * SpeechPass.chunk)
            padded.replaceSubrange(start..<end, with: a)
            let distinct = Set(words(other.text)).subtracting(words(main.text))
            for (i, gain) in levels.enumerated() {
                let samples = padded.indices.map { padded[$0] + b[$0 % b.count] * gain }
                let pass = try SpeechPass(voice, weights, beam: 4)
                while pass.advance(samples, unwanted: { false }) {}
                pass.finish(unwanted: { false })
                let before = pass.result.words
                try pass.recover(in: samples, speechDuration: detector.speechDuration, unwanted: { false }) {}
                let extra = pass.result.words.filter { word in !before.contains(word) && word.text.contains(where: \.isLetter) }
                guard !extra.isEmpty else { continue }
                changed[i] += 1
                // A proxy, not speaker identification. Also print every insertion for manual inspection.
                foreign[i] += extra.flatMap { words($0.text) }.filter(distinct.contains).count
                outside[i] += extra.filter { ($0.start + $0.end) / 2 < 2 || ($0.start + $0.end) / 2 > Double(end) / 16000 }.count
                print("gain", gain, main.wav, "added", extra.map(\.text), "main", main.text, "other", other.text)
            }
        }
        print("mix", foreground.count, levels, "clips changed", changed, "words outside foreground", outside,
              "words only in second reference", foreign)
    }
}

extension GapMeasurement {
    // TALKSPUN_WAIT=1 heavy swift test -c release --scratch-path .build/lead --filter addedWait
    // Time only the extra work at release, with all complete chunks already decoded.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TALKSPUN_WAIT"] != nil))
    func addedWait() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "bench/data")
        let files = PackFolder(root: root.appending(path: "packs"))
        let detector = try #require(LanguageCheck(files: files))
        let voice = Voice(pack: "en-ru-uk", language: "en")
        let weights = try PackWeights(pack: voice.pack, files: files)
        for seconds in [7, 30, 300] {
            var times: [Double] = []
            for trial in 0..<5 {
                var samples: [Float] = []
                let count = seconds * SpeechPass.chunk
                var clip = 50 * trial
                while samples.count < count {
                    let path = String(format: "wav/disfluency/test-%03d.wav", clip)
                    samples += try await AudioFile.samples(of: root.appending(path: path))
                    samples += Array(repeating: 0, count: 24000)
                    clip += 1
                }
                samples = Array(samples.prefix(count))
                let pass = try SpeechPass(voice, weights, beam: 4)
                while pass.advance(samples, unwanted: { false }) {
                    if pass.pushed >= 8 * SpeechPass.chunk, pass.nextGap < pass.pieces.count {
                        try pass.recover(in: samples, live: true, speechDuration: detector.speechDuration, unwanted: { false }) {}
                    }
                }
                pass.finish(unwanted: { false })
                let original = pass.pieces
                let start = ContinuousClock.now
                try pass.recover(in: samples, speechDuration: detector.speechDuration, unwanted: { false }) {}
                times.append((ContinuousClock.now - start) / .milliseconds(1))
                let ahead = pass.result
                pass.pieces = original
                pass.drafts = [:]
                try pass.recover(in: samples, speechDuration: detector.speechDuration, unwanted: { false }) {}
                #expect(pass.result == ahead)
            }
            print("added ms", seconds, times.sorted(), "median", times.sorted()[2])
        }
    }
}
