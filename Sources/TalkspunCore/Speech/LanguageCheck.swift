// Hears which language is spoken (`tinylid`). TinyASR writes in exactly one language, and one pack covers several.
// Adapted from FluidVoice (GPLv3), TinyASRProvider.swift.
import Foundation
import TinyASRBridge

/// The pack that decodes a recording, and the language it writes.
struct Voice: Equatable {
    var pack: String
    /// As `tinylid` names it, for example `en` or `ku-Sorani`.
    var language: String
}

/// What may be spoken: the installed packs in the user's order, and the languages of theirs that the user speaks.
struct Repertoire: Equatable {
    let packs: [String]
    /// Codes such as `en`, in the order of the packs.
    let languages: [String]
    /// What is assumed until something else is heard: the first language of the first pack.
    let usual: Voice

    /// Nil without packs.
    init?(packs: [String], muted: Set<String> = []) {
        guard let first = packs.first else { return nil }
        let all = packs.flatMap(PackCatalog.languageCodes(of:)), spoken = all.filter { !muted.contains($0) }
        self.languages = spoken.isEmpty ? all : spoken
        self.packs = packs
        let language = self.languages.first ?? ""
        self.usual = Voice(pack: PackCatalog.bestPack(for: language, among: packs) ?? first, language: language)
    }

    /// False when there is nothing to choose from.
    var needsCheck: Bool { Set(self.languages).count > 1 }
}

final class LanguageCheck: @unchecked Sendable {
    private let model: OpaquePointer
    private let findsSpeech: Bool

    init?(files: PackFolder) {
        guard let data = try? Data(contentsOf: files.languageID, options: .mappedIfSafe),
              let model = data.withUnsafeBytes({ tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) })
        else { return nil }
        self.model = model
        // GCD, not a second pool of spinning threads: about 36 ms instead of 54 ms on an M5 Pro, and it shares the
        // cores well with a decode beside it.
        if PackWeights.performanceCores > 1 {
            tinylid_set_parallel_for(model, { _, count, task, context in
                guard let task else { return }
                DispatchQueue.concurrentPerform(iterations: count) { task(context, $0) }
            }, nil, 8)
        }
        let pauses = try? Data(contentsOf: files.pauses, options: .mappedIfSafe)
        self.findsSpeech = pauses?.withUnsafeBytes {
            tinylid_set_vad(model, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        } == 0
    }

    deinit { tinylid_free(self.model) }

    /// Silero keeps up to 200 ms around each stretch of speech. Don't count room noise as a missed phrase.
    func speechDuration(in samples: ArraySlice<Float>) -> Double {
        guard self.findsSpeech else { return 0 }
        var speech = [Float](repeating: 0, count: samples.count)
        return samples.withUnsafeBufferPointer {
            Double(tinylid_speech(self.model, $0.baseAddress, $0.count, &speech)) / 16_000
        }
    }

    /// Which language of the repertoire is spoken, and the pack for it.
    func voice(in samples: [Float], among choice: Repertoire) -> Voice {
        let usual = choice.usual
        var audio = Array(samples.prefix(60 * 16_000)) // Only the first 30 seconds of speech count.
        var count = audio.count
        if self.findsSpeech {
            // Only the speech, so it hears a language and not the room.
            var speech = [Float](repeating: 0, count: audio.count)
            let written = Int(tinylid_speech(self.model, audio, audio.count, &speech))
            if written >= 1600, written <= speech.count { (audio, count) = (speech, written) }
        }
        var probabilities = [Float](repeating: 0, count: Int(tinylid_num_languages(self.model)))
        guard !probabilities.isEmpty, tinylid_predict_parallel(self.model, audio, count, 16_000, 0, &probabilities) == 0 else { return usual }

        let covered = Set(choice.languages)
        var best = (language: usual.language, probability: Float(0))
        for (index, probability) in probabilities.enumerated() {
            guard let name = tinylid_language(self.model, UInt32(index)).map({ String(cString: $0) }),
                  covered.contains(PackCatalog.base(of: name)) else { continue }
            // One second of speech is often not enough to tell. When in doubt it is the usual language: that is right far
            // more often on short clips, and two seconds later the doubt is gone.
            let weight = PackCatalog.base(of: name) == usual.language ? probability * 2 : probability
            if weight > best.probability { best = (name, weight) }
        }
        let language = covered.isSuperset(of: ["hi", "ur"]) ? Self.written(best.language) : best.language
        guard let pack = PackCatalog.bestPack(for: PackCatalog.base(of: language), among: choice.packs) else { return usual }
        return Voice(pack: pack, language: language)
    }

    /// Hindi and Urdu sound alike: one Hindi clip in ten was written in Urdu script. The Mac's settings know which one
    /// its owner reads.
    static func written(_ heard: String, languages: [String] = Locale.preferredLanguages, region: String? = Locale.current.region?.identifier) -> String {
        guard heard == "hi" || heard == "ur" else { return heard }
        let isHindi = region == "IN" || languages.contains { PackCatalog.base(of: $0) == "hi" }
        let isUrdu = region == "PK" || languages.contains { PackCatalog.base(of: $0) == "ur" }
        return isHindi == isUrdu ? heard : isHindi ? "hi" : "ur"
    }
}
