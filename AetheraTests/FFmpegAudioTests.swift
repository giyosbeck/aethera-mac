import AVFoundation
import Foundation
import Testing
@testable import Aethera

// Owner 2026-12-20: subtitles must take any audio or video file as it is — no "export it as MP4 first". macOS's own
// decoder can't open MKV, WebM, AVI, OGG/Opus…, so those go through the ffmpeg bundled in the app. These run the same
// pinned binary from Vendor/ffmpeg (scripts/install-ffmpeg.sh), passed in explicitly — never one from PATH.
@Suite("Any media format (bundled ffmpeg)")
struct FFmpegAudioTests {
    static let ffmpeg = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Vendor/ffmpeg/ffmpeg")
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: ffmpeg.path) }

    @Test("ffmpeg gets no stdin (Claude's JSON-RPC under --mcp), local files only, and the path as a file: URL")
    func safeArguments() {
        let args = FFmpegAudio.arguments(URL(fileURLWithPath: "/tmp/http:x.mkv"))
        #expect(args.contains("-nostdin"))
        let whitelist = args.firstIndex(of: "-protocol_whitelist").map { args[$0 + 1] }
        #expect(whitelist == "file,pipe")
        let input = args.firstIndex(of: "-i").map { args[$0 + 1] }
        #expect(input == "file:/tmp/http:x.mkv")
        #expect(args.suffix(3) == ["-f", "f32le", "pipe:1"])
        #expect(args.contains("16000") && args.contains("-vn"))
        let formats = (args.firstIndex(of: "-format_whitelist").map { args[$0 + 1] } ?? "").split(separator: ",")
        for media in ["matroska", "mov", "avi", "asf", "flv", "ogg", "wav", "mp3", "flac", "mpegts"] {
            #expect(formats.contains(Substring(media)), "\(media)")
        }
        for reference in ["hls", "dash", "concat", "image2", "tty", "sdp", "rtp", "imf"] {
            #expect(!formats.contains(Substring(reference)), "\(reference)")
        }
        #expect(args.firstIndex(of: "-format_whitelist")! < args.firstIndex(of: "-i")!)
        #expect(args.firstIndex(of: "-t").map { args[$0 + 1] } == "14401")  // 4 h + 1 s
    }

    @Test("Sound past the limit stops there and says 'too long' — a crafted time jump can't pad hours of silence into memory",
          .enabled(if: installed))
    func tooLongStops() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tone = try Self.tone(in: dir, as: "tone.flac", codec: "flac")
        let late = dir.appendingPathComponent("late.mkv")
        try Self.run(["-f", "lavfi", "-i", "color=c=black:s=64x64:r=25:d=3", "-itsoffset", "2", "-i", tone.path,
                      "-map", "0:v", "-map", "1:a", "-c:v", "ffv1", "-c:a", "flac", late.path])
        await #expect(throws: MediaAudio.Failure.tooLong) {
            try await FFmpegAudio.samples(late, executable: Self.ffmpeg, limit: 1)
        }
        #expect(try await FFmpegAudio.samples(late, executable: Self.ffmpeg, limit: 5).count > 40_000)
    }

    @Test("Sound that starts 1 s into an MKV starts 1 s into the samples, so subtitles aren't early by that much",
          .enabled(if: installed))
    func lateSoundKeepsItsTime() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tone = try Self.tone(in: dir, as: "tone.flac", codec: "flac")
        let late = dir.appendingPathComponent("late.mkv")
        try Self.run(["-f", "lavfi", "-i", "color=c=black:s=64x64:r=25:d=2", "-itsoffset", "1", "-i", tone.path,
                      "-map", "0:v", "-map", "1:a", "-c:v", "ffv1", "-c:a", "flac", late.path])
        let samples = try await MediaAudio.samples(late, ffmpeg: Self.ffmpeg)
        #expect(abs(samples.count - 32_000) < 800)
        #expect((samples.prefix(14_400).map(abs).max() ?? 1) < 0.01)  // the first 0.9 s is the silence put there
        #expect((samples.dropFirst(17_600).prefix(8_000).map(abs).max() ?? 0) > 0.3)  // the tone from 1.1 s on
    }

    @Test("A crafted 'video' that is really a playlist of another local file is refused, not decoded",
          .enabled(if: installed))
    func playlistRefused() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try Self.tone(in: dir, as: "other.flac", codec: "flac")
        let crafted = dir.appendingPathComponent("holiday.mkv")
        try Data("ffconcat version 1.0\nfile other.flac\n".utf8).write(to: crafted)
        await #expect(throws: MediaAudio.Failure.unreadable) { try await MediaAudio.samples(crafted, ffmpeg: Self.ffmpeg) }
    }

    @Test("The length ffmpeg names drives the progress; N/A gives none")
    func durationFromLog() {
        #expect(FFmpegAudio.duration(inLog: "  Duration: 00:01:02.50, start: 0.000000, bitrate: 81 kb/s") == 62.5)
        #expect(FFmpegAudio.duration(inLog: "  Duration: 01:00:00.00, start") == 3600)
        #expect(FFmpegAudio.duration(inLog: "  Duration: N/A, start: 0.000000") == nil)
        #expect(FFmpegAudio.duration(inLog: "Input #0, matroska,webm") == nil)
    }

    @Test("An MKV that macOS can't open still comes out as 16 kHz mono: 1 s of 44.1 kHz stereo → ~16 000 samples",
          .enabled(if: installed))
    func mkvThroughFFmpeg() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mkv = try Self.tone(in: dir, as: "tone.mkv", codec: "flac")
        await #expect(throws: MediaAudio.Failure.self) { try await MediaAudio.native(mkv) }
        let samples = try await MediaAudio.samples(mkv, ffmpeg: Self.ffmpeg)
        #expect(abs(samples.count - 16_000) < 400)
        #expect((samples.map(abs).max() ?? 0) > 0.3)
    }

    @Test("WebM with Opus and Ogg Vorbis decode too (Telegram/WhatsApp voices, browser recordings)",
          .enabled(if: installed))
    func webmAndOgg() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, codec) in [("tone.webm", "libopus"), ("tone.ogg", "libvorbis")] {
            let url = try Self.tone(in: dir, as: name, codec: codec)
            let samples = try await MediaAudio.samples(url, ffmpeg: Self.ffmpeg)
            #expect(abs(samples.count - 16_000) < 800, "\(name)")
        }
    }

    @Test("A video with no sound is 'no sound', and a broken file is 'unreadable' — never empty subtitles",
          .enabled(if: installed))
    func silentAndBroken() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let silent = dir.appendingPathComponent("silent.mkv")
        try Self.run(["-f", "lavfi", "-i", "color=c=black:s=64x64:d=1", "-c:v", "ffv1", silent.path])
        await #expect(throws: MediaAudio.Failure.noAudio) { try await MediaAudio.samples(silent, ffmpeg: Self.ffmpeg) }
        let broken = dir.appendingPathComponent("broken.mkv")
        try Data("not a video".utf8).write(to: broken)
        await #expect(throws: MediaAudio.Failure.unreadable) { try await MediaAudio.samples(broken, ffmpeg: Self.ffmpeg) }
    }

    @Test("Cancel stops ffmpeg and throws, it doesn't hand back half a file", .enabled(if: installed))
    func cancel() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mkv = try Self.tone(in: dir, as: "tone.mkv", codec: "flac")
        await #expect(throws: CancellationError.self) {
            try await FFmpegAudio.samples(mkv, executable: Self.ffmpeg, stop: { true })
        }
    }

    // MARK: - Fixtures

    private static func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-ffmpeg-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 1 s of a 440 Hz tone, 44.1 kHz stereo, written as WAV and re-encoded by ffmpeg into `name` with `codec`.
    private static func tone(in dir: URL, as name: String, codec: String) throws -> URL {
        let wav = dir.appendingPathComponent("tone.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        for ch in 0..<2 {
            for i in 0..<44_100 { buffer.floatChannelData![ch][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44_100) }
        }
        do {
            let file = try AVAudioFile(forWriting: wav, settings: format.settings)
            try file.write(from: buffer)
        }
        let out = dir.appendingPathComponent(name)
        try run(["-i", wav.path, "-c:a", codec, out.path])
        return out
    }

    private static func run(_ args: [String]) throws {
        let p = Process()
        p.executableURL = ffmpeg
        p.arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-y"] + args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0, "ffmpeg \(args.joined(separator: " "))")
    }
}
