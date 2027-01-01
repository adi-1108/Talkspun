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

@Suite struct PauseTests {
    private func tone(_ seconds: Double, _ level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * sin(Float($0) * 0.2) }
    }

    @Test func findsThePauseAfterSpeech() throws {
        let speech = self.tone(1, 0.2) + self.tone(0.3, 0.002)
        let pause = try #require(Pause(in: speech))
        #expect(pause.ends(speech) && !pause.ends(self.tone(1, 0.2)))
        // A quiet voice in a quiet room.
        let soft = self.tone(1, 0.02) + self.tone(0.3, 0.0005)
        #expect(try #require(Pause(in: soft)).ends(soft))
    }

    @Test func makesNoGuessWhenTheRoomIsAsLoudAsTheVoice() {
        #expect(Pause(in: self.tone(2, 0.05)) == nil)
        #expect(Pause(in: [Float](repeating: 0, count: 32_000)) == nil)
        #expect(Pause(in: []) == nil)
    }

    @Test func aClickIsNotSpeechButAShortWordIs() throws {
        let speech = self.tone(1, 0.2) + self.tone(0.3, 0.002), pause = try #require(Pause(in: speech))
        #expect(pause.covers([]))
        #expect(pause.covers((self.tone(0.1, 0.002) + self.tone(0.02, 0.3) + self.tone(0.1, 0.002))[...]))
        #expect(!pause.covers((self.tone(0.1, 0.002) + self.tone(0.1, 0.05))[...]))
    }
}

let models = ProcessInfo.processInfo.environment["TALKSPUN_MODELS"].map { URL(fileURLWithPath: $0, isDirectory: true) }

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
            let heard = try await self.dictate(samples, to: speech, utterance: utterance, speed: [2, 8, 40][utterance - 1])
            #expect(heard.text == expected.text && heard.language == expected.language && heard.packID == expected.packID)
            #expect(heard.words.map(\.start) == expected.words.map(\.start))
            // Text that was ready at the last pause can end its last word a frame or two earlier.
            #expect(zip(heard.words, expected.words).allSatisfy { abs($0.end - $1.end) <= 0.081 })
        }
        #expect(speech.reusedChunks > 3)
        // Words are in order and inside the recording.
        let times = expected.words.flatMap { [$0.start, $0.end] }
        #expect(times == times.sorted() && times.last! <= Double(samples.count) / 16_000 + 0.05 && times.first! >= 0)
    }

    @Test func theTextIsReadyWhenTheKeyIsReleasedInAPause() async throws {
        let speech = TinySpeech(models: try #require(models), idleSeconds: 60)
        try await speech.prepare(packs: ["en-ru-uk"], muted: ["ru", "uk"])
        let quiet = [Float](repeating: 0, count: 8_000)
        let first = try await self.say("Please send the invoice to the office.") + quiet
        let more = try await self.say("Then call the bank.") + quiet
        for (utterance, late) in [[Float](repeating: 0, count: 3_200), more].enumerated() {
            let buffer = SampleBuffer(), before = speech.readyAnswers
            buffer.append(first)
            speech.begin(utterance: utterance, buffer: buffer)
            try await Task.sleep(for: .milliseconds(1_500))
            // What is said after the pause must never be lost.
            buffer.append(late)
            let heard = try await speech.finish(utterance: utterance, samples: buffer.all())
            #expect(heard.text == (try await speech.transcribe(first + late)).text)
            #expect(speech.readyAnswers == before + (late.count == 3_200 ? 1 : 0))
        }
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

    @Test func noiseBreathAndChordsDoNotFillGaps() async throws {
        let speech = try await self.speech()
        var seed: UInt32 = 1
        let noise: [Float] = (0..<64_000).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.05
        }
        var breath = [Float](), music = [Float]()
        for i in noise.indices {
            let t = Double(i) / 16_000
            let level = sin(.pi * t)
            breath.append(noise[i] * Float(level * level))
            let phase = 2 * Double.pi * t
            let chord = sin(phase * 220) + sin(phase * 277) + sin(phase * 330)
            music.append(Float(chord * level * 0.05))
        }
        for samples in [noise, breath, music] {
            #expect(try await speech.transcribe(samples).words.isEmpty)
        }
    }

    @Test func keepsPhrasesAcrossPauses() async throws {
        let speech = try await self.speech()
        let samples = try await self.say("Number one, call the bank. Number two, send the invoice. Number three, book a room.", voice: "Daniel")
        let result = try await speech.transcribe(samples)
        for phrase in ["call the", "send the invoice", "book a room"] {
            #expect(result.text.lowercased().components(separatedBy: phrase).count == 2, "\(result.text)")
        }
        let times = result.words.flatMap { [$0.start, $0.end] }
        #expect(times == times.sorted())
        #expect(try await self.dictate(samples, to: speech, utterance: 1) == result)
    }

    /// The search and the first draft both skip the opening of these. Only the gap by itself brings it back.
    @Test(arguments: ["Daniel", "Samantha"]) func listensAgainWhenTheDraftSkipsTheSamePhrase(voice: String) async throws {
        let speech = try await self.speech()
        let samples = try await self.say("Thanks for the update. New paragraph. To answer your question, yes, we can deliver by Friday.", voice: voice)
        let result = try await speech.transcribe(samples)
        #expect(result.text.hasPrefix("Thanks for the update"), "\(result.text)")
        #expect(result.text.lowercased().components(separatedBy: "to answer").count == 2, "\(result.text)")
        #expect(try await self.dictate(samples, to: speech, utterance: 1) == result)
    }

    @Test func aLateGapUsesRecordingTimeAndCanBeCancelled() async throws {
        let files = PackFolder(root: try #require(models))
        let voice = Voice(pack: "en-ru-uk", language: "en")
        let beam = try SpeechPass(voice, PackWeights(pack: voice.pack, files: files), beam: 4)
        let samples = try await [Float](repeating: 0, count: 32 * SpeechPass.chunk) + self.say("Please send the invoice tomorrow.")
        let detector = try #require(LanguageCheck(files: files))
        // Simulate an empty beam, including a whole window of silence at the beginning.
        var cancelled = false
        #expect(throws: CancellationError.self) {
            try beam.recover(in: samples, speechDuration: detector.speechDuration, unwanted: { cancelled }) { cancelled = true }
        }
        #expect(beam.result.words.isEmpty)
        try beam.recover(in: samples, speechDuration: detector.speechDuration, unwanted: { false }) {}
        #expect(beam.result.text.lowercased().contains("invoice"))
        #expect(try #require(beam.result.words.first).start >= 31.9)
    }

    @Test func listensForNamesInTheVocabulary() async throws {
        let speech = try await self.speech()
        let samples = try await self.say("Please ask Siobhan and Rohan about the invoice.")
        let plain = try await speech.transcribe(samples)
        speech.listen(for: ["Siobhan", "Rohan"])
        let hinted = try await speech.transcribe(samples)
        #expect(!plain.text.contains("Rohan") && hinted.text.contains("Rohan"), "\(plain.text) | \(hinted.text)")
        #expect(hinted.language == "en")
        // Work done ahead uses the same hints. Text that was ready at a pause saw less of the silence after it, which can
        // move a word by a frame or two of 40 ms.
        let live = try await self.dictate(samples, to: speech, utterance: 1)
        #expect(live.text == hinted.text && live.words.map(\.text) == hinted.words.map(\.text))
        #expect(zip(live.words, hinted.words).allSatisfy { abs($0.start - $1.start) < 0.1 })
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

struct SpeechGapTests {
    typealias Piece = SpeechPass.Piece

    @Test func onlyAddsMissingWordsBetweenTheSameNeighbours() {
        let left = Piece(text: "Start,", start: 0, end: 1)
        let right = Piece(text: "Finish.", start: 3, end: 4)
        let words = [
            Piece(text: "start", start: 1.04, end: 1.1),
            Piece(text: "one", start: 1.2, end: 1.5),
            Piece(text: "two", start: 2.1, end: 2.6),
            Piece(text: "finish", start: 2.8, end: 2.9),
        ]
        let gap = SpeechGap(left: left, right: right, duration: 4)
        #expect(gap.missing(in: words).map(\.text) == ["one", "two"])
        #expect(gap.missing(in: Array(words.prefix(2))).isEmpty)
        #expect(gap.missing(in: [left, right]).isEmpty)
    }

    @Test func joinedWordsAndParagraphsKeepTheirTiming() {
        let words = [
            Piece(text: "昨日", start: 0, end: 0.5, join: true),
            Piece(text: "\n", start: 0.5, end: 0.5, join: true),
            Piece(text: "今日", start: 1, end: 1.5, join: true),
        ]
        let gap = SpeechGap(left: nil, right: nil, duration: 2)
        #expect(gap.missing(in: words).map(\.text) == ["昨日", "\n", "今日"])
        #expect(gap.missing(in: Array(words.prefix(2))).isEmpty)
    }
}

extension SpeechGapTests {
    @Test func gapEdgesBelongToOneWindow() {
        let gap = SpeechGap(left: Piece(text: "Start", start: 0, end: 1), right: nil, duration: 40)
        let draft = [Piece(text: "\n", start: 1, end: 1), Piece(text: "start", start: 1.1, end: 1.3),
                     Piece(text: "red", start: 23, end: 23.3), Piece(text: "and", start: 23.9, end: 24.2),
                     Piece(text: "blue", start: 24.3, end: 24.5), Piece(text: "tiles", start: 25, end: 25.2)]
        let all = gap.missing(in: draft, within: 0..<24) + gap.missing(in: draft, within: 24..<40)
        #expect(all.map(\.text) == ["red", "and", "blue", "tiles"])
    }
}

extension SpeechModelTests {
    @Test func quietGapsSkipBothDetectionAndDecoding() throws {
        let files = PackFolder(root: try #require(models))
        let voice = Voice(pack: "en-ru-uk", language: "en")
        let beam = try SpeechPass(voice, PackWeights(pack: voice.pack, files: files), beam: 4)
        let quiet = [Float](repeating: 0.006, count: 2 * SpeechPass.chunk)
        let loud = [Float](repeating: 0.1, count: SpeechPass.chunk)
        var checked = 0
        func check(_ samples: [Float]) throws {
            try beam.recover(in: samples, speechDuration: { _ in checked += 1; return 0 }, unwanted: { false }) {}
        }
        try check(quiet)
        beam.pieces = [.init(text: "Here", start: 2, end: 3), .init(text: "now", start: 5, end: 6)]
        try check(quiet + loud + quiet + loud + quiet)
        #expect(checked == 0)
    }
}
