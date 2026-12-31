// The start, stop and cancel sounds. They are calculated here, so there are no sound files to ship or to license.
import AVFoundation

public final class Cues: @unchecked Sendable {
    public enum Cue: CaseIterable, Sendable {
        /// Two notes up, two notes down, one low note.
        case start, stop, cancel

        var notes: [(hertz: Double, at: Double)] {
            switch self {
            case .start: [(659.3, 0), (987.8, 0.055)]
            case .stop: [(987.8, 0), (659.3, 0.055)]
            case .cancel: [(329.6, 0)]
            }
        }
    }

    static let rate = 44_100.0
    static let seconds = 0.18

    /// Playing can wait for the output device, a Bluetooth headset for example, so it never runs on the main thread.
    private let queue = DispatchQueue(label: "Talkspun cues", qos: .userInteractive)
    private var players: [Cue: AVAudioPlayer] = [:]

    public init() {}

    public func play(_ cue: Cue) {
        self.queue.async {
            let player = self.players[cue] ?? (try? AVAudioPlayer(data: Self.wave(Self.samples(cue))))
            self.players[cue] = player
            player?.currentTime = 0
            player?.play()
        }
    }

    /// Soft sine notes with a little of the octave above. Peaks stay near -18 dBFS: heard, but never startling.
    static func samples(_ cue: Cue) -> [Float] {
        (0..<Int(self.seconds * self.rate)).map { index in
            let now = Double(index) / self.rate
            let sound = cue.notes.reduce(0.0) { sum, note in
                let age = now - note.at
                guard age >= 0 else { return sum }
                let tone = sin(2 * .pi * note.hertz * age) + 0.2 * sin(4 * .pi * note.hertz * age)
                // A 4 ms rise, because starting at full level clicks.
                return sum + tone * min(age / 0.004, 1) * exp(-age * 32)
            }
            let fadeOut = min((self.seconds - now) / 0.02, 1)
            return Float(sound * fadeOut * 0.1)
        }
    }

    /// 16-bit mono WAV, the simplest thing AVAudioPlayer reads from memory.
    static func wave(_ samples: [Float]) -> Data {
        var data = Data()
        func add<Number: FixedWidthInteger>(_ number: Number) {
            withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(UInt32(self.rate)); add(UInt32(self.rate) * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(bytes)
        for sample in samples { add(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
