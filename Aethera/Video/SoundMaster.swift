import AVFoundation

/// The whole sound of a finished edit, brought to −14 LUFS: what is left after the cuts is louder or quieter than the
/// recording it came from, and phones play it as loud as every other video only at this level.
enum SoundMaster {
    static var samples: [String: Any] { [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: VideoEdit.samples, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
    ] }
    /// Peaks stay under this (−1.9 dBFS): the AAC that comes after adds a little.
    private static let ceiling = 0.8

    /// A temporary WAV, the caller's to delete; nil: the edit has no sound.
    static func make(_ edit: ComposedEdit, stop: StopFlag? = nil) async throws -> URL? {
        guard !edit.composition.tracks(withMediaType: .audio).isEmpty else { return nil }
        let raw = temporary()
        var made = [raw]
        do {
            try await mix(edit, to: raw, stop: stop)
            guard var level = try await SourceReader.loudness(of: raw, "anull", stop: stop) else { return raw }
            var gain = 0.0, best = raw
            // The limiter takes back a part of what is added, so the first guess falls short of the mark.
            for _ in 0..<3 where abs(SourceReader.loudness - level) > 0.4 {
                gain = min(18, max(-24, gain + SourceReader.loudness - level))
                let next = temporary()
                made.append(next)
                try await VideoFFmpeg.run(input: raw, ["-af", "volume=\(String(format: "%.2f", gain))dB,alimiter=limit=\(ceiling):attack=4:release=60:level=disabled",
                                                       "-c:a", "pcm_f32le"], to: next, stop: stop)
                if best != raw { try? FileManager.default.removeItem(at: best) }
                best = next
                level = try await SourceReader.loudness(of: next, "anull", stop: stop) ?? SourceReader.loudness
            }
            if best != raw { try? FileManager.default.removeItem(at: raw) }
            return best
        } catch {
            for file in made { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    private static func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("aethera-sound-\(UUID().uuidString).wav") }

    /// Voices and music as the edit mixes them.
    private static func mix(_ edit: ComposedEdit, to url: URL, stop: StopFlag?) async throws {
        try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: edit.composition)
            let out = AVAssetReaderAudioMixOutput(audioTracks: edit.composition.tracks(withMediaType: .audio), audioSettings: samples)
            out.audioMix = edit.mix
            reader.add(out)
            guard reader.startReading(), let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(VideoEdit.samples), channels: 2, interleaved: true) else {
                throw EditSaver.Failure.failed(reader.error?.localizedDescription ?? "sound")
            }
            let file = try AVAudioFile(forWriting: url, settings: samples, commonFormat: .pcmFormatFloat32, interleaved: true)
            while let sample = out.copyNextSampleBuffer() {
                if stop?.isSet == true { reader.cancelReading(); throw CancellationError() }
                let count = CMSampleBufferGetNumSamples(sample)
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { continue }
                buffer.frameLength = AVAudioFrameCount(count)
                guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else {
                    throw EditSaver.Failure.failed("sound samples")
                }
                try file.write(from: buffer)
            }
            guard reader.status == .completed else { throw EditSaver.Failure.failed(reader.error?.localizedDescription ?? "sound") }
        }.value
    }
}
