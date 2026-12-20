import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// The sound of an audio or video file as 16 kHz mono samples, decoded by AVFoundation in memory — no ffmpeg on the
/// user's Mac, and nothing written to disk (no audio is ever saved, owner 2026-12-14). Reads what macOS reads: MP4, MOV,
/// M4V, M4A, MP3, WAV, AIFF, CAF… Matroska (MKV) and WebM are not among them; they fail with `unreadable`.
enum MediaAudio {
    enum Failure: Error, Equatable {
        /// macOS can't open the file (MKV, WebM, a damaged file).
        case unreadable
        /// The file opens but has no sound track.
        case noAudio
    }

    nonisolated static let sampleRate = 16_000.0

    /// An audio or video file by its name — what the shelf asks about and Claude's tool accepts.
    nonisolated static func isMedia(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["mkv", "webm"].contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .audiovisualContent)
    }

    /// Room for the samples the file says it has, up to three hours: a corrupt or crafted file can claim any duration,
    /// and reserving that much (or converting it to Int) would crash; a longer file still decodes, the array just grows.
    nonisolated static func reservation(seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 3 * 3600) * sampleRate) + 16_000
    }

    /// All the file's sound tracks mixed to one channel. `progress`: 0…1 of the file's length decoded.
    nonisolated static func samples(_ url: URL, progress: @Sendable (Double) -> Void = { _ in },
                                    stop: @Sendable () -> Bool = { false }) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        let duration: Double
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
            duration = try await asset.load(.duration).seconds
        } catch {
            throw Failure.unreadable
        }
        guard !tracks.isEmpty else {
            let any = (try? await asset.load(.tracks)) ?? []
            throw any.isEmpty ? Failure.unreadable : Failure.noAudio
        }
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw Failure.unreadable }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw Failure.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw Failure.unreadable }
        var samples: [Float] = []
        samples.reserveCapacity(reservation(seconds: duration))
        while let buffer = output.copyNextSampleBuffer() {
            if stop() {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            let count = bytes / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let before = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            let status = samples.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                                           destination: raw.baseAddress! + before * MemoryLayout<Float>.size)
            }
            if status != kCMBlockBufferNoErr { samples.removeLast(count) }
            if duration.isFinite, duration > 0 { progress(min(1, Double(samples.count) / sampleRate / duration)) }
        }
        if reader.status == .failed { throw Failure.unreadable }
        return samples
    }
}
