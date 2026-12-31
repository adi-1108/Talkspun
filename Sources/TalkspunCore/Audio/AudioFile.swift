// Reads the sound of an audio or video file as the 16 kHz mono samples that the recognizer takes.
import Accelerate
import AVFoundation

public enum AudioFile {
    public enum Problem: LocalizedError, Equatable {
        case noSound(String)
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case let .noSound(name): "\(name) has no sound in it."
            case let .unreadable(name): "\(name) could not be read. It may be damaged or in a format macOS does not know."
            }
        }
    }

    /// Everything macOS can play. Several sound tracks are mixed into one.
    public static func samples(of file: URL) async throws -> [Float] {
        try await withTaskExecutorPreference(WaitingRoom.files) { try await self.read(file) }
    }

    private static func read(_ file: URL) async throws -> [Float] {
        let name = file.lastPathComponent
        // A playlist or reference movie could otherwise point to the network.
        let asset = AVURLAsset(url: file, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        guard file.isFileURL, let tracks = try? await asset.loadTracks(withMediaType: .audio) else { throw Problem.unreadable(name) }
        guard !tracks.isEmpty else { throw Problem.noSound(name) }
        guard let reader = try? AVAssetReader(asset: asset) else { throw Problem.unreadable(name) }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Problem.unreadable(name) }
        reader.add(output)
        guard reader.startReading() else { throw Problem.unreadable(name) }

        var result: [Float] = []
        var resampler: Resampler?
        while let block = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let data = block.dataBuffer, let format = block.formatDescription?.audioStreamBasicDescription else { continue }
            var floats = [Float](repeating: 0, count: data.dataLength / MemoryLayout<Float>.stride)
            guard floats.withUnsafeMutableBytes({
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }) == noErr else { throw Problem.unreadable(name) }
            if resampler?.sourceRate != format.mSampleRate {
                result += resampler?.finish() ?? []
                resampler = Resampler(from: format.mSampleRate)
            }
            result += Self.mono(floats, channels: Int(format.mChannelsPerFrame)).withUnsafeBufferPointer { resampler?.convert($0) ?? [] }
        }
        guard reader.status == .completed else { throw Problem.unreadable(name) }
        return result + (resampler?.finish() ?? [])
    }

    private static func mono(_ samples: [Float], channels: Int) -> [Float] {
        guard channels > 1 else { return samples }
        let frames = samples.count / channels
        var mix = [Float](repeating: 0, count: frames)
        var share = 1 / Float(channels)
        samples.withUnsafeBufferPointer { samples in
            for channel in 0..<channels {
                vDSP_vsma(samples.baseAddress! + channel, channels, &share, mix, 1, &mix, 1, vDSP_Length(frames))
            }
        }
        return mix
    }
}
