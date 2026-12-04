import AVFoundation

/// Saves each utterance as compressed AAC (~24 kbit/s ≈ 0.18 MB/min) for later training (wake word on the owner's
/// voice, STT vocabulary, router fine-tuning). Owner decision 2026-11-12: personal phase keeps audio.
enum AudioArchive {
    static func directory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/audio", isDirectory: true)
    }

    /// Deletes archived utterances by the names `save` returned. Anything that is not a plain file name (a path, "..")
    /// is ignored, so a bad log row can never delete outside the archive. Returns how many were removed.
    @discardableResult
    static func delete(_ names: [String]) -> Int {
        let dir = directory()
        return names.filter { !$0.isEmpty && !$0.contains("/") && $0 != ".." && $0 != "." }
            .filter { (try? FileManager.default.removeItem(at: dir.appendingPathComponent($0))) != nil }.count
    }

    /// Returns the file name (relative to `directory()`), or nil if writing failed — logging must never break dictation.
    static func save(_ samples: [Float], sampleRate: Double, at date: Date = .now) -> String? {
        guard !samples.isEmpty else { return nil }
        let dir = directory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(Int(date.timeIntervalSince1970 * 1000)).m4a"
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 24_000,
        ]
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                                         interleaved: false),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let file = try? AVAudioFile(forWriting: dir.appendingPathComponent(name), settings: settings,
                                          commonFormat: .pcmFormatFloat32, interleaved: false)
        else { return nil }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            pcm.floatChannelData?[0].update(from: src.baseAddress!, count: samples.count)
        }
        return (try? file.write(from: pcm)) == nil ? nil : name
    }
}
