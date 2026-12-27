import AVFoundation
import CoreImage

/// A composed edit → an MP4 (H.264 + AAC) that YouTube and Instagram take as it is.
enum EditSaver {
    enum Failure: Error { case failed(String) }

    /// Bits a second for the picture: what YouTube asks for 1440p60, and enough for a phone screen at 1080p30.
    static func bitrate(_ size: CGSize, _ fps: Int32) -> Int { Int(size.width * size.height * Double(fps) * (fps > 30 ? 0.11 : 0.17)) }

    /// The file while it is being written: hidden, and of this saving alone.
    private static func part(in folder: URL) -> URL { folder.appendingPathComponent(".\(UUID().uuidString).part") }
    static func isPart(_ name: String) -> Bool { name.hasPrefix(".") && name.contains(".part") }

    /// What a saving needs on the disk: the file, twice while its index is moved to the front, and three copies of the sound.
    static func room(_ edit: ComposedEdit) -> Int64 {
        let seconds = edit.composition.duration.seconds, size = edit.video.renderSize
        let picture = seconds * Double(bitrate(size, edit.video.frameDuration.timescale)) / 8, sound = seconds * VideoEdit.samples * 8
        return Int64(picture * 2 + sound * 3) + 1_000_000_000
    }

    /// Returns where the file is: beside `url` when something else took that name in the meantime.
    @discardableResult
    static func save(_ edit: ComposedEdit, to url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in },
                     stop: StopFlag? = nil) async throws -> URL {
        let folder = url.deletingLastPathComponent(), part = part(in: folder)
        guard VideoPaths.hasRoom(room(edit)), VideoPaths.hasRoom(room(edit), in: folder) else { throw SourceReader.Failure.noDisk }
        let sound = try await SoundMaster.make(edit, stop: stop)
        defer { if let sound { try? FileManager.default.removeItem(at: sound) } }
        do {
            try await Run(edit, sound: sound, to: part, progress: progress, stop: stop).go()
            let free = MediaTranscriber.free(url.deletingPathExtension().lastPathComponent, url.pathExtension, in: folder) ?? url
            try FileManager.default.moveItem(at: part, to: free)
            return free
        } catch {
            // The writer has a file of its own beside it ("….part.sb-…"), and leaves that one when the disk is full.
            let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in left where name.hasPrefix(part.lastPathComponent) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            throw error
        }
    }

    /// One finished frame. Not with AVAssetImageGenerator: it asks our compositor for some frames without giving it their
    /// sources, and those come out black.
    static func frame(_ edit: ComposedEdit, at seconds: Double) async -> CGImage? {
        nonisolated(unsafe) let edit = edit
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let reader = try? AVAssetReader(asset: edit.composition) else { return nil }
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: edit.composition.tracks(withMediaType: .video),
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            out.videoComposition = edit.video
            reader.add(out)
            let start = CMTime(seconds: max(0, min(seconds, edit.composition.duration.seconds - 0.1)), preferredTimescale: EditComposer.scale)
            reader.timeRange = CMTimeRange(start: start, duration: CMTime(value: 1, timescale: 10))
            guard reader.startReading(), let buffer = out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) else { return nil }
            defer { reader.cancelReading() }
            let image = CIImage(cvPixelBuffer: buffer)
            return EditCompositor.context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }.value
    }

    /// The reader, the writer and their two pumps. Each pump touches only its own pair.
    private final class Run: @unchecked Sendable {
        let reader: AVAssetReader
        let writer: AVAssetWriter
        let picture: (from: AVAssetReaderVideoCompositionOutput, to: AVAssetWriterInput)
        let sound: (reader: AVAssetReader, from: AVAssetReaderTrackOutput, to: AVAssetWriterInput)?
        let seconds: Double
        let progress: @Sendable (Double) -> Void
        let stop: StopFlag?

        init(_ edit: ComposedEdit, sound file: URL?, to url: URL, progress: @escaping @Sendable (Double) -> Void, stop: StopFlag?) throws {
            reader = try AVAssetReader(asset: edit.composition)
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            seconds = edit.composition.duration.seconds
            (self.progress, self.stop) = (progress, stop)

            let from = AVAssetReaderVideoCompositionOutput(videoTracks: edit.composition.tracks(withMediaType: .video),
                                                          videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            from.videoComposition = edit.video
            from.alwaysCopiesSampleData = false
            let to = AVAssetWriterInput(mediaType: .video, outputSettings: Self.video(edit.video.renderSize, edit.video.frameDuration.timescale))
            picture = (from, to)
            reader.add(from)
            writer.add(to)
            let voice = file.map { AVURLAsset(url: $0) }
            if let voice, let track = voice.tracks(withMediaType: .audio).first {
                let from = AVAssetReaderTrackOutput(track: track, outputSettings: SoundMaster.samples)
                let to = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: VideoEdit.samples, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000,
                ])
                let reader = try AVAssetReader(asset: voice)
                reader.add(from)
                writer.add(to)
                sound = (reader, from, to)
            } else {
                sound = nil
            }
        }

        private static func video(_ size: CGSize, _ fps: Int32) -> [String: Any] {
            [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
             AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                         AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                         AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
             AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: EditSaver.bitrate(size, fps),
                                               AVVideoExpectedSourceFrameRateKey: fps,
                                               AVVideoMaxKeyFrameIntervalDurationKey: 2,
                                               AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
        }

        func go() async throws {
            guard reader.startReading(), sound?.reader.startReading() != false, writer.startWriting() else { throw Failure.failed(text) }
            writer.startSession(atSourceTime: .zero)
            let pumps = [Pump(picture.from, picture.to, "video.picture") { [progress, seconds] in progress(min(1, $0 / max(seconds, 0.1))) }]
                + (sound.map { [Pump($0.from, $0.to, "video.sound") { _ in }] } ?? [])
            // A writer that failed (a full disk) asks for nothing more: nobody would ever end the pump that waits for it.
            let watch = Task { [writer, stop] in
                while writer.status == .writing, stop?.isSet != true { try await Task.sleep(for: .milliseconds(300)) }
                for pump in pumps { pump.end() }
            }
            await withTaskGroup(of: Void.self) { group in for pump in pumps { group.addTask { await pump.run() } } }
            watch.cancel()
            if stop?.isSet == true {
                reader.cancelReading()
                sound?.reader.cancelReading()
                writer.cancelWriting()
                throw CancellationError()
            }
            guard reader.status == .completed, sound.map({ $0.reader.status == .completed }) != false else {
                writer.cancelWriting()
                throw Failure.failed(text)
            }
            await writer.finishWriting()
            guard writer.status == .completed else { throw Failure.failed(text) }
        }

        private var text: String { (reader.error ?? sound?.reader.error ?? writer.error)?.localizedDescription ?? "unknown" }
    }

    /// Carries samples from a reader to the writer, on a queue of its own; everything it changes is changed there.
    private final class Pump: @unchecked Sendable {
        private let from: AVAssetReaderOutput
        private let to: AVAssetWriterInput
        private let queue: DispatchQueue
        private let at: @Sendable (Double) -> Void
        private var done: CheckedContinuation<Void, Never>?
        private var ended = false

        init(_ from: AVAssetReaderOutput, _ to: AVAssetWriterInput, _ name: String, _ at: @escaping @Sendable (Double) -> Void) {
            (self.from, self.to, queue, self.at) = (from, to, DispatchQueue(label: name), at)
        }

        func run() async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                queue.async { [self] in
                    self.done = done
                    if ended { return finish() }
                    to.requestMediaDataWhenReady(on: queue) { [self] in
                        while to.isReadyForMoreMediaData, !ended {
                            guard let sample = from.copyNextSampleBuffer(), to.append(sample) else { return finish() }
                            at(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                        }
                    }
                }
            }
        }

        func end() { queue.async { [self] in finish() } }

        /// Once, whoever asks first: the input is closed and the one who waits goes on.
        private func finish() {
            if !ended { to.markAsFinished() }
            ended = true
            done?.resume()
            done = nil
        }
    }
}
