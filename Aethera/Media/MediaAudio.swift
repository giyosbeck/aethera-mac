import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// The sound of an audio or video file as 16 kHz mono samples, in memory — nothing written to disk (no audio is ever
/// saved, owner 2026-12-14). AVFoundation first (MP4, MOV, M4V, M4A, MP3, WAV, AIFF, CAF…); whatever it can't read
/// (MKV, WebM, AVI, WMV, FLV, OGG/Opus, FLAC, AMR, WMA…) goes through the ffmpeg inside the app (FFmpegAudio).
enum MediaAudio {
    enum Failure: Error, Equatable {
        /// Neither macOS nor the bundled ffmpeg can open the file (a damaged or non-media file).
        case unreadable
        /// The file opens but has no sound track.
        case noAudio
        /// More than `maxSeconds` of sound — or a crafted file whose times jump hours ahead, padded with silence.
        case tooLong
    }

    nonisolated static let sampleRate = 16_000.0
    /// The longest sound read (4 h ≈ 0.9 GB of samples): past it decoding stops and says so, never a silent cut.
    nonisolated static let maxSeconds = 4 * 3600.0

    /// Audio and video names macOS doesn't call audio or video (or may not, by version) — ffmpeg reads them all.
    /// Not "ts" (TypeScript; macOS decides it) nor "mod" (go.mod).
    nonisolated static let otherMediaExtensions: Set<String> = [
        "mkv", "mka", "mk3d", "webm", "ogg", "oga", "ogv", "opus", "spx", "flac", "avi", "divx", "wmv", "wma", "asf",
        "flv", "f4v", "f4a", "mts", "m2ts", "m2t", "mpg", "mpeg", "mpe", "vob", "3gp", "3g2", "amr", "awb", "ape", "wv",
        "tta", "ac3", "eac3", "dts", "mxf", "rm", "rmvb", "ra", "dv", "nut", "aac", "mp2", "mpa", "caf", "voc", "w64",
        "au", "snd", "gsm",
    ]

    /// Playlists, stream redirectors and manifests name other files or web addresses (macOS calls .asx a video) —
    /// never opened, so no decoder is sent anywhere by a file's contents.
    nonisolated static let referenceExtensions: Set<String> = [
        "m3u", "m3u8", "pls", "asx", "wax", "wvx", "wmx", "ram", "rpm", "xspf", "qtl", "sdp", "smil", "mpd", "ism",
        "isml", "cue", "ffconcat",
    ]

    /// An audio or video file by its name — what the shelf asks about.
    nonisolated static func isMedia(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if referenceExtensions.contains(ext) { return false }
        if otherMediaExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext), !type.conforms(to: .playlist) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .audiovisualContent)
    }

    /// Room for the samples the file says it has, up to three hours: a corrupt or crafted file can claim any duration,
    /// and reserving that much (or converting it to Int) would crash; a longer file still decodes, the array just grows.
    nonisolated static func reservation(seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 3 * 3600) * sampleRate) + 16_000
    }

    /// The file's sound as one channel: AVFoundation, and the bundled ffmpeg for what it can't read (or hears no sound
    /// in — WebM opens with its video only). `ffmpeg`: nil = the one inside the app. `progress`: 0…1 of the length.
    nonisolated static func samples(_ url: URL, ffmpeg: URL? = FFmpegAudio.bundled,
                                    progress: @Sendable (Double) -> Void = { _ in },
                                    stop: @escaping @Sendable () -> Bool = { false }) async throws -> [Float] {
        do {
            return try await native(url, progress: progress, stop: stop)
        } catch let failure as Failure where failure != .tooLong {
            guard let ffmpeg else { throw failure }
            return try await FFmpegAudio.samples(url, executable: ffmpeg, progress: progress, stop: stop)
        }
    }

    /// All the file's sound tracks mixed to one channel, by AVFoundation. `progress`: 0…1 of the file's length decoded.
    nonisolated static func native(_ url: URL, progress: @Sendable (Double) -> Void = { _ in },
                                   stop: @Sendable () -> Bool = { false }) async throws -> [Float] {
        // Self-contained media only: a reference movie can't make AVFoundation open other files or web addresses.
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
        ])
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
            if Double(samples.count) > maxSeconds * sampleRate {
                reader.cancelReading()
                throw Failure.tooLong
            }
            if duration.isFinite, duration > 0 { progress(min(1, Double(samples.count) / sampleRate / duration)) }
        }
        if reader.status == .failed { throw Failure.unreadable }
        return samples
    }
}
