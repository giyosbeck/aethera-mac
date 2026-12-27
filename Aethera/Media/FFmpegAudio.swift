import Foundation

/// The sound of a file macOS can't read — MKV, WebM, AVI, WMV, FLV, OGG/Opus, FLAC, AMR, WMA… — through the ffmpeg
/// inside the app (FFmpeg 9.1 static, GPL-3.0, THIRD_PARTY_NOTICES.md; scripts/install-ffmpeg.sh): 16 kHz mono floats
/// read from a pipe, nothing written to disk (no audio is ever saved, owner 2026-12-14). MediaAudio tries AVFoundation
/// first; this is its fallback, so any audio or video file works (owner 2026-12-20: "lyuboy audio, lyuboy video").
enum FFmpegAudio {
    /// The binary inside Aethera.app (Contents/MacOS/ffmpeg) — never one on PATH: a Homebrew ffmpeg on the developer's
    /// Mac would hide a build that forgot to bundle it.
    nonisolated static var bundled: URL? {
        guard let url = Bundle.main.url(forAuxiliaryExecutable: "ffmpeg"),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    /// Containers with sound that ffmpeg may open — real audio and video files only. Left out on purpose: playlists and
    /// references (hls, dash, concat, imf, sdp, rtp…), which would read other local files named inside a crafted
    /// "video", and image, subtitle, tty and raw demuxers (no sound). Matched against every name a demuxer has
    /// ("mov,mp4,m4a,3gp,3g2,mj2" → "mov"), and inherited by anything a demuxer opens.
    nonisolated static let containers = [
        "matroska", "mov", "avi", "asf", "flv", "live_flv", "ogg", "wav", "w64", "aiff", "caf", "au", "voc", "mp3",
        "flac", "aac", "loas", "ac3", "eac3", "ac4", "dts", "dtshd", "truehd", "mlp", "amr", "amrnb", "amrwb", "ape",
        "wv", "tta", "tak", "mpegts", "mpeg", "mxf", "rm", "dv", "nut", "gsm", "mpc", "mpc8", "dsf", "iff", "shn",
        "ircam", "sox", "xwma", "oma", "spdif", "qcp", "codec2", "g722", "g723_1", "g726", "g726le", "g729", "ilbc",
        "sln", "alaw", "mulaw", "bonk", "osq", "qoa", "iamf", "lc3", "sbc", "aptx", "aptx_hd", "wtv", "nuv", "nsv",
        "gxf", "lxf", "swf", "bink", "smk", "thp", "ivr", "wsaud", "sol", "vag", "xa", "ast", "brstm", "bfstm", "hca",
        "adx", "laf", "rka", "apac", "dfpwm", "hcom", "mmf", "musx", "nistsphere", "pvf", "rso", "s337m", "sds", "sdx",
        "svag", "vqf", "xvag",
    ].joined(separator: ",")

    /// No stdin (under `--mcp` stdin is Claude's JSON-RPC stream), local files only (nothing reaches the network), real
    /// media containers only (`containers`), the path as a `file:` URL (a name like "http:x.mkv" stays a file), sound
    /// only, as 32-bit floats on stdout. Raw samples carry no times, so `aresample=async=1:first_pts=0` puts silence
    /// where the sound has none — before a late start (an MKV whose audio begins 2 s in) and in gaps — or every subtitle
    /// after it would come early.
    /// `limit`: at most this many seconds (+1, so a longer file is told from one exactly that long) — also what stops a
    /// crafted time jump from padding hours of silence.
    nonisolated static func arguments(_ url: URL, limit: Double = MediaAudio.maxSeconds) -> [String] {
        ["-nostdin", "-hide_banner", "-nostats", "-protocol_whitelist", "file,pipe", "-format_whitelist", containers,
         "-i", "file:" + url.path,
         "-vn", "-sn", "-dn", "-af", "aresample=async=1:first_pts=0", "-ac", "1", "-ar", String(Int(MediaAudio.sampleRate)),
         "-t", String(Int(limit) + 1), "-f", "f32le", "pipe:1"]
    }

    /// "  Duration: 00:01:02.34, start: …" → 62.34 s; nil for "N/A" or nothing yet.
    nonisolated static func duration(inLog log: String) -> Double? {
        guard let range = log.range(of: #"Duration: (\d+):(\d{2}):(\d{2}(?:\.\d+)?)"#, options: .regularExpression)
        else { return nil }
        let parts = log[range].dropFirst("Duration: ".count).split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        let seconds = parts[0] * 3600 + parts[1] * 60 + parts[2]
        return seconds > 0 ? seconds : nil
    }

    /// `progress`: 0…1 of the file's length decoded (when ffmpeg names a length).
    nonisolated static func samples(_ url: URL, executable: URL, limit: Double = MediaAudio.maxSeconds,
                                    progress: @Sendable (Double) -> Void = { _ in },
                                    stop: @escaping @Sendable () -> Bool = { false }) async throws -> [Float] {
        let job = Job(executable: executable, arguments: arguments(url, limit: limit))
        do { try job.process.run() } catch { throw MediaAudio.Failure.unreadable }
        // Cancel promptly even while ffmpeg is quiet (a slow demuxer): the read below returns at end of file.
        let watcher = Task.detached { [job] in
            while job.process.isRunning {
                if stop() { job.process.terminate(); return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { watcher.cancel() }
        var samples: [Float] = []
        var carry = Data()
        let output = job.output.fileHandleForReading
        while let chunk = try? output.read(upToCount: 1 << 16), !chunk.isEmpty {
            if stop() { break }
            carry.append(chunk)
            let count = carry.count / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let before = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            samples.withUnsafeMutableBytes { dst in
                carry.withUnsafeBytes { src in
                    (dst.baseAddress! + before * MemoryLayout<Float>.size)
                        .copyMemory(from: src.baseAddress!, byteCount: count * MemoryLayout<Float>.size)
                }
            }
            carry = Data(carry.dropFirst(count * MemoryLayout<Float>.size))
            if Double(samples.count) > limit * MediaAudio.sampleRate {
                job.process.terminate()
                job.exit.wait()
                throw MediaAudio.Failure.tooLong
            }
            if let seconds = job.log.duration { progress(min(1, Double(samples.count) / MediaAudio.sampleRate / seconds)) }
        }
        if stop() {
            job.process.terminate()
            job.exit.wait()
            throw CancellationError()
        }
        job.exit.wait()
        job.finish()
        if job.process.terminationStatus != 0, samples.isEmpty {
            throw job.log.text.contains("does not contain any stream") ? MediaAudio.Failure.noAudio
                                                                       : MediaAudio.Failure.unreadable
        }
        return samples
    }

    /// One ffmpeg run: the process, its stdout, and its stderr kept (the tail) so the pipe never fills and blocks it.
    final class Job: @unchecked Sendable {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        let log = Log()
        let exit: ProcessExit

        init(executable: URL, arguments: [String]) {
            exit = ProcessExit(process)
            process.executableURL = executable
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors
            errors.fileHandleForReading.readabilityHandler = { [log] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil } else { log.append(data) }
            }
        }

        func finish() {
            errors.fileHandleForReading.readabilityHandler = nil
            log.append((try? errors.fileHandleForReading.readToEnd()) ?? Data())
        }
    }

    /// ffmpeg's messages: the length once named, and the last 16 KB (the error that matters is at the end).
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var tail = Data()
        private var seconds: Double?

        func append(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.withLock {
                tail.append(data)
                if tail.count > 16_384 { tail = Data(tail.suffix(16_384)) }
                if seconds == nil { seconds = FFmpegAudio.duration(inLog: String(decoding: tail, as: UTF8.self)) }
            }
        }

        var duration: Double? { lock.withLock { seconds } }
        var text: String { lock.withLock { String(decoding: tail, as: UTF8.self) } }
    }
}
