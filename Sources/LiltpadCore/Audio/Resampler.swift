// Turns mono audio at any sample rate into the 16 kHz that the speech models need.
import AVFoundation

/// Keeps its state between calls, so audio may come in blocks of any size. `finish` returns what the filter still holds.
final class Resampler {
    static let rate = 16_000.0

    let sourceRate: Double
    private let converter: AVAudioConverter?
    private let source: AVAudioFormat
    private let target: AVAudioFormat

    init?(from sourceRate: Double) {
        guard let source = AVAudioFormat(standardFormatWithSampleRate: sourceRate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1)
        else { return nil }
        self.sourceRate = sourceRate
        (self.source, self.target) = (source, target)
        guard sourceRate != Self.rate else {
            self.converter = nil // Already right: the samples pass through untouched.
            return
        }
        // Picking every third sample of 48 kHz audio folds hiss above 8 kHz into the speech. Apple's converter filters it out.
        guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        self.converter = converter
    }

    func convert(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        guard self.converter != nil else { return Array(samples) }
        guard let base = samples.baseAddress, !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: self.source, frameCapacity: AVAudioFrameCount(samples.count))
        else { return [] }
        input.floatChannelData![0].update(from: base, count: samples.count)
        input.frameLength = AVAudioFrameCount(samples.count)
        return self.run(input, last: false)
    }

    func finish() -> [Float] { self.run(nil, last: true) }

    private func run(_ input: AVAudioPCMBuffer?, last: Bool) -> [Float] {
        guard let converter else { return [] }
        let expected = Double(input?.frameLength ?? 0) * Self.rate / self.sourceRate
        guard let output = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: AVAudioFrameCount(expected) + 4096) else { return [] }
        var next = input
        var result: [Float] = []
        while true {
            output.frameLength = 0
            let status = converter.convert(to: output, error: nil) { _, state in
                defer { next = nil }
                state.pointee = next != nil ? .haveData : last ? .endOfStream : .noDataNow
                return next
            }
            result += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            guard status == .haveData, output.frameLength > 0 else { return result }
        }
    }
}
