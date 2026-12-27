import AVFoundation

/// A drawn scene and its voice → a clip the editor cuts like any other footage.
enum FilmRenderer {
    enum Failure: Error { case failed(String) }

    /// Much more than the finished video gets: the clip is compressed once again when that is saved.
    static func bitrate(_ size: CGSize, _ fps: Int32) -> Int { Int(size.width * size.height * Double(fps) * (fps > 30 ? 0.2 : 0.32)) }

    @MainActor
    static func render(_ page: FilmPage, speech: FilmSpeech, fps: Int32, to url: URL, stop: StopFlag? = nil,
                       progress: (Double) -> Void = { _ in }) async throws {
        let stage = FilmStage(size: page.size)
        defer { stage.close() }
        try await stage.load(page)
        let part = url.deletingPathExtension().appendingPathExtension("part.mp4")
        try? FileManager.default.removeItem(at: part)
        let writer = try ClipWriter(part, size: page.size, fps: fps, voice: speech.samples)
        let count = Int((page.seconds * Double(fps)).rounded())
        var moving = 2
        do {
            for i in 0..<count {
                if stop?.isSet == true || Task.isCancelled { throw CancellationError() }
                // Slow things behind the words need no 60 pictures a second, and nothing moving needs none at all.
                let skipped = fps > 30 && i % 2 == 1 && moving < 2
                if !skipped {
                    let was = moving
                    moving = try await stage.seek(Double(i) / Double(fps))
                    if i == 0 || moving > 0 || was > 0 { try await writer.take(stage.picture()) }
                }
                try await writer.write(i)
                if i % 10 == 0 { progress(Double(i) / Double(count)) }
            }
            try await writer.finish()
        } catch {
            await writer.cancel()
            throw error
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: part)
    }
}

/// Pictures one after another, and the voice in step with them. One caller at a time.
private actor ClipWriter {
    private let writer: AVAssetWriter
    private let picture: AVAssetWriterInput
    /// nil: a drawing over footage, which has its own voice.
    private let sound: AVAssetWriterInput?
    private let frames: AVAssetWriterInputPixelBufferAdaptor
    private let size: CGSize
    private let fps: Int32
    private let voice: [Float]
    private let format: CMAudioFormatDescription
    private let url: URL
    private var now: CVPixelBuffer?
    private var written = 0

    init(_ url: URL, size: CGSize, fps: Int32, voice: [Float]) throws {
        (self.url, self.size, self.fps, self.voice) = (url, size, fps, voice)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: FilmRenderer.bitrate(size, fps), AVVideoExpectedSourceFrameRateKey: fps,
                                              AVVideoMaxKeyFrameIntervalDurationKey: 1],
        ])
        frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        ])
        sound = voice.isEmpty ? nil : AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: FilmSpeech.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 192_000,
        ])
        var stream = AudioStreamBasicDescription(mSampleRate: FilmSpeech.rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1,
                                                 mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var made: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &made)
        guard let made else { throw FilmRenderer.Failure.failed("sound format") }
        format = made
        writer.add(picture)
        if let sound { writer.add(sound) }
        guard writer.startWriting() else { throw FilmRenderer.Failure.failed(writer.error?.localizedDescription ?? "not started") }
        writer.startSession(atSourceTime: .zero)
    }

    /// The picture the next frames show.
    func take(_ image: CGImage) throws {
        guard let pool = frames.pixelBufferPool else { throw FilmRenderer.Failure.failed("no room for pictures") }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let made else { throw FilmRenderer.Failure.failed("no room for pictures") }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(made), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                     bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: EditCompositor.space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw FilmRenderer.Failure.failed("no canvas") }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(origin: .zero, size: size))
        now = made
    }

    func write(_ i: Int) async throws {
        guard let now else { return }
        // The file is written picture and sound side by side: the writer takes no more of one until it has enough of the other.
        while !picture.isReadyForMoreMediaData { if try !say() { try await rest() } }
        guard frames.append(now, withPresentationTime: CMTime(value: Int64(i), timescale: fps)) else { throw failure }
    }

    func finish() async throws {
        picture.markAsFinished()
        while written < voice.count { if try !say() { try await rest() } }
        await writer.finishWriting()
        guard writer.status == .completed else { throw failure }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }

    private var failure: FilmRenderer.Failure { .failed(writer.error?.localizedDescription ?? "not written") }

    /// The next half second of the voice; false: nothing left, or the writer wants no more now.
    private func say() throws -> Bool {
        guard let sound, written < voice.count, sound.isReadyForMoreMediaData else { return false }
        let to = min(voice.count, written + Int(FilmSpeech.rate / 2))
        guard let sample = sample(written..<to), sound.append(sample) else { throw failure }
        written = to
        // Said at once, or the writer waits for more of it and takes no pictures.
        if to == voice.count { sound.markAsFinished() }
        return true
    }

    private func rest() async throws {
        guard writer.status == .writing else { throw failure }
        try await Task.sleep(for: .milliseconds(3))
    }

    private func sample(_ range: Range<Int>) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let bytes = range.count * 4
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block
        else { return nil }
        let copied = voice[range].withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        var out: CMSampleBuffer?
        guard copied == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: range.count,
            presentationTimeStamp: CMTime(value: Int64(range.lowerBound), timescale: Int32(FilmSpeech.rate)), packetDescriptions: nil, sampleBufferOut: &out) == noErr
        else { return nil }
        return out
    }
}
