import Foundation
import Testing
@testable import TalkspunCore

private func tone(_ hertz: Double, rate: Double, seconds: Double, level: Double = 0.5) -> [Float] {
    (0..<Int((seconds * rate).rounded())).map { Float(level * sin(2 * .pi * hertz * Double($0) / rate)) }
}

private func resample(_ samples: [Float], from rate: Double, blocks: [Int]) throws -> [Float] {
    let resampler = try #require(Resampler(from: rate))
    var output: [Float] = [], position = 0, turn = 0
    while position < samples.count {
        let count = min(blocks[turn % blocks.count], samples.count - position)
        output += samples[position..<(position + count)].withUnsafeBufferPointer(resampler.convert)
        position += count
        turn += 1
    }
    return output + resampler.finish()
}

/// Level of the difference to the ideal result, in dB below the signal. The first and last 20 ms ring and are left out.
private func errorLevel(_ actual: [Float], _ ideal: [Float]) -> Double {
    let range = 320..<(min(actual.count, ideal.count) - 320)
    let noise = range.reduce(0.0) { $0 + pow(Double(actual[$1] - ideal[$1]), 2) }
    let signal = range.reduce(0.0) { $0 + pow(Double(ideal[$1]), 2) }
    return 10 * log10(noise / signal)
}

@Suite struct AudioResamplerTests {
    @Test(arguments: [8000.0, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 192_000])
    func keepsLengthPitchAndPosition(rate: Double) throws {
        let output = try resample(tone(1000, rate: rate, seconds: 2), from: rate, blocks: [512])
        #expect(abs(output.count - 32_000) <= 1)
        let error = errorLevel(output, tone(1000, rate: 16_000, seconds: 2))
        #expect(error < -80, "\(rate) Hz: \(error) dB")
    }

    @Test func removesWhat16kHzCannotHold() throws {
        // 10 kHz would come back as a loud 6 kHz whistle.
        let output = try resample(tone(10_000, rate: 48_000, seconds: 1), from: 48_000, blocks: [512])
        let middle = output[1000..<15_000]
        let level = 10 * log10(middle.reduce(0.0) { $0 + pow(Double($1), 2) } / Double(middle.count) / 0.125)
        #expect(level < -80, "\(level) dB")
    }

    @Test func blockSizesDoNotMatter() throws {
        let samples = tone(440, rate: 44_100, seconds: 1)
        let whole = try resample(samples, from: 44_100, blocks: [samples.count])
        let uneven = try resample(samples, from: 44_100, blocks: [1, 512, 37, 4096, 160])
        #expect(whole.count == uneven.count)
        #expect(zip(whole, uneven).allSatisfy { abs($0 - $1) < 1e-5 })
    }

    @Test func leaves16kHzUntouched() throws {
        let samples = tone(300, rate: 16_000, seconds: 0.1)
        #expect(try resample(samples, from: 16_000, blocks: [100]) == samples)
    }
}
