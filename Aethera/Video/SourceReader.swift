import AVFoundation
import CoreImage
import Vision

/// Opens a file for editing: what it is, a copy macOS can read when it can't read the file itself, its voice at the speeds
/// the edit uses, and where the faces are. Working files live in the cache folder and are only ever copies.
enum SourceReader {
    enum Failure: Error, Equatable { case unreadable, noPicture, noMusic, noDisk }

    // MARK: Opening

    static func open(_ url: URL, id: Int, cache: URL, stop: StopFlag? = nil,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (VideoEdit.Source, SourceMedia) {
        if let ready = try? await read(url, id: id, shown: url) { return ready }
        let copy = cache.appendingPathComponent("\(MediaCache.name(url)).mp4")
        if let ready = try? await read(copy, id: id, shown: url) { return ready }
        // The sound and picture as they are, in a box macOS opens; if it still can't, a new H.264 picture.
        for picture in [["-c:v", "copy", "-tag:v", "hvc1"], ["-c:v", "copy"],
                        ["-c:v", "h264_videotoolbox", "-b:v", "16M", "-pix_fmt", "yuv420p"]] {
            try? FileManager.default.removeItem(at: copy)
            let done = try? await VideoFFmpeg.run(input: url, ["-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"] + picture
                                                  + ["-c:a", "aac_at", "-b:a", "256k", "-movflags", "+faststart"], to: copy, stop: stop, progress: progress)
            if stop?.isSet == true { throw CancellationError() }
            if done != nil, let ready = try? await read(copy, id: id, shown: url) { return ready }
        }
        throw Failure.unreadable
    }

    private static func read(_ url: URL, id: Int, shown: URL) async throws -> (VideoEdit.Source, SourceMedia) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard try await asset.load(.isReadable), let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noPicture }
        let (size, turn, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
        let upright = CGRect(origin: .zero, size: size).applying(turn)
        guard upright.width > 1, upright.height > 1, range.duration.seconds > 0.1 else { throw Failure.noPicture }
        // "Readable" is said of files whose pictures then don't decode: ask for one.
        let maker = AVAssetImageGenerator(asset: asset)
        maker.maximumSize = CGSize(width: 64, height: 64)
        maker.requestedTimeToleranceAfter = .positiveInfinity
        _ = try await maker.image(at: range.start).image
        let sound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let end = range.end.seconds
        return (VideoEdit.Source(id: id, url: shown, seconds: end, width: abs(upright.width), height: abs(upright.height), hasSound: sound),
                SourceMedia(id: id, url: url, videoTrack: track.trackID, turn: turn))
    }

    // MARK: Voice

    /// What the finished video is levelled to (YouTube's and Instagram's own level).
    static let loudness = -14.0

    /// The whole soundtrack once at one speed, levelled, with the rumble under 70 Hz gone: pieces are then cut from it to
    /// the sample.
    static func voice(_ media: SourceMedia, speed: Double, cleaned: Bool = false, cache: URL, stop: StopFlag? = nil,
                      progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SourceMedia.Voice {
        let file = cache.appendingPathComponent("\(MediaCache.name(media.url))-\(SourceMedia.key(speed))\(cleaned ? "c" : "").m4a")
        if let ready = try? await track(file) { return ready }
        let clean = "highpass=f=70" + (cleaned ? ",afftdn=nr=12:nf=-45:tn=1" : "")
        let level = try await loudness(of: media.url, clean, stop: stop) { progress($0 * 0.4) }
        // Very quiet files are noise, not a voice: 24 dB is the most that is added.
        let gain = level.map { min(24, max(-24, loudness - $0)) } ?? 0
        let filters = [clean, tempo(speed), "volume=\(String(format: "%.2f", gain))dB",
                       "alimiter=limit=0.8:attack=4:release=60:level=disabled", "aresample=48000:async=1:first_pts=0"]
        let part = file.deletingPathExtension().appendingPathExtension("\(UUID().uuidString.prefix(8)).m4a")
        defer { try? FileManager.default.removeItem(at: part) }
        try await VideoFFmpeg.run(input: media.url, ["-map", "0:a:0", "-vn", "-sn", "-dn", "-af", filters.filter { !$0.isEmpty }.joined(separator: ","),
                                                     "-ac", "2", "-c:a", "alac"], to: part, stop: stop) { progress(0.4 + $0 * 0.6) }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: part)
        return try await track(file)
    }

    static func track(_ url: URL) async throws -> SourceMedia.Voice {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.unreadable }
        return try await .init(url: url, track: track.trackID, seconds: track.load(.timeRange).duration.seconds)
    }

    /// ffmpeg changes tempo by at most half or double in one go without artefacts.
    static func tempo(_ speed: Double) -> String {
        guard abs(speed - 1) > 0.0005 else { return "" }
        var left = speed, steps: [Double] = []
        while left > 2 { steps.append(2); left /= 2 }
        while left < 0.5 { steps.append(0.5); left /= 0.5 }
        return (steps + [left]).map { "atempo=\(String(format: "%.4f", $0))" }.joined(separator: ",")
    }

    /// Music at an even −20 LUFS, so one volume means the same for every song.
    static func music(_ url: URL, cache: URL, stop: StopFlag? = nil) async throws -> SourceMedia.Voice {
        let file = cache.appendingPathComponent("\(MediaCache.name(url))-music.m4a")
        if let ready = try? await track(file) { return ready }
        let gain = try await loudness(of: url, "anull", stop: stop).map { min(24, max(-24, -20 - $0)) } ?? 0
        try await VideoFFmpeg.run(input: url, ["-map", "0:a:0", "-vn", "-sn", "-dn", "-af", "volume=\(String(format: "%.2f", gain))dB,alimiter=limit=0.8:level=disabled,aresample=48000",
                                               "-ac", "2", "-c:a", "alac"], to: file, stop: stop)
        return try await track(file)
    }

    /// Integrated loudness in LUFS; nil: silence.
    static func loudness(of url: URL, _ filters: String, stop: StopFlag? = nil,
                         progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Double? {
        let log = try await VideoFFmpeg.run(input: url, ["-map", "0:a:0", "-vn", "-sn", "-dn", "-af", filters + ",ebur128=framelog=quiet", "-f", "null"],
                                            to: nil, stop: stop, progress: progress)
        return integrated(log)
    }

    /// "    I:         -23.4 LUFS" in the summary ffmpeg ends with; −70 is its word for silence.
    static func integrated(_ log: String) -> Double? {
        guard let line = log.components(separatedBy: .newlines).last(where: { $0.contains("I:") && $0.contains("LUFS") }),
              let value = line.split(whereSeparator: \.isWhitespace).compactMap({ Double($0) }).first, value > -69 else { return nil }
        return value
    }

    // MARK: Faces

    /// The middle of the largest face every `step` seconds: enough to place a tall frame on whoever speaks.
    static func faces(_ media: SourceMedia, in ranges: [ClosedRange<Double>], step: Double = 2, most: Int = 240,
                      stop: StopFlag? = nil) async -> [VideoEdit.FocusPoint] {
        let total = ranges.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        let every = max(step, total / Double(most))
        let times = ranges.flatMap { r in stride(from: r.lowerBound + min(0.3, (r.upperBound - r.lowerBound) / 2), to: r.upperBound, by: every) }
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: media.url))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 640, height: 640)
        let slack = CMTime(seconds: min(0.5, every / 2), preferredTimescale: 600)
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (slack, slack)
        var points: [VideoEdit.FocusPoint] = []
        for await frame in maker.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            if stop?.isSet == true { break }
            guard case .success(let asked, let image, _) = frame else { continue }
            if let x = face(image) { points.append(.init(time: asked.seconds, x: x)) }
        }
        // Seen in under a tenth of the frames: a face on a poster or in a web page, not the speaker.
        return Double(points.count) >= Double(times.count) * 0.1 ? points.sorted { $0.time < $1.time } : []
    }

    private static func face(_ image: CGImage) -> Double? {
        let ask = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([ask])
        let faces = (ask.results ?? []).filter { $0.confidence > 0.5 && $0.boundingBox.height > 0.08 }
        return faces.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }.map { Double($0.boundingBox.midX) }
    }
}

/// Names of working copies: the same file unchanged finds its copy again.
enum MediaCache {
    static func name(_ url: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (a?[.size] as? Int) ?? 0, changed = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        // FNV-1a: stable between launches, unlike `hashValue`.
        let hash = "\(url.path)|\(size)|\(changed)".utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(hash, radix: 16)
    }

    /// Working copies not touched for `days` go; the edit makes them again when it's opened.
    static func clean(_ folder: URL, days: Double = 5, except used: Set<String> = []) {
        let old = Date.now.addingTimeInterval(-days * 86_400)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentAccessDateKey])) ?? []
        for f in files where !used.contains(f.lastPathComponent) && ((try? f.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate) ?? .now) < old {
            try? FileManager.default.removeItem(at: f)
        }
    }
}
