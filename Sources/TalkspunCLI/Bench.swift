// Runs a folder of clips through the app's final pass and writes text and time for each, for scoring elsewhere.
import Foundation
import TalkspunCore

struct Bench {
    private struct Clip {
        var name: String
        var reference: String
    }

    private struct Line: Encodable {
        var file: String
        var reference: String
        var text: String
        var cleaned: String?
        var pack: String?
        var seconds: Double
        /// From the last sample to the text, for a recording that was not decoded ahead.
        var milliseconds: Double
        var cleanupMilliseconds: Double?
    }

    let options: Options
    let store: PackStore

    func run() async throws {
        let folder = URL(fileURLWithPath: self.options.names[0], isDirectory: true)
        let clips = try self.clips(in: folder)
        let speech = try await CLI.recognizer(self.options, self.store)
        let cleanup = self.options.clean ? Cleanup() : nil
        let clock = ContinuousClock()
        // The first decode reads the weights from disk. That is not what the clips measure.
        _ = try await speech.transcribe(AudioFile.samples(of: folder.appending(path: clips[0].name)), progress: nil)
        for (index, clip) in clips.enumerated() {
            let samples = try await AudioFile.samples(of: folder.appending(path: clip.name))
            let start = clock.now
            let result = try await speech.finish(utterance: index, samples: samples)
            let heard = clock.now
            let cleaned = cleanup?.apply(to: result)
            let end = clock.now
            try CLI.write(Line(file: clip.name, reference: clip.reference, text: result.text, cleaned: cleaned, pack: result.packID,
                               seconds: (Double(samples.count) / 16).rounded() / 1000, milliseconds: (heard - start).milliseconds,
                               cleanupMilliseconds: cleaned == nil ? nil : (end - heard).milliseconds))
        }
    }

    private func clips(in folder: URL) throws -> [Clip] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let tables = files.filter { $0.pathExtension.lowercased() == "tsv" }
        guard tables.count == 1 else { throw CLI.Problem("\(folder.path) needs exactly one .tsv file, it has \(tables.count).") }
        let clips = try String(contentsOf: tables[0], encoding: .utf8).split(whereSeparator: \.isNewline).compactMap { line -> Clip? in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            // Skips a heading, and anything else that is not a clip.
            guard parts.count == 2, ["wav", "flac"].contains((parts[0] as NSString).pathExtension.lowercased()) else { return nil }
            return Clip(name: parts[0], reference: parts[1])
        }
        guard !clips.isEmpty else { throw CLI.Problem("\(tables[0].path) lists no .wav or .flac file.") }
        return clips
    }
}
