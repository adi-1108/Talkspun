// The recognizer. The tests at the end need real language packs and only run with
//   TALKSPUN_MODELS=<folder with the packs> swift test --filter Speech
import Foundation
import TalkspunModel
import Testing
@testable import TalkspunCore

@Suite struct SpeechLanguageTests {
    @Test func writesHindiOrUrduAsTheMacIsSetUp() {
        #expect(LanguageCheck.written("ur", languages: ["en-IN"], region: "IN") == "hi")
        #expect(LanguageCheck.written("hi", languages: ["en-PK"], region: "PK") == "ur")
        #expect(LanguageCheck.written("ur", languages: ["en-US", "hi-IN"], region: "US") == "hi")
        #expect(LanguageCheck.written("hi", languages: ["en-GB", "ur-GB"], region: "GB") == "ur")
        // Nothing or both to go by: what was heard.
        #expect(LanguageCheck.written("ur", languages: ["en-US"], region: "US") == "ur")
        #expect(LanguageCheck.written("hi", languages: ["hi", "ur"], region: nil) == "hi")
        #expect(LanguageCheck.written("en", languages: ["ur"], region: "PK") == "en")
    }

    @Test func picksTheScriptTheMacIsSetUpFor() {
        let chinese = ["zh-Hans", "zh-Hant"], serbian = ["bg", "sr", "sr_latn"], uzbek = ["en", "uz-Latn", "uz-Cyrl"]
        #expect(PackWeights.code(for: "zh", among: chinese, languages: ["en-US"]) == "zh-Hans")
        #expect(PackWeights.code(for: "zh", among: chinese, languages: ["en-US", "zh-TW"]) == "zh-Hant")
        #expect(PackWeights.code(for: "zh", among: chinese, languages: ["zh-Hans-CN", "zh-Hant-TW"]) == "zh-Hans")
        #expect(PackWeights.code(for: "sr", among: serbian, languages: ["sr-RS"]) == "sr")
        #expect(PackWeights.code(for: "sr", among: serbian, languages: ["sr-Latn-RS"]) == "sr_latn")
        #expect(PackWeights.code(for: "uz", among: uzbek, languages: []) == "uz-Latn")
        #expect(PackWeights.code(for: "uz", among: uzbek, languages: ["uz-Cyrl"]) == "uz-Cyrl")
        // "hi" writes English words in Latin letters, "hi-Deva" writes everything in Devanagari.
        #expect(PackWeights.code(for: "hi", among: ["hi", "hi-Deva", "ur"], languages: ["hi-IN"]) == "hi")
        #expect(PackWeights.code(for: "ku-Sorani", among: ["ku-Kurmanji", "ku-Sorani"], languages: []) == "ku-Sorani")
    }

    @Test func listensOnlyForLanguagesTheUserSpeaks() throws {
        #expect(Repertoire(packs: []) == nil)
        let all = try #require(Repertoire(packs: ["en-ru-uk"]))
        #expect(all.usual == Voice(pack: "en-ru-uk", language: "en") && all.needsCheck)
        let english = try #require(Repertoire(packs: ["en-ru-uk"], muted: ["ru", "uk"]))
        #expect(english.languages == ["en"] && !english.needsCheck)
        let russian = try #require(Repertoire(packs: ["en-ru-uk", "fr-de"], muted: ["en", "fr"]))
        #expect(russian.usual.language == "ru" && russian.languages == ["ru", "uk", "de"])
        // Two packs know English: nothing to choose, and the more focused one writes it.
        let twice = try #require(Repertoire(packs: ["en-es-it-pt", "en-ru-uk"], muted: ["es", "it", "pt", "ru", "uk"]))
        #expect(!twice.needsCheck && twice.usual.pack == "en-ru-uk")
        // Everything muted cannot be meant.
        #expect(Repertoire(packs: ["fr-de"], muted: ["fr", "de"])?.languages == ["fr", "de"])
    }

    @Test func guessesSpokenLanguagesFromTheMac() {
        let pack = LanguagePack(id: "en-ru-uk", languages: ["English", "Russian", "Ukrainian"], downloadBytes: 1)
        #expect(pack.unspoken(on: ["en-IN", "hi-IN"]) == ["ru", "uk"])
        #expect(pack.unspoken(on: ["uk", "ru-UA"]) == ["en"])
        #expect(pack.unspoken(on: ["ja-JP"]).isEmpty)
    }

    @Test func saysWhenAPackIsMissingOrBroken() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "talkspun-speech-\(UUID().uuidString)", directoryHint: .isDirectory)
        let speech = TinySpeech(models: folder)
        await #expect(throws: SpeechError.noPack) { try await speech.prepare(packs: ["en-ru-uk"]) }
        await #expect(throws: SpeechError.noPack) { try await speech.transcribe([Float](repeating: 0, count: 16_000)) }
        try FileManager.default.createDirectory(at: folder.appending(path: "zh"), withIntermediateDirectories: true)
        for file in ["zh/model.tzf", "silero_vad.onnx"] { try Data("nonsense".utf8).write(to: folder.appending(path: file)) }
        do {
            try await speech.prepare(packs: ["zh"])
            Issue.record("A broken pack was accepted.")
        } catch let SpeechError.cannotLoad(pack, _) {
            #expect(pack == "zh")
        }
    }
}

private let models = ProcessInfo.processInfo.environment["TALKSPUN_MODELS"].map { URL(fileURLWithPath: $0, isDirectory: true) }

@Suite(.serialized, .enabled(if: models != nil)) struct SpeechModelTests {
    private static let folder = FileManager.default.temporaryDirectory.appending(path: "talkspun-say-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// Spoken by macOS into a file. Nothing is heard.
    private func say(_ text: String, voice: String = "Samantha") async throws -> [Float] {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let file = Self.folder.appending(path: "\(UUID().uuidString).wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", file.path, "--data-format=LEI16@16000", text]
        try process.run()
        process.waitUntilExit()
        return try await AudioFile.samples(of: file)
    }

    private func speech(_ packs: [String] = ["en-ru-uk"], idleSeconds: Double = 60) async throws -> TinySpeech {
        let speech = TinySpeech(models: try #require(models), idleSeconds: idleSeconds)
        try await speech.prepare(packs: packs)
        return speech
    }

    /// Fills a buffer in uneven blocks, `speed` times as fast as real speech, with previews in between.
    private func dictate(_ samples: [Float], to speech: TinySpeech, utterance: Int, speed: Double = 8) async throws -> RecognizedSpeech {
        let buffer = SampleBuffer()
        speech.warmUp()
        speech.begin(utterance: utterance, buffer: buffer)
        let start = Date.now
        var position = 0, block = 173
        while position < samples.count {
            block = (block * 31) % 700 + 40
            let end = min(samples.count, position + block)
            let due = start + Double(end) / 16_000 / speed
            if due > .now { try await Task.sleep(for: .seconds(due.timeIntervalSinceNow)) }
            buffer.append(Array(samples[position..<end]))
            if position / 8000 != end / 8000 { _ = await speech.preview(buffer.all()) }
            position = end
        }
        return try await speech.finish(utterance: utterance, samples: buffer.all())
    }

    private let long = """
    Good morning everyone. Today we look at the plan for the next release. First the download page needs a new picture. \
    Then we fix the two bugs that Maria reported on Monday. After that we have time to write the announcement.
    """

    @Test func workAheadGivesTheSameWordsAsOnePass() async throws {
        let speech = try await self.speech()
        let pause = [Float](repeating: 0, count: 20_000)
        let samples = try await self.say(self.long) + pause + self.say("And one more thing after a pause.")
        let expected = try await speech.transcribe(samples)
        #expect(expected.text.contains("Maria") && expected.text.contains("after a pause"), "\(expected.text)")
        #expect(expected.packID == "en-ru-uk")
        for utterance in 1...3 {
            #expect(try await self.dictate(samples, to: speech, utterance: utterance, speed: [2, 8, 40][utterance - 1]) == expected)
        }
        #expect(speech.reusedChunks > 3)
        // Words are in order and inside the recording.
        let times = expected.words.flatMap { [$0.start, $0.end] }
        #expect(times == times.sorted() && times.last! <= Double(samples.count) / 16_000 + 0.05 && times.first! >= 0)
    }

    @Test func neverUsesWorkThatWasDoneForOtherAudio() async throws {
        let speech = try await self.speech()
        let samples = try await self.say(self.long)
        let buffer = SampleBuffer()
        speech.begin(utterance: 1, buffer: buffer)
        buffer.append(samples)
        try await Task.sleep(for: .seconds(1))
        // One sample is different, in the middle of what was decoded already.
        var changed = samples
        changed[50_000] += 0.01
        let result = try await speech.finish(utterance: 1, samples: changed)
        #expect(speech.reusedChunks == 0)
        #expect(result == (try await speech.transcribe(changed)))
    }

    @Test func hearsShortWordsAndStaysQuietInSilence() async throws {
        let speech = try await self.speech()
        #expect(try await speech.transcribe(self.say("Yes.")).text == "Yes.")
        #expect(try await speech.finish(utterance: 1, samples: []).text == "")
        #expect(try await speech.finish(utterance: 2, samples: [Float](repeating: 0, count: 300)).text == "")
        #expect(try await speech.transcribe([Float](repeating: 0, count: 160_000)).text == "")
        #expect(await speech.preview([Float](repeating: 0, count: 100)) == nil)
    }

    @Test func listensForNamesInTheVocabulary() async throws {
        let speech = try await self.speech()
        let samples = try await self.say("Please ask Siobhan and Rohan about the invoice.")
        let plain = try await speech.transcribe(samples)
        speech.listen(for: ["Siobhan", "Rohan"])
        let hinted = try await speech.transcribe(samples)
        #expect(!plain.text.contains("Rohan") && hinted.text.contains("Rohan"), "\(plain.text) | \(hinted.text)")
        #expect(hinted.language == "en")
        // Work done ahead uses the same hints.
        #expect(try await self.dictate(samples, to: speech, utterance: 1) == hinted)
        speech.listen(for: [])
        #expect(try await speech.transcribe(samples) == plain)
    }

    @Test func neverWritesAMutedLanguage() async throws {
        let speech = TinySpeech(models: try #require(models), idleSeconds: 60)
        let samples = try await self.say("Добрый день, завтра мы поедем на дачу.", voice: "Milena")
        // This clip is taken for Ukrainian as long as that is a choice.
        for (muted, language) in [(["en"], "uk"), (["uk"], "ru"), (["ru", "uk"], "en")] as [(Set<String>, String)] {
            try await speech.prepare(packs: ["en-ru-uk"], muted: muted)
            #expect(try await speech.transcribe(samples).language == language)
        }
    }

    @Test func forgetsACancelledRecording() async throws {
        let speech = try await self.speech()
        let samples = try await self.say("This one is thrown away.")
        let buffer = SampleBuffer()
        speech.begin(utterance: 1, buffer: buffer)
        buffer.append(samples)
        speech.cancel(utterance: 1)
        let next = try await self.say("Please send the report tomorrow.")
        #expect(try await self.dictate(next, to: speech, utterance: 2).text == "Please send the report tomorrow.")
        #expect(await speech.preview(samples) != nil)
    }

    @Test func freesTheWeightsWhenIdleAndLoadsThemAgain() async throws {
        let speech = try await self.speech(idleSeconds: 0.3)
        let samples = try await self.say("Hello there.")
        let first = try await speech.transcribe(samples)
        #expect(speech.isLoaded)
        try await Task.sleep(for: .seconds(1))
        #expect(!speech.isLoaded)
        #expect(try await speech.transcribe(samples) == first)
    }

    @Test func letsDictationInterruptALongFile() async throws {
        let speech = try await self.speech()
        let sentence = try await self.say(self.long)
        let file = Array(repeatElement(sentence, count: 20).joined())
        let note = try await self.say("Quick note.")
        let progress = SampleBuffer() // Only as a safe place for numbers.
        let task = Task { try await speech.transcribe(file) { progress.append([Float($0)]) } }
        while progress.count < 5 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await self.dictate(note, to: speech, utterance: 1, speed: 1).text == "Quick note.")
        #expect((progress.all().last ?? 1) < 0.9, "The dictation had to wait for the whole file.")
        #expect(try await task.value.text.components(separatedBy: "Maria").count == 21)
        #expect(progress.all().last == 1 && progress.all() == progress.all().sorted())
    }

    /// Waiting files must not take the threads that the dictation needs, or both wait forever.
    @Test func manyFilesAtOnceLeaveRoomForADictation() async throws {
        let speech = try await self.speech()
        let note = try await self.say("Quick note.")
        let files = (0..<(2 * ProcessInfo.processInfo.activeProcessorCount)).map { _ in Task { try await speech.transcribe(note).text } }
        for utterance in 1...3 { #expect(try await self.dictate(note, to: speech, utterance: utterance, speed: 1).text == "Quick note.") }
        for file in files { #expect(try await file.value == "Quick note.") }
    }

    @Test(.enabled(if: models.map { PackFolder(root: $0).hasPack("hi-mr-ur") } ?? false))
    func choosesThePackByWhatIsSpoken() async throws {
        let speech = try await self.speech(["en-ru-uk", "hi-mr-ur"])
        let english = try await self.say(self.long), hindi = try await self.say("नमस्ते, कल सुबह दस बजे हमारी बैठक है। कृपया समय पर आइए।", voice: "Lekha")
        for (utterance, (samples, pack)) in [(english, "en-ru-uk"), (hindi, "hi-mr-ur"), (english, "en-ru-uk")].enumerated() {
            let expected = try await speech.transcribe(samples)
            #expect(expected.packID == pack)
            #expect(try await self.dictate(samples, to: speech, utterance: utterance) == expected)
        }
    }
}
