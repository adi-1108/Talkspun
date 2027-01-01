// Swift owners for the native TinyASR objects: a pack's weights and one decoding pass.
// Adapted from FluidVoice (GPLv3), TinyASRProvider.swift.
import CryptoKit
import Foundation
import TalkspunModel
import TinyASRBridge

enum SpeechError: LocalizedError, Equatable {
    case noPack
    case cannotLoad(pack: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .noPack: "No language pack is installed."
        case let .cannotLoad(pack, reason): "The language pack \(pack) could not be loaded (\(reason)). Remove it and install it again."
        }
    }
}

/// The recognizer of one language pack, about 40 MB in memory. Freed when the last pass that reads it is gone.
final class PackWeights: @unchecked Sendable {
    let pack: String
    let models: OpaquePointer
    /// What the pack can write, in its own names: `en`, but also `zh-Hans` and `zh-Hant`.
    private let codes: [String]

    init(pack: String, files: PackFolder) throws {
        var reason = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(files.model(pack).path, files.pauses.path, &reason, reason.count) else {
            throw SpeechError.cannotLoad(pack: pack, reason: String(cString: reason))
        }
        // Paragraphs are a bonus: without the file the text is still right.
        if PackFolder.hasBytes(files.paragraphs) {
            _ = tinyasr_set_para_file(models, files.paragraphs.path, &reason, reason.count)
        }
        // Use up to 5 performance/super cores (5 Super cores on M5 Pro scale cleanly with lock-free par + SME2).
        let threads = min(Self.performanceCores, 5)
        if threads > 1 { tinyasr_set_threads(models, threads) }
        self.pack = pack
        self.models = models
        self.codes = (0..<tinyasr_lang_count(models)).compactMap { tinyasr_lang(models, $0).map { String(cString: $0) } }
    }

    deinit { tinyasr_free(self.models) }

    /// Some languages are written in two ways that sound the same, like Chinese and Serbian. The usual one, unless the
    /// Mac is set up for the other.
    func code(for language: String) -> String { Self.code(for: language, among: self.codes, languages: Locale.preferredLanguages) }

    static func code(for language: String, among codes: [String], languages: [String]) -> String {
        let base = PackCatalog.base(of: language)
        let variants = codes.filter { PackCatalog.base(of: $0) == base }
        if let script = languages.first(where: { PackCatalog.base(of: $0) == base }).flatMap({ Locale.Language(identifier: $0).script }),
           script != Locale.Language(identifier: base).script,
           let match = variants.first(where: { $0.lowercased().hasSuffix(script.identifier.lowercased()) }) { return match }
        return codes.contains(language) ? language : variants.first ?? language
    }

    static let performanceCores: UInt32 = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else { return 1 }
        return UInt32(count)
    }()
}

/// One pass over one recording or file, from the first sample to the last. One thread at a time.
final class SpeechPass: @unchecked Sendable {
    /// TinyASR gets audio in chunks of this size, live or not. The same calls with the same samples give the same
    /// words. Other sizes move some pauses and change words.
    static let chunk = 16_000
    /// Silence before the first sample. Without it, TinyASR can miss whole phrases of someone who talks from the first
    /// moment (https://github.com/dkaraush/tinyasr/issues/107). Taken off the word times again. 0.32 s are whole frames
    /// for the pause model (512 samples) and the recognizer (640).
    private static let leadIn = 5120
    /// With 20 listed names, 80 % of them were heard right instead of 62 % (LibriSpeech, 784 decodes), and one was
    /// heard that nobody said. TinyASR's default of 1.5 finds a few more, but hears five that nobody said.
    private static let hintStrength: Float = 1

    struct Piece: Decodable {
        var text: String
        var start: Double
        var end: Double
        /// True when no space goes before it: line breaks, and languages written without spaces.
        var join: Bool?
    }

    let voice: Voice
    /// Names to listen for, with commas between them.
    let hints: String
    /// The pass reads these, so it keeps them alive.
    let weights: PackWeights
    private let file: OpaquePointer
    var pieces: [Piece] = []
    // Only for immutable, already decoded windows. Discarded with the pass if the live prefix changes.
    var drafts: [Range<Int>: [Piece]] = [:]
    var nextGap = 0
    private(set) var pushed = 0
    /// One per chunk, when the audio was still being recorded. Hashes instead of a second copy of the recording.
    private var digests: [SHA256Digest] = []

    /// `beam` 4 is the full search, 1 the fast draft.
    init(_ voice: Voice, _ weights: PackWeights, beam: UInt32, hints: String = "") throws {
        var reason = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(weights.models, weights.code(for: voice.language), beam, &reason, reason.count) else {
            throw SpeechError.cannotLoad(pack: weights.pack, reason: String(cString: reason))
        }
        self.voice = voice
        self.hints = hints
        self.weights = weights
        self.file = file
        if !hints.isEmpty { tinyasr_file_set_context(file, nil, nil, hints, Self.hintStrength) }
        tinyasr_file_push(file, [Float](repeating: 0, count: Self.leadIn), Self.leadIn)
    }

    deinit { tinyasr_file_free(self.file) }

    /// Decodes the next chunk of `samples`. False when nothing is left. Gives up early when `unwanted` says so.
    func advance(_ samples: [Float], unwanted: () -> Bool) -> Bool {
        self.advance(samples[...], unwanted: unwanted)
    }

    /// Zero-copy slice overload used by gap recovery drafts.
    func advance(_ samples: ArraySlice<Float>, unwanted: () -> Bool) -> Bool {
        let count = min(Self.chunk, samples.count - self.pushed)
        guard count > 0 else { return false }
        samples.withUnsafeBufferPointer { tinyasr_file_push(self.file, $0.baseAddress! + self.pushed, count) }
        self.pushed += count
        self.collect(unwanted: unwanted)
        return true
    }

    /// Advances `nextGap` past short (< 1 s) intervals without copying audio. True when a >= 1 s gap is ready.
    func hasLiveGapReady() -> Bool {
        let duration = Double(self.pushed) / Double(Self.chunk)
        while self.nextGap < self.pieces.count {
            let end = self.pieces[self.nextGap].start
            guard end + 0.16 <= duration else { return false }
            let start = self.nextGap > 0 ? self.pieces[self.nextGap - 1].end : 0
            if end - start >= 1 { return true }
            self.nextGap += 1
        }
        return false
    }

    /// The same for one whole chunk of a recording that is still going on.
    func advance(live chunk: [Float]) {
        chunk.withUnsafeBufferPointer { tinyasr_file_push(self.file, $0.baseAddress, $0.count) }
        self.pushed += chunk.count
        self.digests.append(chunk.withUnsafeBytes { SHA256.hash(data: $0) })
        self.collect(unwanted: { false })
    }

    func finish(unwanted: () -> Bool) {
        tinyasr_file_finish(self.file)
        self.collect(unwanted: unwanted)
    }

    /// True when this pass has decoded exactly the beginning of `samples`.
    func isPrefix(of samples: [Float]) -> Bool {
        guard self.pushed == self.digests.count * Self.chunk, self.pushed <= samples.count else { return false }
        let size = Self.chunk * MemoryLayout<Float>.stride
        return samples.withUnsafeBytes { raw in
            self.digests.enumerated().allSatisfy { index, digest in
                SHA256.hash(data: UnsafeRawBufferPointer(rebasing: raw[(index * size)..<((index + 1) * size)])) == digest
            }
        }
    }

    private let decoder = JSONDecoder()

    private func collect(unwanted: () -> Bool) {
        func time(_ seconds: Double) -> Double { max(0, ((seconds - Double(Self.leadIn) / 16_000) * 100).rounded() / 100) }
        while let json = tinyasr_file_next(self.file) {
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: json), count: strlen(json), deallocator: .none)
            if let words = try? self.decoder.decode([Piece].self, from: data) {
                for word in words {
                    self.pieces.append(Piece(text: word.text, start: time(word.start), end: time(word.end), join: word.join))
                }
            }
            if unwanted() { return }
        }
    }

    /// Words with single spaces between them. Line breaks are words of their own and stay attached to the word before.
    var result: RecognizedSpeech {
        var text = ""
        for piece in self.pieces {
            if !text.isEmpty, !text.hasSuffix("\n"), piece.join != true { text += " " }
            text += piece.text
        }
        return RecognizedSpeech(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            words: self.pieces.map { RecognizedSpeech.Word(text: $0.text, start: $0.start, end: $0.end) },
            packID: self.weights.pack,
            language: PackCatalog.base(of: self.voice.language)
        )
    }
}
