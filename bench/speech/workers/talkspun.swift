// Dictates clips with the app's speech and text code and times the wait after the last sample.
//   talkspun live    the clip arrives at real speed, as from a microphone, and Talkspun works ahead as in the app
//   talkspun whole   the clip arrives in one piece when the recording ends, as the other systems get it
// One WAV path per line in, "ms <tab> peak MB <tab> text as heard" out. The time includes cleanup, not the pasting.
// MODELS is the folder with the installed packs, PACKS a comma list (default en-ru-uk). ACCURATE=1 lets Apple write English.
import AVFoundation
import Darwin
import TalkspunCore
import TalkspunModel

@main enum Worker {
    static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let environment = ProcessInfo.processInfo.environment
        guard let models = environment["MODELS"], let mode = CommandLine.arguments.dropFirst().first, ["live", "whole"].contains(mode) else {
            FileHandle.standardError.write(Data("usage: MODELS=<folder> talkspun live|whole\n".utf8))
            exit(1)
        }
        let speech = AccurateSpeech(TinySpeech(models: URL(fileURLWithPath: models))), finisher = TextFinisher()
        try await speech.prepare(packs: (environment["PACKS"] ?? "en-ru-uk").split(separator: ",").map(String.init), muted: [])
        speech.isAccurate = environment["ACCURATE"] == "1" // Needs Apple's English model on this Mac.
        finisher.warmUp()
        var utterance = 0
        while let path = readLine() {
            let samples = try await AudioFile.samples(of: URL(fileURLWithPath: path))
            utterance += 1
            speech.warmUp() // The app does this on the key press.
            let stopped: ContinuousClock.Instant, heard: RecognizedSpeech
            if mode == "live" {
                let buffer = SampleBuffer()
                speech.begin(utterance: utterance, buffer: buffer)
                let drafts = self.drafts(from: buffer, with: speech)
                try await self.play(samples, into: buffer)
                stopped = .now
                drafts.cancel()
                heard = try await speech.finish(utterance: utterance, samples: buffer.all())
            } else {
                try await Task.sleep(for: .milliseconds(400)) // Lets `warmUp` finish, as it does while someone talks.
                stopped = .now
                heard = try await speech.finish(utterance: utterance, samples: samples)
            }
            _ = finisher.finish(heard.text, language: heard.language, destination: Destination(), vocabulary: [], preferences: Preferences())
            let wait = (ContinuousClock.now - stopped) / .milliseconds(1)
            print(String(format: "%.2f\t%.1f\t", wait, self.peakMB()) + heard.text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        }
    }

    /// 20 ms at a time, at the speed of speech.
    static func play(_ samples: [Float], into buffer: SampleBuffer) async throws {
        let start = ContinuousClock.now
        for at in stride(from: 0, to: samples.count, by: 320) {
            let end = min(at + 320, samples.count)
            try await Task.sleep(until: start + .seconds(Double(end) / 16_000), tolerance: .zero)
            buffer.append(Array(samples[at..<end]))
        }
    }

    /// The live text of the app. It shares the engine, so it belongs in the measurement. Same schedule as Dictation.swift.
    static func drafts(from buffer: SampleBuffer, with speech: any SpeechRecognizing) -> Task<Void, Never> {
        Task {
            var seen = 0
            while !Task.isCancelled {
                let count = buffer.count, began = ContinuousClock.now
                if count - seen >= 4_800 {
                    seen = count
                    let length = min(count, 12 * 16_000)
                    _ = await speech.preview(buffer.range(from: count - length, count: length))
                }
                guard (try? await Task.sleep(for: max(.milliseconds(300), (ContinuousClock.now - began) * 3))) != nil else { return }
            }
        }
    }

    static func peakMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let size = Int(count)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: size) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Double(info.ledger_phys_footprint_peak) / 1e6
    }
}
