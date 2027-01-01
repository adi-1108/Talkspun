// Apple's own transcriber, for English. It comes with macOS 26 and mishears less than TinyASR, but takes no vocabulary.
// Audio stays on this Mac: macOS decodes in a system process. Only `install` downloads, and only Apple's speech model.
import Accelerate
import AVFoundation
import Foundation
import Speech
import TalkspunModel

/// One recording that someone else writes down while it is going on.
protocol EnglishRecording: Sendable {
    /// Every sample since the start. What was heard already is not heard again.
    func finish(_ samples: [Float]) async throws -> String
    func cancel()
}

/// Writes English and nothing else. Tests replace it.
protocol EnglishListening: Sendable {
    func listen(to buffer: SampleBuffer) -> any EnglishRecording
    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> String
}

/// Apple's model on this Mac.
public enum AppleSpeech {
    /// Nil where this Mac cannot run it: before macOS 26, or without the hardware.
    public static func state() async -> LanguagePack.State? {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable, let locale = await AppleListener.locale() else { return nil }
        // `status` calls a model "supported" that is here, but that this app has not reserved yet.
        if await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) { return .ready }
        switch await AssetInventory.status(forModules: [AppleListener.transcriber(locale)]) {
        case .installed: return .ready
        case .downloading: return .downloading(0)
        case .supported: return .available
        default: return nil
        }
    }

    /// Tells macOS that this app needs the model, so it is kept, and lets it download the model from Apple if it is missing.
    public static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard #available(macOS 26, *), let locale = await AppleListener.locale() else { return }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [AppleListener.transcriber(locale)]) else { return }
        let watch = request.progress.observe(\.fractionCompleted) { done, _ in progress(done.fractionCompleted) }
        defer { watch.invalidate() }
        try await request.downloadAndInstall()
    }

    static func listener() -> (any EnglishListening)? {
        if #available(macOS 26, *) { AppleListener() } else { nil }
    }
}

@available(macOS 26, *)
struct AppleListener: EnglishListening {
    /// The English of the Mac's region, such as en_IN, or American English.
    static func locale() async -> Locale? {
        if let region = Locale.current.region?.identifier,
           let local = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_\(region)")),
           local.language.languageCode == .english { return local }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US"))
    }

    static func transcriber(_ locale: Locale) -> SpeechTranscriber { SpeechTranscriber(locale: locale, preset: .transcription) }

    func listen(to buffer: SampleBuffer) -> any EnglishRecording { AppleRecording(buffer) }

    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> String {
        let second = 16_000, seconds = Double(samples.count) / 16_000
        let position = Position()
        // Converted only when asked for, so an hour of audio is not in memory twice.
        let input = AsyncStream<AnalyzerInput>(unfolding: {
            guard !Task.isCancelled, let from = position.next(second, of: samples.count) else { return nil }
            return AppleAudio.input(samples[from..<min(samples.count, from + second)])
        })
        return try await AppleSession.run(input) { heard in progress?(min(1, heard / seconds)) }
    }

    /// Where the next second of a file begins.
    private final class Position: @unchecked Sendable {
        private let lock = NSLock()
        private var at = 0
        func next(_ count: Int, of total: Int) -> Int? {
            self.lock.withLock {
                guard self.at < total else { return nil }
                defer { self.at += count }
                return self.at
            }
        }
    }
}

@available(macOS 26, *)
private enum AppleSession {
    /// Everything that is said in `input`, until it ends.
    static func run(_ input: AsyncStream<AnalyzerInput>, heard: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        guard let locale = await AppleListener.locale() else { throw CancellationError() }
        let transcriber = AppleListener.transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let text = Task {
            var text = ""
            for try await result in transcriber.results {
                text += String(result.text.characters)
                heard(result.range.end.seconds)
            }
            return text
        }
        return try await withTaskCancellationHandler {
            do {
                try await analyzer.start(inputSequence: input)
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                try Task.checkCancellation()
                return try await text.value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            } catch {
                text.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            text.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}

/// Hands over what the microphone adds, ten times a second.
@available(macOS 26, *)
private final class AppleRecording: EnglishRecording, @unchecked Sendable {
    private static let pause = Duration.milliseconds(100)

    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let text: Task<String, any Error>
    /// Ends with the number of samples that were handed over.
    private let feeder: Task<Int, Never>

    init(_ buffer: SampleBuffer) {
        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.feed = feed
        self.text = Task.detached(priority: .userInitiated) { try await AppleSession.run(input) }
        self.feeder = Task.detached(priority: .userInitiated) {
            var fed = 0
            while !Task.isCancelled {
                let count = buffer.count
                if count > fed, let next = AppleAudio.input(buffer.range(from: fed, count: count - fed)[...]) {
                    feed.yield(next)
                    fed = count
                }
                do { try await Task.sleep(for: Self.pause) } catch { break }
            }
            return fed
        }
    }

    func finish(_ samples: [Float]) async throws -> String {
        self.feeder.cancel()
        let fed = await self.feeder.value
        if fed < samples.count, let rest = AppleAudio.input(samples[fed...]) { self.feed.yield(rest) }
        self.feed.finish()
        return try await self.text.value
    }

    func cancel() {
        self.feeder.cancel()
        self.text.cancel()
        self.feed.finish()
    }
}

@available(macOS 26, *)
private enum AppleAudio {
    /// The only 16 kHz format the transcriber takes.
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    static func input(_ samples: ArraySlice<Float>) -> AnalyzerInput? {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(samples.count)),
              let target = buffer.int16ChannelData?[0] else { return nil }
        var low: Float = -32_768, high: Float = 32_767
        let scaled = vDSP.multiply(32_767, samples)
        var clipped = [Float](repeating: 0, count: scaled.count)
        vDSP_vclip(scaled, 1, &low, &high, &clipped, 1, vDSP_Length(scaled.count))
        vDSP_vfixr16(clipped, 1, target, 1, vDSP_Length(scaled.count))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return AnalyzerInput(buffer: buffer)
    }
}
